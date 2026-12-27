-- patch-37: atomically post delivered storefront sales to invoices and inventory
alter table public.store_orders
  add column if not exists invoice_id uuid references public.invoices(id) on delete set null,
  add column if not exists invoice_posting_status text not null default 'pending',
  add column if not exists inventory_posting_status text not null default 'pending',
  alter column payment_method set default 'cod';
alter table public.store_orders drop constraint if exists store_orders_invoice_posting_status_check;
alter table public.store_orders add constraint store_orders_invoice_posting_status_check
  check(invoice_posting_status in ('pending','posted','pending_branch','pending_product'));
alter table public.store_orders drop constraint if exists store_orders_inventory_posting_status_check;
alter table public.store_orders add constraint store_orders_inventory_posting_status_check
  check(inventory_posting_status in ('pending','posted','no_warehouse','insufficient_stock','pending_product'));

alter table public.store_order_items
  add column if not exists tax bigint not null default 0,
  add column if not exists cost bigint;

alter table public.invoices
  add column if not exists delivery_fee bigint not null default 0,
  add column if not exists channel text not null default 'pos',
  add column if not exists source_order_id uuid;
create unique index if not exists invoices_store_source_uidx on public.invoices(tenant_id,source_order_id) where source_order_id is not null;

create or replace function public.store_finalize_order(p_order uuid) returns jsonb
language plpgsql security definer set search_path=public as $$
declare o public.store_orders; cust uuid; inv uuid; wh uuid; seq bigint; tax_total bigint; missing_product boolean; enough boolean; item record;
begin
  select * into o from public.store_orders where id=p_order for update;
  if not found then raise exception 'not_found'; end if;
  if o.status<>'delivered' then raise exception 'order_not_delivered'; end if;
  if o.invoice_id is not null then return jsonb_build_object('ok',true,'invoice_id',o.invoice_id,'invoice_status',o.invoice_posting_status,'inventory_status',o.inventory_posting_status); end if;
  if o.branch_id is null then
    update public.store_orders set invoice_posting_status='pending_branch',inventory_posting_status='no_warehouse' where id=o.id;
    return jsonb_build_object('ok',false,'reason','branch_required');
  end if;
  select exists(select 1 from public.store_order_items where order_id=o.id and product_id is null) into missing_product;
  if missing_product then
    update public.store_orders set invoice_posting_status='pending_product',inventory_posting_status='pending_product' where id=o.id;
    return jsonb_build_object('ok',false,'reason','product_reference_missing');
  end if;
  select id into cust from public.customers where tenant_id=o.tenant_id and phone=o.phone order by id limit 1;
  if cust is null then
    insert into public.customers(tenant_id,name,phone,address) values(o.tenant_id,o.customer_name,o.phone,o.address) returning id into cust;
  end if;
  insert into public.tenant_counters(tenant_id,name,value) values(o.tenant_id,'store_invoice',1)
    on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
  tax_total:=coalesce((select sum(tax) from public.store_order_items where order_id=o.id),0);
  inv:=gen_random_uuid();
  insert into public.invoices(id,tenant_id,branch_id,invoice_no,is_return,subtotal,discount,tax,total,change_given,customer_id,created_by,created_at,delivery_fee,channel,source_order_id)
  values(inv,o.tenant_id,o.branch_id,'WEB-'||lpad(seq::text,7,'0'),false,o.subtotal,0,tax_total,o.total,0,cust,null,now(),o.delivery_fee,'store',o.id);
  insert into public.invoice_items(id,tenant_id,invoice_id,product_id,name,qty,unit_price,discount,tax,cost)
  select gen_random_uuid(),i.tenant_id,inv,i.product_id,i.product_name,i.qty,i.unit_price,0,i.tax,i.cost
  from public.store_order_items i where i.order_id=o.id;
  select id into wh from public.warehouses where tenant_id=o.tenant_id and branch_id=o.branch_id and kind='branch' order by id limit 1;
  if wh is null then select id into wh from public.warehouses where tenant_id=o.tenant_id and kind='main' order by id limit 1; end if;
  if wh is null then
    update public.store_orders set invoice_id=inv,invoice_posting_status='posted',inventory_posting_status='no_warehouse' where id=o.id;
    return jsonb_build_object('ok',true,'invoice_id',inv,'invoice_status','posted','inventory_status','no_warehouse');
  end if;
  select not exists(
    select 1 from public.store_order_items i
    where i.order_id=o.id and coalesce((select sum(sm.qty) from public.stock_movements sm where sm.tenant_id=o.tenant_id and sm.warehouse_id=wh and sm.product_id=i.product_id),0)<i.qty
  ) into enough;
  if not enough then
    update public.store_orders set invoice_id=inv,invoice_posting_status='posted',inventory_posting_status='insufficient_stock' where id=o.id;
    return jsonb_build_object('ok',true,'invoice_id',inv,'invoice_status','posted','inventory_status','insufficient_stock');
  end if;
  for item in select product_id,qty from public.store_order_items where order_id=o.id loop
    insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by)
    values(gen_random_uuid(),o.tenant_id,wh,item.product_id,-item.qty,'sale','store_order',o.id,null);
  end loop;
  update public.store_orders set invoice_id=inv,invoice_posting_status='posted',inventory_posting_status='posted' where id=o.id;
  return jsonb_build_object('ok',true,'invoice_id',inv,'invoice_status','posted','inventory_status','posted');
end $$;

create or replace function public.store_place_order(
  p_tenant_id uuid,p_customer uuid,p_fulfillment text,p_address text,p_notes text,p_items jsonb,p_branch_id uuid default null
) returns jsonb language plpgsql security definer set search_path=public
as $$
declare t public.tenants; pp public.public_profiles; c public.store_customers; br uuid; n integer; sub bigint:=0; fee bigint:=0; o public.store_orders; it jsonb; pr public.products; q integer; total bigint; tax bigint;
begin
  select * into t from public.tenants where id=p_tenant_id and is_active and sub_status<>'expired';
  if not found then raise exception 'store_unavailable'; end if;
  select * into pp from public.public_profiles where tenant_id=p_tenant_id and listed and show_catalog;
  if not found then raise exception 'catalog_unavailable'; end if;
  if p_fulfillment not in ('delivery','pickup') then raise exception 'bad_fulfillment'; end if;
  if p_fulfillment='delivery' and (not pp.delivers or length(coalesce(trim(p_address),''))<6) then raise exception 'delivery_unavailable'; end if;
  select * into c from public.store_customers where token=p_customer and tenant_id=p_tenant_id;
  if not found then raise exception 'customer_required'; end if;
  if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 or jsonb_array_length(p_items)>60 then raise exception 'bad_items'; end if;
  if p_branch_id is not null then select id into br from public.branches where id=p_branch_id and tenant_id=p_tenant_id and is_active;
    if br is null then raise exception 'bad_branch'; end if;
  else select id into br from public.branches where tenant_id=p_tenant_id and is_active order by created_at limit 1; end if;
  if p_fulfillment='delivery' then fee:=coalesce((t.settings->>'store_delivery_fee')::bigint,0); end if;
  for it in select * from jsonb_array_elements(p_items) loop
    q:=least(99,greatest(1,coalesce((it->>'qty')::integer,1)));
    select * into pr from public.products where id=(it->>'id')::uuid and tenant_id=p_tenant_id and is_active and is_public;
    if not found then raise exception 'product_unavailable'; end if;
    sub:=sub+(pr.price::bigint*q);
  end loop;
  insert into public.tenant_counters(tenant_id,name,value) values(p_tenant_id,'store_order',1)
    on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into n;
  total:=sub+fee;
  insert into public.store_orders(tenant_id,branch_id,order_no,customer_id,customer_name,phone,fulfillment,address,notes,subtotal,delivery_fee,total,payment_method)
  values(p_tenant_id,br,n,c.id,coalesce(c.name,'عميل'),c.phone,p_fulfillment,left(nullif(trim(p_address),''),400),left(nullif(trim(p_notes),''),500),sub,fee,total,'cod')
  returning * into o;
  for it in select * from jsonb_array_elements(p_items) loop
    q:=least(99,greatest(1,coalesce((it->>'qty')::integer,1)));
    select * into pr from public.products where id=(it->>'id')::uuid and tenant_id=p_tenant_id and is_active and is_public;
    tax:=pr.price::bigint*q-round((pr.price::numeric*q)/(1+pr.tax_rate/100));
    insert into public.store_order_items(order_id,tenant_id,product_id,product_name,qty,unit_price,line_total,tax,cost)
    values(o.id,p_tenant_id,pr.id,pr.name,q,pr.price::bigint,pr.price::bigint*q,tax,pr.cost);
  end loop;
  return jsonb_build_object('id',o.id,'track',o.track_token,'order_no',o.order_no,'total',o.total);
end $$;

create or replace function public.store_confirm_delivery(p_track text,p_customer uuid,p_qr_token text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare o public.store_orders; c public.store_customers; s public.store_payment_settings; fee bigint; sid uuid; posted jsonb;
begin
  if length(coalesce(p_track,''))<>32 or length(coalesce(p_qr_token,''))<>32 then raise exception 'bad_token'; end if;
  select * into o from public.store_orders where track_token=p_track for update;
  if not found then raise exception 'not_found'; end if;
  select * into c from public.store_customers where token=p_customer and id=o.customer_id and tenant_id=o.tenant_id;
  if not found then raise exception 'customer_mismatch'; end if;
  if o.status<>'out' or o.fulfillment<>'delivery' then raise exception 'bad_state'; end if;
  if o.delivery_qr_hash is null or o.delivery_qr_expires_at<now() or o.delivery_qr_hash<>md5(p_qr_token) then raise exception 'invalid_or_expired_qr'; end if;
  if o.payment_method in ('kashier','paymob') and o.payment_status<>'paid' then raise exception 'payment_not_confirmed'; end if;
  update public.store_orders set status='delivered',delivery_confirmed_at=now(),delivery_qr_hash=null,delivery_qr_expires_at=null,updated_at=now() where id=o.id;
  posted:=public.store_finalize_order(o.id);
  select * into s from public.store_payment_settings where tenant_id=o.tenant_id;
  if o.payment_method in ('kashier','paymob') and coalesce(s.escrow_enabled,false) and coalesce(s.escrow_provider_approved,false) then
    fee:=floor(o.total*coalesce(s.platform_fee_bps,0)::numeric/10000)::bigint;
    insert into public.merchant_settlements(tenant_id,branch_id,store_order_id,provider,provider_payment_ref,currency,gross_amount,platform_fee,net_amount,status,idempotency_key,release_requested_at)
    values(o.tenant_id,o.branch_id,o.id,o.payment_method,coalesce(o.pay_ref,''),'EGP',o.total,fee,o.total-fee,'release_requested','store-delivery:'||o.id::text,now())
    on conflict(store_order_id) do nothing returning id into sid;
    update public.store_orders set settlement_status='release_requested' where id=o.id;
  end if;
  return jsonb_build_object('ok',true,'delivered_at',now(),'invoice',posted,'settlement_status',case when sid is not null then 'release_requested' else 'not_applicable' end);
end $$;

create or replace function public.store_set_status(p_order uuid,p_status text) returns void
language plpgsql security definer set search_path=public as $$
declare o public.store_orders; r text:=public.cx_my_role(); ok boolean:=false;
begin
  select * into o from public.store_orders where id=p_order and tenant_id=public.cx_my_tenant() for update;
  if not found then raise exception 'not_found'; end if;
  if r='driver' then
    if o.driver_id is distinct from auth.uid() then raise exception 'not_yours'; end if;
    ok:=o.status='ready' and p_status='out';
  elsif r in ('cfo','branch_manager','cashier') then
    ok:=(p_status='cancelled' and o.status in ('new','preparing'))
      or (o.status='new' and p_status='preparing')
      or (o.status='preparing' and p_status='ready')
      or (o.status='ready' and p_status='out' and o.fulfillment='delivery')
      or (o.status='ready' and p_status='delivered' and o.fulfillment='pickup');
  end if;
  if not ok then raise exception 'bad_transition'; end if;
  update public.store_orders set status=p_status,
    delivery_confirmed_at=case when p_status='delivered' and fulfillment='pickup' then now() else delivery_confirmed_at end,
    updated_at=now() where id=o.id;
  if p_status='delivered' and o.fulfillment='pickup' then perform public.store_finalize_order(o.id); end if;
end $$;

create or replace function public.store_track_order(p_track text) returns jsonb
language sql stable security definer set search_path=public as $$
  select jsonb_build_object('order_no',o.order_no,'status',o.status,'fulfillment',o.fulfillment,'subtotal',o.subtotal,'delivery_fee',o.delivery_fee,'total',o.total,'payment_status',o.payment_status,'payment_method',o.payment_method,'created_at',o.created_at,'delivery_confirmed_at',o.delivery_confirmed_at,'store_name',t.name,'invoice_id',o.invoice_id,'invoice_posting_status',o.invoice_posting_status,'inventory_posting_status',o.inventory_posting_status,
    'items',coalesce((select jsonb_agg(jsonb_build_object('name',i.product_name,'qty',i.qty,'price',i.unit_price)) from public.store_order_items i where i.order_id=o.id),'[]'::jsonb))
  from public.store_orders o join public.tenants t on t.id=o.tenant_id where o.track_token=p_track
$$;

revoke all on function public.store_finalize_order(uuid),public.store_place_order(uuid,uuid,text,text,text,jsonb,uuid),public.store_confirm_delivery(text,uuid,text),public.store_set_status(uuid,text) from public;
grant execute on function public.store_place_order(uuid,uuid,text,text,text,jsonb,uuid),public.store_confirm_delivery(text,uuid,text) to anon,authenticated;
grant execute on function public.store_set_status(uuid,text) to authenticated;
