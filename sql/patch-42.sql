-- patch-42: server-enforced five-second delivery confirmation sessions
create table if not exists public.delivery_confirm_sessions(
  id uuid primary key default gen_random_uuid(),
  rest_order_id uuid references public.rest_orders(id) on delete cascade,
  store_order_id uuid references public.store_orders(id) on delete cascade,
  customer_id uuid references public.rest_customers(id) on delete cascade,
  store_customer_id uuid references public.store_customers(id) on delete cascade,
  qr_hash text not null,
  scanned_at timestamptz not null default now(),
  expires_at timestamptz not null,
  confirmed_at timestamptz,
  created_at timestamptz not null default now(),
  check ((rest_order_id is not null) <> (store_order_id is not null)),
  check ((customer_id is not null) <> (store_customer_id is not null))
);
create index if not exists delivery_confirm_sessions_rest_idx on public.delivery_confirm_sessions(rest_order_id,customer_id,expires_at) where rest_order_id is not null;
create index if not exists delivery_confirm_sessions_store_idx on public.delivery_confirm_sessions(store_order_id,store_customer_id,expires_at) where store_order_id is not null;
alter table public.delivery_confirm_sessions enable row level security;
revoke all on public.delivery_confirm_sessions from anon,authenticated;
grant all on public.delivery_confirm_sessions to service_role;

create or replace function public.rs_start_delivery_confirmation(p_track text,p_customer uuid,p_qr_token text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare o public.rest_orders; c public.rest_customers; sid uuid; exp timestamptz;
begin
  if length(coalesce(p_qr_token,''))<>32 then raise exception 'bad_token'; end if;
  select * into o from public.rest_orders where track_token=p_track for update;
  if not found then raise exception 'not_found'; end if;
  select * into c from public.rest_customers where token=p_customer and id=o.customer_id and tenant_id=o.tenant_id;
  if not found then raise exception 'customer_mismatch'; end if;
  if o.status<>'out' or o.kind<>'delivery' then raise exception 'bad_state'; end if;
  if o.delivery_qr_hash is null or o.delivery_qr_expires_at<now() or o.delivery_qr_hash<>md5(p_qr_token) then raise exception 'invalid_or_expired_qr'; end if;
  exp:=least(o.delivery_qr_expires_at,now()+interval '10 minutes');
  insert into public.delivery_confirm_sessions(rest_order_id,customer_id,qr_hash,expires_at)
  values(o.id,c.id,o.delivery_qr_hash,exp) returning id into sid;
  return jsonb_build_object('session_id',sid,'confirm_after',now()+interval '5 seconds','expires_at',exp);
end $$;

create or replace function public.store_start_delivery_confirmation(p_track text,p_customer uuid,p_qr_token text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare o public.store_orders; c public.store_customers; sid uuid; exp timestamptz;
begin
  if length(coalesce(p_qr_token,''))<>32 then raise exception 'bad_token'; end if;
  select * into o from public.store_orders where track_token=p_track for update;
  if not found then raise exception 'not_found'; end if;
  select * into c from public.store_customers where token=p_customer and id=o.customer_id and tenant_id=o.tenant_id;
  if not found then raise exception 'customer_mismatch'; end if;
  if o.status<>'out' or o.fulfillment<>'delivery' then raise exception 'bad_state'; end if;
  if o.delivery_qr_hash is null or o.delivery_qr_expires_at<now() or o.delivery_qr_hash<>md5(p_qr_token) then raise exception 'invalid_or_expired_qr'; end if;
  exp:=least(o.delivery_qr_expires_at,now()+interval '10 minutes');
  insert into public.delivery_confirm_sessions(store_order_id,store_customer_id,qr_hash,expires_at)
  values(o.id,c.id,o.delivery_qr_hash,exp) returning id into sid;
  return jsonb_build_object('session_id',sid,'confirm_after',now()+interval '5 seconds','expires_at',exp);
end $$;

drop function if exists public.rs_confirm_delivery(text,uuid,text);
create function public.rs_confirm_delivery(p_track text,p_customer uuid,p_session_id text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare o public.rest_orders; c public.rest_customers; sess public.delivery_confirm_sessions; s public.store_payment_settings; sid uuid;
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
  return jsonb_build_object('ok',true,'delivered_at',now(),'settlement_status',case when sid is not null then 'release_requested' else 'not_applicable' end);
end $$;

drop function if exists public.store_confirm_delivery(text,uuid,text);
create function public.store_confirm_delivery(p_track text,p_customer uuid,p_session_id text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare o public.store_orders; c public.store_customers; sess public.delivery_confirm_sessions; s public.store_payment_settings; fee bigint; settlement_id uuid; posted jsonb; sid uuid;
begin
  select * into o from public.store_orders where track_token=p_track for update;
  if not found then raise exception 'not_found'; end if;
  select * into c from public.store_customers where token=p_customer and id=o.customer_id and tenant_id=o.tenant_id;
  if not found then raise exception 'customer_mismatch'; end if;
  begin sid:=p_session_id::uuid; exception when others then raise exception 'bad_confirmation_session'; end;
  select * into sess from public.delivery_confirm_sessions where id=sid and store_order_id=o.id and store_customer_id=c.id and confirmed_at is null and expires_at>now() for update;
  if not found then raise exception 'invalid_or_expired_confirmation'; end if;
  if now()<sess.scanned_at+interval '5 seconds' then raise exception 'confirmation_too_early'; end if;
  if o.status<>'out' or o.fulfillment<>'delivery' or o.delivery_qr_hash is null or o.delivery_qr_hash<>sess.qr_hash or o.delivery_qr_expires_at<now() then raise exception 'invalid_or_expired_qr'; end if;
  if o.payment_method in ('kashier','paymob') and o.payment_status<>'paid' then raise exception 'payment_not_confirmed'; end if;
  update public.store_orders set status='delivered',delivery_confirmed_at=now(),delivery_qr_hash=null,delivery_qr_expires_at=null,updated_at=now() where id=o.id;
  update public.delivery_confirm_sessions set confirmed_at=now() where id=sid;
  posted:=public.store_finalize_order(o.id);
  select * into s from public.store_payment_settings where tenant_id=o.tenant_id;
  if o.payment_method in ('kashier','paymob') and coalesce(s.escrow_enabled,false) and coalesce(s.escrow_provider_approved,false) then
    fee:=floor(o.total*coalesce(s.platform_fee_bps,0)::numeric/10000)::bigint;
    insert into public.merchant_settlements(tenant_id,branch_id,store_order_id,provider,provider_payment_ref,currency,gross_amount,platform_fee,net_amount,status,idempotency_key,release_requested_at)
    values(o.tenant_id,o.branch_id,o.id,o.payment_method,coalesce(o.pay_ref,''),'EGP',o.total,fee,o.total-fee,'release_requested','store-delivery:'||o.id::text,now())
    on conflict(store_order_id) do nothing returning id into settlement_id;
    update public.store_orders set settlement_status='release_requested' where id=o.id;
  end if;
  return jsonb_build_object('ok',true,'delivered_at',now(),'invoice',posted,'settlement_status',case when settlement_id is not null then 'release_requested' else 'not_applicable' end);
end $$;

revoke all on function public.rs_start_delivery_confirmation(text,uuid,text),public.store_start_delivery_confirmation(text,uuid,text),
 public.rs_confirm_delivery(text,uuid,text),public.store_confirm_delivery(text,uuid,text) from public;
grant execute on function public.rs_start_delivery_confirmation(text,uuid,text),public.store_start_delivery_confirmation(text,uuid,text),
 public.rs_confirm_delivery(text,uuid,text),public.store_confirm_delivery(text,uuid,text) to anon,authenticated;
