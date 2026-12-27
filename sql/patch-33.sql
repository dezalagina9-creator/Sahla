-- patch-33: general retail/service storefront orders and customer delivery confirmation
create table if not exists public.store_customers (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  phone text not null,
  name text,
  pin_hash text not null,
  token uuid not null unique default gen_random_uuid(),
  created_at timestamptz not null default now(),
  unique(tenant_id,phone)
);
create index if not exists store_customers_tenant_idx on public.store_customers(tenant_id);

create table if not exists public.store_orders (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  branch_id uuid references public.branches(id) on delete set null,
  order_no integer not null,
  customer_id uuid not null references public.store_customers(id) on delete restrict,
  customer_name text not null,
  phone text not null,
  fulfillment text not null check (fulfillment in ('delivery','pickup')),
  address text,
  notes text,
  status text not null default 'new' check (status in ('new','preparing','ready','out','delivered','cancelled')),
  subtotal bigint not null check (subtotal >= 0),
  delivery_fee bigint not null default 0 check (delivery_fee >= 0),
  total bigint not null check (total >= 0),
  driver_id uuid,
  track_token text not null unique default replace(gen_random_uuid()::text,'-',''),
  payment_status text not null default 'unpaid' check (payment_status in ('unpaid','paid','failed','refunded')),
  payment_method text,
  pay_ref text,
  delivery_qr_hash text,
  delivery_qr_expires_at timestamptz,
  delivery_confirmed_at timestamptz,
  settlement_status text not null default 'not_applicable' check (settlement_status in ('not_applicable','awaiting_hold','held','release_requested','released','refund_pending','refunded','disputed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists store_orders_tenant_status_created_idx on public.store_orders(tenant_id,status,created_at desc);
create index if not exists store_orders_driver_status_idx on public.store_orders(driver_id,status,created_at desc) where driver_id is not null;
create index if not exists store_orders_customer_created_idx on public.store_orders(customer_id,created_at desc);
create unique index if not exists store_orders_delivery_qr_hash_uidx on public.store_orders(delivery_qr_hash) where delivery_qr_hash is not null;

create table if not exists public.store_order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.store_orders(id) on delete cascade,
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  product_name text not null,
  qty integer not null check (qty between 1 and 99),
  unit_price bigint not null check (unit_price >= 0),
  line_total bigint not null check (line_total >= 0),
  created_at timestamptz not null default now()
);
create index if not exists store_order_items_order_idx on public.store_order_items(order_id);
create index if not exists store_order_items_tenant_product_idx on public.store_order_items(tenant_id,product_id) where product_id is not null;

alter table public.store_reviews alter column order_id drop not null;
alter table public.store_reviews add column if not exists store_order_id uuid references public.store_orders(id) on delete restrict;
alter table public.store_reviews drop constraint if exists store_reviews_one_order_source_check;
alter table public.store_reviews add constraint store_reviews_one_order_source_check
  check ((order_id is not null) <> (store_order_id is not null));
create unique index if not exists store_reviews_store_order_uidx on public.store_reviews(store_order_id) where store_order_id is not null;

alter table public.merchant_settlements alter column order_id drop not null;
alter table public.merchant_settlements add column if not exists store_order_id uuid references public.store_orders(id) on delete restrict;
alter table public.merchant_settlements drop constraint if exists merchant_settlements_one_order_source_check;
alter table public.merchant_settlements add constraint merchant_settlements_one_order_source_check
  check ((order_id is not null) <> (store_order_id is not null));
create unique index if not exists merchant_settlements_store_order_uidx on public.merchant_settlements(store_order_id) where store_order_id is not null;
create index if not exists merchant_settlements_store_order_idx on public.merchant_settlements(store_order_id) where store_order_id is not null;

alter table public.store_customers enable row level security;
alter table public.store_orders enable row level security;
alter table public.store_order_items enable row level security;
revoke all on public.store_customers,public.store_orders,public.store_order_items from anon,authenticated;
grant all on public.store_customers,public.store_orders,public.store_order_items to service_role;

create or replace function public.store_customer_auth(p_tenant_id uuid,p_phone text,p_pin text,p_name text default null) returns jsonb
language plpgsql security definer set search_path=public,extensions
as $$
declare t public.tenants; c public.store_customers; ph text := regexp_replace(coalesce(p_phone,''),'[^0-9+]','','g');
begin
  select * into t from public.tenants where id=p_tenant_id and is_active and sub_status<>'expired';
  if not found or not exists(select 1 from public.public_profiles where tenant_id=p_tenant_id and listed and show_catalog) then raise exception 'store_unavailable'; end if;
  if length(regexp_replace(ph,'\\D','','g'))<8 or length(ph)>16 or p_pin !~ '^\\d{4,8}$' then raise exception 'bad_input'; end if;
  select * into c from public.store_customers where tenant_id=p_tenant_id and phone=ph;
  if not found then
    insert into public.store_customers(tenant_id,phone,name,pin_hash) values(p_tenant_id,ph,nullif(left(trim(p_name),80),''),crypt(p_pin,gen_salt('bf'))) returning * into c;
  elsif c.pin_hash <> crypt(p_pin,c.pin_hash) then raise exception 'wrong_pin';
  elsif c.name is null and nullif(trim(p_name),'') is not null then update public.store_customers set name=left(trim(p_name),80) where id=c.id returning * into c;
  end if;
  return jsonb_build_object('token',c.token,'name',c.name,'phone',c.phone);
end $$;

create or replace function public.store_place_order(
  p_tenant_id uuid,p_customer uuid,p_fulfillment text,p_address text,p_notes text,p_items jsonb,p_branch_id uuid default null
) returns jsonb language plpgsql security definer set search_path=public
as $$
declare t public.tenants; pp public.public_profiles; c public.store_customers; br uuid; n integer; sub bigint:=0; fee bigint:=0; o public.store_orders; it jsonb; pr public.products; q integer; total bigint;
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
  insert into public.store_orders(tenant_id,branch_id,order_no,customer_id,customer_name,phone,fulfillment,address,notes,subtotal,delivery_fee,total)
  values(p_tenant_id,br,n,c.id,coalesce(c.name,'عميل'),c.phone,p_fulfillment,left(nullif(trim(p_address),''),400),left(nullif(trim(p_notes),''),500),sub,fee,total)
  returning * into o;
  for it in select * from jsonb_array_elements(p_items) loop
    q:=least(99,greatest(1,coalesce((it->>'qty')::integer,1)));
    select * into pr from public.products where id=(it->>'id')::uuid and tenant_id=p_tenant_id and is_active and is_public;
    insert into public.store_order_items(order_id,tenant_id,product_id,product_name,qty,unit_price,line_total)
    values(o.id,p_tenant_id,pr.id,pr.name,q,pr.price::bigint,pr.price::bigint*q);
  end loop;
  return jsonb_build_object('id',o.id,'track',o.track_token,'order_no',o.order_no,'total',o.total);
end $$;

create or replace function public.store_my_orders(p_customer uuid) returns jsonb
language sql stable security definer set search_path=public as $$
  select coalesce(jsonb_agg(jsonb_build_object('track',o.track_token,'order_no',o.order_no,'status',o.status,'total',o.total,'created_at',o.created_at) order by o.created_at desc),'[]'::jsonb)
  from public.store_orders o join public.store_customers c on c.id=o.customer_id where c.token=p_customer
$$;

create or replace function public.store_track_order(p_track text) returns jsonb
language sql stable security definer set search_path=public as $$
  select jsonb_build_object('order_no',o.order_no,'status',o.status,'fulfillment',o.fulfillment,'subtotal',o.subtotal,'delivery_fee',o.delivery_fee,'total',o.total,'payment_status',o.payment_status,'payment_method',o.payment_method,'created_at',o.created_at,'delivery_confirmed_at',o.delivery_confirmed_at,'store_name',t.name,
    'items',coalesce((select jsonb_agg(jsonb_build_object('name',i.product_name,'qty',i.qty,'price',i.unit_price)) from public.store_order_items i where i.order_id=o.id),'[]'::jsonb))
  from public.store_orders o join public.tenants t on t.id=o.tenant_id where o.track_token=p_track
$$;

create or replace function public.store_driver_orders() returns jsonb
language plpgsql stable security definer set search_path=public as $$
declare tid uuid:=public.cx_my_tenant();
begin
  if tid is null or public.cx_my_role()<>'driver' then raise exception 'forbidden'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id',o.id,'order_no',o.order_no,'status',o.status,'customer_name',o.customer_name,'phone',o.phone,'address',o.address,'total',o.total,'driver_id',o.driver_id,'created_at',o.created_at,'items',(select coalesce(jsonb_agg(jsonb_build_object('name',i.product_name,'qty',i.qty)),'[]'::jsonb) from public.store_order_items i where i.order_id=o.id)) order by o.created_at desc),'[]'::jsonb)
    from public.store_orders o where o.tenant_id=tid and o.driver_id=auth.uid() and o.status not in ('delivered','cancelled'));
end $$;

create or replace function public.store_assign_driver(p_order uuid,p_driver uuid) returns void
language plpgsql security definer set search_path=public as $$
declare tid uuid:=public.cx_my_tenant();
begin
  if tid is null or public.cx_my_role() not in ('cfo','branch_manager','cashier') then raise exception 'forbidden'; end if;
  if p_driver is not null and not exists(select 1 from public.profiles where user_id=p_driver and tenant_id=tid and role='driver' and is_active) then raise exception 'bad_driver'; end if;
  update public.store_orders set driver_id=p_driver,updated_at=now() where id=p_order and tenant_id=tid and status in ('new','preparing','ready');
  if not found then raise exception 'not_found_or_bad_state'; end if;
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
  update public.store_orders set status=p_status,updated_at=now() where id=o.id;
end $$;

create or replace function public.store_issue_delivery_qr(p_order uuid) returns jsonb
language plpgsql security definer set search_path=public as $$
declare o public.store_orders; tok text;
begin
  if auth.uid() is null or public.cx_my_role()<>'driver' then raise exception 'forbidden'; end if;
  select * into o from public.store_orders where id=p_order and tenant_id=public.cx_my_tenant() for update;
  if not found then raise exception 'not_found'; end if;
  if o.driver_id is distinct from auth.uid() then raise exception 'not_yours'; end if;
  if o.status<>'out' or o.fulfillment<>'delivery' then raise exception 'bad_state'; end if;
  if o.payment_method in ('kashier','paymob') and o.payment_status<>'paid' then raise exception 'payment_not_confirmed'; end if;
  tok:=replace(gen_random_uuid()::text,'-','');
  update public.store_orders set delivery_qr_hash=md5(tok),delivery_qr_expires_at=now()+interval '15 minutes',updated_at=now() where id=o.id;
  return jsonb_build_object('qr_token',tok,'expires_at',now()+interval '15 minutes','order_no',o.order_no);
end $$;

create or replace function public.store_confirm_delivery(p_track text,p_customer uuid,p_qr_token text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare o public.store_orders; c public.store_customers; s public.store_payment_settings; fee bigint; sid uuid;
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
  select * into s from public.store_payment_settings where tenant_id=o.tenant_id;
  if o.payment_method in ('kashier','paymob') and coalesce(s.escrow_enabled,false) and coalesce(s.escrow_provider_approved,false) then
    fee:=floor(o.total*coalesce(s.platform_fee_bps,0)::numeric/10000)::bigint;
    insert into public.merchant_settlements(tenant_id,branch_id,store_order_id,provider,provider_payment_ref,currency,gross_amount,platform_fee,net_amount,status,idempotency_key,release_requested_at)
    values(o.tenant_id,o.branch_id,o.id,o.payment_method,coalesce(o.pay_ref,''),'EGP',o.total,fee,o.total-fee,'release_requested','store-delivery:'||o.id::text,now())
    on conflict(store_order_id) do nothing returning id into sid;
    update public.store_orders set settlement_status='release_requested' where id=o.id;
  end if;
  return jsonb_build_object('ok',true,'delivered_at',now(),'settlement_status',case when sid is not null then 'release_requested' else 'not_applicable' end);
end $$;

create or replace function public.store_submit_review(p_track text,p_customer uuid,p_rating integer,p_body text default null) returns jsonb
language plpgsql security definer set search_path=public as $$
declare o public.store_orders; c public.store_customers; rid uuid;
begin
  if p_rating not between 1 and 5 or length(coalesce(p_body,''))>1200 then raise exception 'bad_review'; end if;
  select * into o from public.store_orders where track_token=p_track;
  if not found or o.status<>'delivered' or o.delivery_confirmed_at is null then raise exception 'order_not_delivered'; end if;
  select * into c from public.store_customers where token=p_customer and id=o.customer_id and tenant_id=o.tenant_id;
  if not found then raise exception 'customer_mismatch'; end if;
  insert into public.store_reviews(tenant_id,branch_id,order_id,store_order_id,customer_id,rating,body,status)
  values(o.tenant_id,o.branch_id,null,o.id,o.customer_id,p_rating,nullif(btrim(p_body),''),'pending')
  on conflict(store_order_id) do nothing returning id into rid;
  if rid is null then raise exception 'review_already_exists'; end if;
  return jsonb_build_object('ok',true,'review_id',rid,'status','pending');
end $$;

create or replace function public.store_capture_store_order_event() returns trigger
language plpgsql security definer set search_path=public as $$
declare vhash text:=md5(coalesce(new.customer_id::text,new.track_token));
begin
  if tg_op='INSERT' then
    insert into public.store_events(tenant_id,branch_id,event_type,visitor_hash,session_hash,device_type)
    values(new.tenant_id,new.branch_id,'order_placed',vhash,md5(new.track_token),'unknown') on conflict do nothing;
  elsif tg_op='UPDATE' and new.payment_status='paid' and old.payment_status is distinct from 'paid' then
    insert into public.store_events(tenant_id,branch_id,event_type,visitor_hash,session_hash,device_type)
    values(new.tenant_id,new.branch_id,'purchase',vhash,md5(new.track_token),'unknown') on conflict do nothing;
  end if;
  return new;
end $$;
drop trigger if exists store_orders_store_analytics on public.store_orders;
create trigger store_orders_store_analytics after insert or update of payment_status on public.store_orders
for each row execute function public.store_capture_store_order_event();

create or replace function public.store_pending_reviews() returns jsonb
language plpgsql stable security definer set search_path=public as $$
declare tid uuid:=public.cx_my_tenant(); result jsonb;
begin
  if tid is null or public.cx_my_role() not in ('cfo','branch_manager') then raise exception 'forbidden'; end if;
  select coalesce(jsonb_agg(x order by x->>'created_at' desc),'[]'::jsonb) into result from (
    select jsonb_build_object('id',r.id,'rating',r.rating,'body',r.body,'customer_name',coalesce(sc.name,rc.name),'order_no',coalesce(so.order_no,ro.order_no),'created_at',r.created_at) as x
    from public.store_reviews r
    left join public.rest_orders ro on ro.id=r.order_id
    left join public.store_orders so on so.id=r.store_order_id
    left join public.rest_customers rc on rc.id=r.customer_id and r.order_id is not null
    left join public.store_customers sc on sc.id=r.customer_id and r.store_order_id is not null
    where r.tenant_id=tid and r.status='pending' order by r.created_at desc limit 100
  ) q;
  return result;
end $$;

create or replace function public.store_analytics_summary(p_from timestamptz default now()-interval '30 days',p_to timestamptz default now()) returns jsonb
language plpgsql stable security definer set search_path=public as $$
declare tid uuid:=public.cx_my_tenant(); r jsonb;
begin
  if tid is null or public.cx_my_role() not in ('cfo','branch_manager','cashier') then raise exception 'forbidden'; end if;
  if p_from is null or p_to is null or p_from>=p_to or p_to>now()+interval '1 day' then raise exception 'bad_range'; end if;
  select jsonb_build_object('visits',count(*) filter(where event_type='store_view'),'unique_visitors',count(distinct visitor_hash) filter(where event_type='store_view'),
    'product_views',count(*) filter(where event_type='product_view'),'product_clicks',count(*) filter(where event_type='product_click'),
    'contact_clicks',count(*) filter(where event_type='contact_click'),'add_to_cart',count(*) filter(where event_type='add_to_cart'),
    'checkout_started',count(*) filter(where event_type='checkout_started'),'orders',count(*) filter(where event_type='order_placed'),
    'purchases',count(*) filter(where event_type='purchase'))
  into r from public.store_events where tenant_id=tid and created_at>=p_from and created_at<p_to;
  return coalesce(r,'{}'::jsonb);
end $$;

revoke all on function public.store_customer_auth(uuid,text,text,text),public.store_place_order(uuid,uuid,text,text,text,jsonb,uuid),
 public.store_my_orders(uuid),public.store_track_order(text),public.store_driver_orders(),public.store_assign_driver(uuid,uuid),
 public.store_set_status(uuid,text),public.store_issue_delivery_qr(uuid),public.store_confirm_delivery(text,uuid,text),
 public.store_submit_review(text,uuid,integer,text),public.store_capture_store_order_event(),public.store_pending_reviews() from public;
grant execute on function public.store_customer_auth(uuid,text,text,text),public.store_place_order(uuid,uuid,text,text,text,jsonb,uuid),
 public.store_my_orders(uuid),public.store_track_order(text),public.store_confirm_delivery(text,uuid,text),public.store_submit_review(text,uuid,integer,text) to anon,authenticated;
grant execute on function public.store_driver_orders(),public.store_assign_driver(uuid,uuid),public.store_set_status(uuid,text),public.store_issue_delivery_qr(uuid),public.store_pending_reviews() to authenticated;
