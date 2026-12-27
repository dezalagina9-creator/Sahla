-- patch-28: public store analytics, verified reviews, delivery QR confirmation and settlement ledger
-- Safe additive migration. Escrow remains disabled until a PSP contract/API explicitly supports delayed settlement.
alter table public.rest_orders
  add column if not exists delivery_qr_hash text,
  add column if not exists delivery_qr_expires_at timestamptz,
  add column if not exists delivery_confirmed_at timestamptz,
  add column if not exists settlement_status text not null default 'not_applicable';

alter table public.rest_orders drop constraint if exists rest_orders_settlement_status_check;
alter table public.rest_orders add constraint rest_orders_settlement_status_check
  check (settlement_status in ('not_applicable','awaiting_hold','held','release_requested','released','refund_pending','refunded','disputed'));

alter table public.store_payment_settings
  add column if not exists escrow_enabled boolean not null default false,
  add column if not exists platform_fee_bps integer not null default 0,
  add column if not exists settlement_provider text;

alter table public.store_payment_settings drop constraint if exists store_payment_settings_platform_fee_bps_check;
alter table public.store_payment_settings add constraint store_payment_settings_platform_fee_bps_check
  check (platform_fee_bps between 0 and 3000);

create table if not exists public.store_events (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  branch_id uuid references public.branches(id) on delete set null,
  event_type text not null check (event_type in ('store_view','product_view','product_click','contact_click','add_to_cart','checkout_started','order_placed','purchase')),
  visitor_hash text not null,
  session_hash text not null,
  product_ref text,
  source text,
  referrer_host text,
  device_type text check (device_type is null or device_type in ('mobile','tablet','desktop','unknown')),
  created_at timestamptz not null default now()
);
create index if not exists store_events_tenant_created_idx on public.store_events(tenant_id, created_at desc);
create index if not exists store_events_tenant_type_created_idx on public.store_events(tenant_id, event_type, created_at desc);
create index if not exists store_events_visitor_created_idx on public.store_events(tenant_id, visitor_hash, created_at desc);

create table if not exists public.store_reviews (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  branch_id uuid references public.branches(id) on delete set null,
  order_id uuid not null unique references public.rest_orders(id) on delete restrict,
  customer_id uuid not null references public.rest_customers(id) on delete restrict,
  rating smallint not null check (rating between 1 and 5),
  body text check (body is null or length(body) <= 1200),
  status text not null default 'pending' check (status in ('pending','published','rejected')),
  owner_reply text check (owner_reply is null or length(owner_reply) <= 1200),
  verified_purchase boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists store_reviews_public_rank_idx on public.store_reviews(tenant_id, status, created_at desc);
create index if not exists store_reviews_rating_idx on public.store_reviews(tenant_id, rating) where status = 'published';

create table if not exists public.merchant_settlements (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  branch_id uuid references public.branches(id) on delete set null,
  order_id uuid not null unique references public.rest_orders(id) on delete restrict,
  provider text not null,
  provider_payment_ref text not null,
  currency text not null default 'EGP',
  gross_amount bigint not null check (gross_amount > 0),
  platform_fee bigint not null default 0 check (platform_fee >= 0),
  net_amount bigint not null check (net_amount >= 0),
  status text not null default 'held' check (status in ('held','release_requested','released','refund_pending','refunded','disputed','failed')),
  idempotency_key text not null unique,
  provider_settlement_ref text,
  release_requested_at timestamptz,
  released_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (gross_amount = platform_fee + net_amount)
);
create index if not exists merchant_settlements_tenant_status_idx on public.merchant_settlements(tenant_id, status, created_at desc);

alter table public.store_events enable row level security;
alter table public.store_reviews enable row level security;
alter table public.merchant_settlements enable row level security;
revoke all on public.store_events from anon, authenticated;
revoke all on public.store_reviews from anon, authenticated;
revoke all on public.merchant_settlements from anon, authenticated;
grant all on public.merchant_settlements to service_role;

create or replace function public.store_track_event(
  p_tenant_id uuid, p_event_type text, p_visitor_key text, p_session_key text,
  p_product_ref text default null, p_source text default null, p_referrer_host text default null,
  p_device_type text default 'unknown'
) returns void
language plpgsql security definer set search_path = public
as $$
begin
  if p_event_type not in ('store_view','product_view','product_click','contact_click','add_to_cart','checkout_started','order_placed','purchase') then
    raise exception 'bad_event';
  end if;
  if length(coalesce(p_visitor_key,'')) < 16 or length(coalesce(p_visitor_key,'')) > 128
     or length(coalesce(p_session_key,'')) < 16 or length(coalesce(p_session_key,'')) > 128 then
    raise exception 'bad_visitor_key';
  end if;
  if not exists (
    select 1 from public.public_profiles pp join public.tenants t on t.id = pp.tenant_id
    where pp.tenant_id = p_tenant_id and pp.listed and t.is_active and t.sub_status <> 'expired'
  ) then raise exception 'store_unavailable'; end if;
  insert into public.store_events(tenant_id,event_type,visitor_hash,session_hash,product_ref,source,referrer_host,device_type)
  values (p_tenant_id,p_event_type,md5(p_visitor_key),md5(p_session_key),
    left(nullif(p_product_ref,''),120),left(nullif(p_source,''),120),left(nullif(p_referrer_host,''),160),
    case when p_device_type in ('mobile','tablet','desktop') then p_device_type else 'unknown' end);
end $$;

create or replace function public.pub_store_rating(p_tenant_id uuid) returns jsonb
language sql stable security definer set search_path = public
as $$
  select jsonb_build_object(
    'average', coalesce(round(avg(r.rating)::numeric,2),0),
    'count', count(r.id),
    'distribution', jsonb_build_object(
      '1', count(r.id) filter (where r.rating=1),
      '2', count(r.id) filter (where r.rating=2),
      '3', count(r.id) filter (where r.rating=3),
      '4', count(r.id) filter (where r.rating=4),
      '5', count(r.id) filter (where r.rating=5)
    )
  )
  from public.store_reviews r
  join public.public_profiles pp on pp.tenant_id=r.tenant_id and pp.listed
  join public.tenants t on t.id=r.tenant_id and t.is_active and t.sub_status <> 'expired'
  where r.tenant_id=p_tenant_id and r.status='published'
$$;

create or replace function public.pub_store_reviews(p_tenant_id uuid, p_limit integer default 10) returns jsonb
language sql stable security definer set search_path = public
as $$
  select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select jsonb_build_object('rating',r.rating,'body',r.body,'owner_reply',r.owner_reply,'created_at',r.created_at,'verified_purchase',r.verified_purchase) as x
    from public.store_reviews r
    join public.public_profiles pp on pp.tenant_id=r.tenant_id and pp.listed
    join public.tenants t on t.id=r.tenant_id and t.is_active and t.sub_status <> 'expired'
    where r.tenant_id=p_tenant_id and r.status='published'
    order by r.created_at desc limit greatest(1,least(coalesce(p_limit,10),30))
  ) q
$$;

create or replace function public.rs_issue_delivery_qr(p_order uuid) returns jsonb
language plpgsql security definer set search_path = public
as $$
declare o public.rest_orders; v_token text;
begin
  if auth.uid() is null or public.cx_my_role() <> 'driver' then raise exception 'forbidden'; end if;
  select * into o from public.rest_orders where id=p_order and tenant_id=public.cx_my_tenant() for update;
  if not found then raise exception 'not_found'; end if;
  if o.driver_id is distinct from auth.uid() then raise exception 'not_yours'; end if;
  if o.status <> 'out' or o.kind <> 'delivery' then raise exception 'bad_state'; end if;
  if o.payment_method in ('kashier','paymob') and o.payment_status <> 'paid' then raise exception 'payment_not_confirmed'; end if;
  v_token := replace(gen_random_uuid()::text,'-','');
  update public.rest_orders set delivery_qr_hash=md5(v_token), delivery_qr_expires_at=now()+interval '15 minutes',
    updated_at=now() where id=o.id;
  return jsonb_build_object('qr_token',v_token,'expires_at',now()+interval '15 minutes','order_no',o.order_no);
end $$;

create or replace function public.rs_confirm_delivery(p_track text, p_customer uuid, p_qr_token text) returns jsonb
language plpgsql security definer set search_path = public
as $$
declare o public.rest_orders; c public.rest_customers; s public.store_payment_settings; settlement_id uuid;
begin
  if length(coalesce(p_track,'')) <> 32 or length(coalesce(p_qr_token,'')) <> 32 then raise exception 'bad_token'; end if;
  select * into o from public.rest_orders where track_token=p_track for update;
  if not found then raise exception 'not_found'; end if;
  select * into c from public.rest_customers where token=p_customer and id=o.customer_id and tenant_id=o.tenant_id;
  if not found then raise exception 'customer_mismatch'; end if;
  if o.status <> 'out' or o.kind <> 'delivery' then raise exception 'bad_state'; end if;
  if o.delivery_qr_hash is null or o.delivery_qr_expires_at < now() or o.delivery_qr_hash <> md5(p_qr_token) then raise exception 'invalid_or_expired_qr'; end if;
  if o.payment_method in ('kashier','paymob') and o.payment_status <> 'paid' then raise exception 'payment_not_confirmed'; end if;

  update public.rest_orders set status='delivered', delivery_confirmed_at=now(), delivery_qr_hash=null,
    delivery_qr_expires_at=null, updated_at=now() where id=o.id;

  select * into s from public.store_payment_settings where tenant_id=o.tenant_id;
  if o.payment_method in ('kashier','paymob') and coalesce(s.escrow_enabled,false) then
    insert into public.merchant_settlements(tenant_id,branch_id,order_id,provider,provider_payment_ref,currency,gross_amount,platform_fee,net_amount,status,idempotency_key,release_requested_at)
    values (o.tenant_id,o.branch_id,o.id,o.payment_method,coalesce(o.pay_ref,''),'EGP',o.total,
      floor(o.total * coalesce(s.platform_fee_bps,0)::numeric / 10000)::bigint,
      o.total-floor(o.total * coalesce(s.platform_fee_bps,0)::numeric / 10000)::bigint,
      'release_requested','delivery:'||o.id::text,now())
    on conflict (order_id) do nothing returning id into settlement_id;
    update public.rest_orders set settlement_status='release_requested' where id=o.id;
  end if;
  return jsonb_build_object('ok',true,'delivered_at',now(),'settlement_status',
    case when settlement_id is not null then 'release_requested' else 'not_applicable' end);
end $$;

create or replace function public.rs_submit_store_review(p_track text, p_customer uuid, p_rating integer, p_body text default null) returns jsonb
language plpgsql security definer set search_path = public
as $$
declare o public.rest_orders; c public.rest_customers; rid uuid;
begin
  if p_rating not between 1 and 5 or length(coalesce(p_body,'')) > 1200 then raise exception 'bad_review'; end if;
  select * into o from public.rest_orders where track_token=p_track;
  if not found or o.status <> 'delivered' or o.delivery_confirmed_at is null then raise exception 'order_not_delivered'; end if;
  select * into c from public.rest_customers where token=p_customer and id=o.customer_id and tenant_id=o.tenant_id;
  if not found then raise exception 'customer_mismatch'; end if;
  insert into public.store_reviews(tenant_id,branch_id,order_id,customer_id,rating,body,status)
  values(o.tenant_id,o.branch_id,o.id,c.id,p_rating,nullif(btrim(p_body),''),'pending')
  on conflict(order_id) do nothing returning id into rid;
  if rid is null then raise exception 'review_already_exists'; end if;
  return jsonb_build_object('ok',true,'review_id',rid,'status','pending');
end $$;

create or replace function public.store_analytics_summary(p_from timestamptz default now()-interval '30 days', p_to timestamptz default now()) returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare tid uuid := public.cx_my_tenant(); r jsonb;
begin
  if tid is null or public.cx_my_role() not in ('cfo','branch_manager','cashier') then raise exception 'forbidden'; end if;
  if p_from is null or p_to is null or p_from >= p_to or p_to > now()+interval '1 day' then raise exception 'bad_range'; end if;
  select jsonb_build_object(
    'visits',count(*) filter(where event_type='store_view'),
    'unique_visitors',count(distinct visitor_hash) filter(where event_type='store_view'),
    'product_views',count(*) filter(where event_type='product_view'),
    'product_clicks',count(*) filter(where event_type='product_click'),
    'contact_clicks',count(*) filter(where event_type='contact_click'),
    'add_to_cart',count(*) filter(where event_type='add_to_cart'),
    'checkout_started',count(*) filter(where event_type='checkout_started'),
    'orders',count(*) filter(where event_type='order_placed'),
    'purchases',count(*) filter(where event_type='purchase')
  ) into r from public.store_events where tenant_id=tid and created_at>=p_from and created_at<p_to;
  return coalesce(r,'{}'::jsonb);
end $$;

revoke all on function public.store_track_event(uuid,text,text,text,text,text,text,text) from public;
revoke all on function public.pub_store_rating(uuid), public.pub_store_reviews(uuid,integer) from public;
revoke all on function public.rs_issue_delivery_qr(uuid), public.rs_confirm_delivery(text,uuid,text), public.rs_submit_store_review(text,uuid,integer,text), public.store_analytics_summary(timestamptz,timestamptz) from public;
grant execute on function public.store_track_event(uuid,text,text,text,text,text,text,text) to anon, authenticated;
grant execute on function public.pub_store_rating(uuid), public.pub_store_reviews(uuid,integer) to anon, authenticated;
grant execute on function public.rs_issue_delivery_qr(uuid) to authenticated;
grant execute on function public.rs_confirm_delivery(text,uuid,text), public.rs_submit_store_review(text,uuid,integer,text) to anon, authenticated;
grant execute on function public.store_analytics_summary(timestamptz,timestamptz) to authenticated;
