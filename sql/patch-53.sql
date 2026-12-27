-- patch-53: turn delivered restaurant orders into unified invoices and ledger postings
alter table public.invoice_items alter column product_id drop not null;
alter table public.rest_order_items add column if not exists tax bigint not null default 0;
alter table public.rest_order_items add column if not exists cost bigint;
alter table public.rest_orders add column if not exists invoice_id uuid references public.invoices(id) on delete set null;
alter table public.rest_orders add column if not exists invoice_posting_status text not null default 'pending'
  check (invoice_posting_status in ('pending','posted','pending_branch'));
alter table public.rest_orders add column if not exists inventory_posting_status text not null default 'not_configured'
  check (inventory_posting_status in ('not_configured','posted','pending_recipe'));
create unique index if not exists rest_orders_invoice_id_uidx on public.rest_orders(invoice_id) where invoice_id is not null;
create unique index if not exists invoices_restaurant_source_uidx
  on public.invoices(tenant_id,source_order_id) where channel='restaurant' and source_order_id is not null;

create or replace function public.rs_finalize_order(p_order uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare
  o public.rest_orders; cust uuid; inv uuid; seq bigint; tax_total bigint;
  customer_name text; customer_phone text; customer_name_from_auth text; customer_phone_from_auth text;
  method text; accounting jsonb;
begin
  select * into o from public.rest_orders where id=p_order for update;
  if not found then raise exception 'not_found'; end if;
  if o.status<>'delivered' then raise exception 'order_not_delivered'; end if;
  if o.invoice_id is not null then
    accounting:=public.finance_post_invoice_internal(o.invoice_id);
    return jsonb_build_object('ok',true,'invoice_id',o.invoice_id,'invoice_status',o.invoice_posting_status,'inventory_status',o.inventory_posting_status,'accounting',accounting);
  end if;
  if o.branch_id is null then
    update public.rest_orders set invoice_posting_status='pending_branch' where id=o.id;
    return jsonb_build_object('ok',false,'reason','branch_required');
  end if;

  customer_name:=coalesce(nullif(trim(o.customer_name),''),'عميل المطعم');
  customer_phone:=nullif(trim(o.phone),'');
  if o.customer_id is not null then
    select c.name,c.phone into customer_name_from_auth,customer_phone_from_auth
    from public.rest_customers c where c.id=o.customer_id and c.tenant_id=o.tenant_id;
    customer_name:=coalesce(customer_name_from_auth,customer_name);
    customer_phone:=coalesce(customer_phone,customer_phone_from_auth);
  end if;
  if customer_phone is not null then
    select id into cust from public.customers where tenant_id=o.tenant_id and phone=customer_phone order by id limit 1;
    if cust is null then
      insert into public.customers(tenant_id,name,phone,address)
      values(o.tenant_id,customer_name,customer_phone,o.address) returning id into cust;
    end if;
  end if;

  insert into public.tenant_counters(tenant_id,name,value) values(o.tenant_id,'restaurant_invoice',1)
    on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
  tax_total:=coalesce((select sum(tax) from public.rest_order_items where order_id=o.id),0);
  inv:=gen_random_uuid();
  insert into public.invoices(id,tenant_id,branch_id,invoice_no,is_return,subtotal,discount,tax,total,change_given,customer_id,created_by,created_at,delivery_fee,channel,source_order_id)
  values(inv,o.tenant_id,o.branch_id,'RST-'||lpad(seq::text,7,'0'),false,o.subtotal,0,tax_total,o.total,0,cust,null,o.created_at,o.delivery_fee,'restaurant',o.id);

  insert into public.invoice_items(id,tenant_id,invoice_id,product_id,name,qty,unit_price,discount,tax,cost)
  select gen_random_uuid(),i.tenant_id,inv,null,i.name,i.qty,i.price,0,i.tax,i.cost
  from public.rest_order_items i where i.order_id=o.id;

  if o.payment_status='paid' then
    method:=coalesce(nullif(o.payment_method,''),'cash');
    insert into public.payments(id,tenant_id,invoice_id,method,amount,ref)
    values(gen_random_uuid(),o.tenant_id,inv,method,o.total,case when method='credit' then cust::text else null end);
  end if;
  accounting:=public.finance_post_invoice_internal(inv);
  update public.rest_orders set invoice_id=inv,invoice_posting_status='posted',inventory_posting_status='not_configured' where id=o.id;
  return jsonb_build_object('ok',true,'invoice_id',inv,'invoice_no','RST-'||lpad(seq::text,7,'0'),
    'invoice_status','posted','inventory_status','not_configured','accounting',accounting);
end $$;

create or replace function public.rs_confirm_delivery(p_track text,p_customer uuid,p_session_id text)
returns jsonb language plpgsql security definer set search_path=public as $function$
declare o public.rest_orders; c public.rest_customers; sess public.delivery_confirm_sessions; s public.store_payment_settings; sid uuid; posted jsonb;
begin
  select * into o from public.rest_orders where track_token=p_track for update;
  if not found then raise exception 'not_found'; end if;
  select * into c from public.rest_customers where token=p_customer and id=o.customer_id and tenant_id=o.tenant_id;
  if not found then raise exception 'customer_mismatch'; end if;
  begin sid:=p_session_id::uuid; exception when others then raise exception 'bad_confirmation_session'; end;
  select * into sess from public.delivery_confirm_sessions where id=sid and rest_order_id=o.id and customer_id=c.id and confirmed_at is null and expires_at>now() for update;
  if not found then raise exception 'invalid_or_expired_confirmation'; end if;
  if now()<sess.scanned_at+interval '5 seconds' then raise exception 'confirmation_too_early'; end if;
  if o.status<>'out' or o.kind<>'delivery' or o.delivery_qr_hash is null or o.delivery_qr_hash<>sess.qr_hash or o.delivery_qr_expires_at<now() then raise exception 'invalid_or_expired_qr'; end if;
  if o.payment_method in ('kashier','paymob') and o.payment_status<>'paid' then raise exception 'payment_not_confirmed'; end if;
  update public.rest_orders set status='delivered',delivery_confirmed_at=now(),delivery_qr_hash=null,delivery_qr_expires_at=null,updated_at=now() where id=o.id;
  update public.delivery_confirm_sessions set confirmed_at=now() where id=sid;
  posted:=public.rs_finalize_order(o.id);
  select * into s from public.store_payment_settings where tenant_id=o.tenant_id;
  if o.payment_method in ('kashier','paymob') and coalesce(s.escrow_enabled,false) and coalesce(s.escrow_provider_approved,false) then
    insert into public.merchant_settlements(tenant_id,branch_id,order_id,provider,provider_payment_ref,currency,gross_amount,platform_fee,net_amount,status,idempotency_key,release_requested_at)
    values(o.tenant_id,o.branch_id,o.id,o.payment_method,coalesce(o.pay_ref,''),'EGP',o.total,
      floor(o.total*coalesce(s.platform_fee_bps,0)::numeric/10000)::bigint,
      o.total-floor(o.total*coalesce(s.platform_fee_bps,0)::numeric/10000)::bigint,
      'release_requested','delivery:'||o.id::text,now())
    on conflict(order_id) do nothing returning id into sid;
    update public.rest_orders set settlement_status='release_requested' where id=o.id;
  end if;
  return jsonb_build_object('ok',true,'delivered_at',now(),'invoice',posted,
    'settlement_status',case when sid is not null then 'release_requested' else 'not_applicable' end);
end $function$;

create or replace function public.rs_set_status(p_order uuid,p_status text)
returns void language plpgsql security definer set search_path=public as $function$
declare o public.rest_orders; r text:=public.cx_my_role(); ok boolean:=false;
begin
  select * into o from public.rest_orders where id=p_order and tenant_id=public.cx_my_tenant();
  if not found then raise exception 'not_found'; end if;
  if r='driver' then
    if o.driver_id is distinct from auth.uid() then raise exception 'not_yours'; end if;
    ok:=o.status='ready' and p_status='out';
  elsif r in ('cfo','branch_manager','cashier') then
    ok:=(p_status='cancelled' and o.status in ('new','preparing'))
       or (o.status='new' and p_status='preparing')
       or (o.status='preparing' and p_status='ready')
       or (o.status='ready' and p_status='out' and o.kind='delivery')
       or (o.status='ready' and p_status='delivered' and o.kind<>'delivery')
       or (o.status='out' and p_status='delivered' and o.kind<>'delivery');
  end if;
  if not ok then raise exception 'bad_transition'; end if;
  update public.rest_orders set status=p_status,updated_at=now() where id=p_order;
  if p_status='delivered' then perform public.rs_finalize_order(o.id); end if;
end $function$;

revoke all on function public.rs_finalize_order(uuid) from public,anon,authenticated;
