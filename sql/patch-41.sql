-- patch-41: reserve public storefront stock when an order is accepted
create table if not exists public.store_stock_reservations(
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  order_id uuid not null references public.store_orders(id) on delete cascade,
  warehouse_id uuid not null references public.warehouses(id) on delete restrict,
  product_id uuid not null references public.products(id) on delete restrict,
  qty numeric not null check(qty>0),
  status text not null default 'reserved' check(status in ('reserved','consumed','released')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(order_id,warehouse_id,product_id)
);
create index if not exists store_stock_reservations_live_idx on public.store_stock_reservations(tenant_id,warehouse_id,product_id) where status='reserved';
create index if not exists store_stock_reservations_order_idx on public.store_stock_reservations(order_id,status);
alter table public.store_stock_reservations enable row level security;
revoke all on public.store_stock_reservations from anon,authenticated;
grant all on public.store_stock_reservations to service_role;

create or replace view public.warehouse_stock as
with balances as (
  select tenant_id,warehouse_id,product_id,sum(qty) as qty from public.stock_movements group by tenant_id,warehouse_id,product_id
), reserved as (
  select tenant_id,warehouse_id,product_id,sum(qty) as qty from public.store_stock_reservations where status='reserved' group by tenant_id,warehouse_id,product_id
)
select coalesce(b.tenant_id,r.tenant_id) as tenant_id,coalesce(b.warehouse_id,r.warehouse_id) as warehouse_id,
  coalesce(b.product_id,r.product_id) as product_id,coalesce(b.qty,0)-coalesce(r.qty,0) as qty
from balances b full join reserved r using(tenant_id,warehouse_id,product_id);

create or replace function public.store_place_order(
  p_tenant_id uuid,p_customer uuid,p_fulfillment text,p_address text,p_notes text,p_items jsonb,p_branch_id uuid default null
) returns jsonb language plpgsql security definer set search_path=public
as $$
declare t public.tenants; pp public.public_profiles; c public.store_customers; br uuid; wh uuid; n integer; sub bigint:=0; fee bigint:=0; o public.store_orders; it jsonb; pr public.products; q integer; total bigint; tax bigint; item record; available numeric;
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
  if br is not null then
    select id into wh from public.warehouses where tenant_id=p_tenant_id and branch_id=br and kind='branch' order by id limit 1;
    if wh is null then select id into wh from public.warehouses where tenant_id=p_tenant_id and kind='main' order by id limit 1; end if;
  end if;
  if wh is not null then
    for item in select product_id,sum(qty) as qty from public.store_order_items where order_id=o.id group by product_id order by product_id loop
      perform pg_advisory_xact_lock(hashtext(wh::text||':'||item.product_id::text));
      select coalesce(sum(qty),0) into available from public.stock_movements where tenant_id=p_tenant_id and warehouse_id=wh and product_id=item.product_id;
      available:=available-coalesce((select sum(qty) from public.store_stock_reservations where tenant_id=p_tenant_id and warehouse_id=wh and product_id=item.product_id and status='reserved'),0);
      if available<item.qty then raise exception 'insufficient_stock'; end if;
      insert into public.store_stock_reservations(tenant_id,order_id,warehouse_id,product_id,qty)
      values(p_tenant_id,o.id,wh,item.product_id,item.qty);
    end loop;
  end if;
  return jsonb_build_object('id',o.id,'track',o.track_token,'order_no',o.order_no,'total',o.total);
end $$;

create or replace function public.store_finalize_order(p_order uuid) returns jsonb
language plpgsql security definer set search_path=public as $$
declare o public.store_orders; cust uuid; inv uuid; wh uuid; seq bigint; tax_total bigint; missing_product boolean; enough boolean; item record; has_reservation boolean;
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
  if cust is null then insert into public.customers(tenant_id,name,phone,address) values(o.tenant_id,o.customer_name,o.phone,o.address) returning id into cust; end if;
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
  for item in select product_id from public.store_order_items where order_id=o.id group by product_id order by product_id loop
    perform pg_advisory_xact_lock(hashtext(wh::text||':'||item.product_id::text));
  end loop;
  select exists(select 1 from public.store_stock_reservations where order_id=o.id and status='reserved') into has_reservation;
  select not exists(
    select 1 from (select product_id,sum(qty) as qty from public.store_order_items where order_id=o.id group by product_id) i
    where coalesce((select sum(sm.qty) from public.stock_movements sm where sm.tenant_id=o.tenant_id and sm.warehouse_id=wh and sm.product_id=i.product_id),0)<i.qty
  ) into enough;
  if not enough then
    update public.store_orders set invoice_id=inv,invoice_posting_status='posted',inventory_posting_status='insufficient_stock' where id=o.id;
    return jsonb_build_object('ok',true,'invoice_id',inv,'invoice_status','posted','inventory_status','insufficient_stock');
  end if;
  for item in select product_id,sum(qty) as qty from public.store_order_items where order_id=o.id group by product_id loop
    insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by)
    values(gen_random_uuid(),o.tenant_id,wh,item.product_id,-item.qty,'sale','store_order',o.id,null);
  end loop;
  update public.store_stock_reservations set status='consumed',updated_at=now() where order_id=o.id and status='reserved';
  update public.store_orders set invoice_id=inv,invoice_posting_status='posted',inventory_posting_status='posted' where id=o.id;
  return jsonb_build_object('ok',true,'invoice_id',inv,'invoice_status','posted','inventory_status','posted','reservation_used',has_reservation);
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
  if p_status='cancelled' then update public.store_stock_reservations set status='released',updated_at=now() where order_id=o.id and status='reserved'; end if;
  if p_status='delivered' and o.fulfillment='pickup' then perform public.store_finalize_order(o.id); end if;
end $$;

revoke all on function public.store_place_order(uuid,uuid,text,text,text,jsonb,uuid),public.store_finalize_order(uuid),public.store_set_status(uuid,text) from public;
grant execute on function public.store_place_order(uuid,uuid,text,text,text,jsonb,uuid) to anon,authenticated;
grant execute on function public.store_set_status(uuid,text) to authenticated;
