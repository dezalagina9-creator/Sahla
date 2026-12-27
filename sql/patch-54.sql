-- patch-54: separate restaurant confirmation-session and settlement identifiers
create or replace function public.rs_confirm_delivery(p_track text,p_customer uuid,p_session_id text)
returns jsonb language plpgsql security definer set search_path=public as $function$
declare
  o public.rest_orders; c public.rest_customers; sess public.delivery_confirm_sessions;
  s public.store_payment_settings; session_id uuid; settlement_id uuid; posted jsonb;
begin
  select * into o from public.rest_orders where track_token=p_track for update;
  if not found then raise exception 'not_found'; end if;
  select * into c from public.rest_customers where token=p_customer and id=o.customer_id and tenant_id=o.tenant_id;
  if not found then raise exception 'customer_mismatch'; end if;
  begin session_id:=p_session_id::uuid; exception when others then raise exception 'bad_confirmation_session'; end;
  select * into sess from public.delivery_confirm_sessions
  where id=session_id and rest_order_id=o.id and customer_id=c.id and confirmed_at is null and expires_at>now()
  for update;
  if not found then raise exception 'invalid_or_expired_confirmation'; end if;
  if now()<sess.scanned_at+interval '5 seconds' then raise exception 'confirmation_too_early'; end if;
  if o.status<>'out' or o.kind<>'delivery' or o.delivery_qr_hash is null or o.delivery_qr_hash<>sess.qr_hash or o.delivery_qr_expires_at<now() then raise exception 'invalid_or_expired_qr'; end if;
  if o.payment_method in ('kashier','paymob') and o.payment_status<>'paid' then raise exception 'payment_not_confirmed'; end if;
  update public.rest_orders set status='delivered',delivery_confirmed_at=now(),delivery_qr_hash=null,delivery_qr_expires_at=null,updated_at=now() where id=o.id;
  update public.delivery_confirm_sessions set confirmed_at=now() where id=session_id;
  posted:=public.rs_finalize_order(o.id);
  select * into s from public.store_payment_settings where tenant_id=o.tenant_id;
  if o.payment_method in ('kashier','paymob') and coalesce(s.escrow_enabled,false) and coalesce(s.escrow_provider_approved,false) then
    insert into public.merchant_settlements(tenant_id,branch_id,order_id,provider,provider_payment_ref,currency,gross_amount,platform_fee,net_amount,status,idempotency_key,release_requested_at)
    values(o.tenant_id,o.branch_id,o.id,o.payment_method,coalesce(o.pay_ref,''),'EGP',o.total,
      floor(o.total*coalesce(s.platform_fee_bps,0)::numeric/10000)::bigint,
      o.total-floor(o.total*coalesce(s.platform_fee_bps,0)::numeric/10000)::bigint,
      'release_requested','delivery:'||o.id::text,now())
    on conflict(order_id) do nothing returning id into settlement_id;
    update public.rest_orders set settlement_status='release_requested' where id=o.id;
  end if;
  return jsonb_build_object('ok',true,'delivered_at',now(),'invoice',posted,
    'settlement_status',case when settlement_id is not null then 'release_requested' else 'not_applicable' end);
end $function$;
