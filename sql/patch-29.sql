-- patch-29: enforce customer-controlled delivery and fail-closed escrow gateway exposure
alter table public.store_payment_settings
  add column if not exists escrow_provider_approved boolean not null default false;

create or replace function public.get_store_public_payment_methods(p_store_id uuid) returns jsonb
language sql stable security definer set search_path=public as $$
  select coalesce((
    select jsonb_build_object(
      'is_prepaid_enabled', s.is_prepaid_enabled,
      'active_gateway', s.active_gateway,
      'escrow_enabled', s.is_prepaid_enabled and s.escrow_enabled and s.escrow_provider_approved,
      'paymob', s.is_prepaid_enabled and s.escrow_enabled and s.escrow_provider_approved and s.active_gateway in ('paymob','both')
        and coalesce(s.paymob_api_key,'') <> '' and coalesce(s.paymob_integration_id,'') <> '' and coalesce(s.paymob_iframe_id,'') <> '' and coalesce(s.paymob_hmac_secret,'') <> '',
      'kashier', s.is_prepaid_enabled and s.escrow_enabled and s.escrow_provider_approved and s.active_gateway in ('kashier','both')
        and coalesce(s.kashier_merchant_id,'') <> '' and coalesce(s.kashier_api_key,'') <> '',
      'instapay_address', s.instapay_address, 'mobile_wallet_number', s.mobile_wallet_number
    )
    from public.store_payment_settings s join public.tenants t on t.id=s.tenant_id
    where s.tenant_id=p_store_id and t.is_active and t.sub_status <> 'expired'
  ), jsonb_build_object('is_prepaid_enabled',false,'escrow_enabled',false,'paymob',false,'kashier',false))
$$;

create or replace function public.rs_set_status(p_order uuid, p_status text) returns void
language plpgsql security definer set search_path=public as $$
declare o public.rest_orders; r text := public.cx_my_role(); ok boolean := false;
begin
  select * into o from public.rest_orders where id=p_order and tenant_id=public.cx_my_tenant();
  if not found then raise exception 'not_found'; end if;
  if r='driver' then
    if o.driver_id is distinct from auth.uid() then raise exception 'not_yours'; end if;
    -- Driver may mark the parcel as out for delivery, but only the buyer can confirm receipt.
    ok := o.status='ready' and p_status='out';
  elsif r in ('cfo','branch_manager','cashier') then
    ok := (p_status='cancelled' and o.status in ('new','preparing'))
       or (o.status='new' and p_status='preparing')
       or (o.status='preparing' and p_status='ready')
       or (o.status='ready' and p_status='out' and o.kind='delivery')
       or (o.status='ready' and p_status='delivered' and o.kind<>'delivery')
       or (o.status='out' and p_status='delivered' and o.kind<>'delivery');
  end if;
  if not ok then raise exception 'bad_transition'; end if;
  update public.rest_orders set status=p_status,updated_at=now() where id=p_order;
end $$;

create or replace function public.rs_confirm_delivery(p_track text, p_customer uuid, p_qr_token text) returns jsonb
language plpgsql security definer set search_path = public
as $$
declare o public.rest_orders; c public.rest_customers; s public.store_payment_settings; settlement_id uuid; fee bigint;
begin
  if length(coalesce(p_track,'')) <> 32 or length(coalesce(p_qr_token,'')) <> 32 then raise exception 'bad_token'; end if;
  select * into o from public.rest_orders where track_token=p_track for update;
  if not found then raise exception 'not_found'; end if;
  select * into c from public.rest_customers where token=p_customer and id=o.customer_id and tenant_id=o.tenant_id;
  if not found then raise exception 'customer_mismatch'; end if;
  if o.status <> 'out' or o.kind <> 'delivery' then raise exception 'bad_state'; end if;
  if o.delivery_qr_hash is null or o.delivery_qr_expires_at < now() or o.delivery_qr_hash <> md5(p_qr_token) then raise exception 'invalid_or_expired_qr'; end if;
  if o.payment_method in ('kashier','paymob') and o.payment_status <> 'paid' then raise exception 'payment_not_confirmed'; end if;
  update public.rest_orders set status='delivered',delivery_confirmed_at=now(),delivery_qr_hash=null,delivery_qr_expires_at=null,updated_at=now() where id=o.id;
  select * into s from public.store_payment_settings where tenant_id=o.tenant_id;
  if o.payment_method in ('kashier','paymob') and coalesce(s.escrow_enabled,false) and coalesce(s.escrow_provider_approved,false) then
    fee := floor(o.total * coalesce(s.platform_fee_bps,0)::numeric / 10000)::bigint;
    insert into public.merchant_settlements(tenant_id,branch_id,order_id,provider,provider_payment_ref,currency,gross_amount,platform_fee,net_amount,status,idempotency_key,release_requested_at)
    values(o.tenant_id,o.branch_id,o.id,o.payment_method,coalesce(o.pay_ref,''),'EGP',o.total,fee,o.total-fee,'release_requested','delivery:'||o.id::text,now())
    on conflict(order_id) do nothing returning id into settlement_id;
    update public.rest_orders set settlement_status='release_requested' where id=o.id;
  end if;
  return jsonb_build_object('ok',true,'delivered_at',now(),'settlement_status',
    case when settlement_id is not null then 'release_requested' else 'not_applicable' end);
end $$;

create or replace function public.store_manage_review(p_review uuid,p_status text,p_reply text default null) returns jsonb
language plpgsql security definer set search_path=public as $$
declare tid uuid := public.cx_my_tenant(); r public.store_reviews;
begin
  if tid is null or public.cx_my_role() not in ('cfo','branch_manager') then raise exception 'forbidden'; end if;
  if p_status not in ('published','rejected','pending') or length(coalesce(p_reply,''))>1200 then raise exception 'bad_review_status'; end if;
  update public.store_reviews set status=p_status,owner_reply=nullif(btrim(p_reply),''),updated_at=now()
    where id=p_review and tenant_id=tid returning * into r;
  if not found then raise exception 'not_found'; end if;
  return jsonb_build_object('ok',true,'status',r.status);
end $$;

revoke all on function public.get_store_public_payment_methods(uuid) from public;
grant execute on function public.get_store_public_payment_methods(uuid) to anon,authenticated;
revoke all on function public.store_manage_review(uuid,text,text) from public;
grant execute on function public.store_manage_review(uuid,text,text) to authenticated;
