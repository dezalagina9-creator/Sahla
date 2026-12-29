
-- Wholesale customer accounts and per-branch wholesale pricing.
alter table public.products
  add column if not exists wholesale_price bigint,
  add column if not exists wholesale_min_qty integer not null default 1;
alter table public.store_branch_products
  add column if not exists wholesale_price bigint,
  add column if not exists wholesale_min_qty integer;
alter table public.store_branch_settings
  add column if not exists wholesale_enabled boolean not null default false;

do $$
begin
  if not exists (select 1 from pg_constraint where conname='products_wholesale_price_nonnegative') then
    alter table public.products add constraint products_wholesale_price_nonnegative check (wholesale_price is null or wholesale_price >= 0);
  end if;
  if not exists (select 1 from pg_constraint where conname='products_wholesale_min_qty_positive') then
    alter table public.products add constraint products_wholesale_min_qty_positive check (wholesale_min_qty > 0);
  end if;
  if not exists (select 1 from pg_constraint where conname='store_branch_products_wholesale_price_nonnegative') then
    alter table public.store_branch_products add constraint store_branch_products_wholesale_price_nonnegative check (wholesale_price is null or wholesale_price >= 0);
  end if;
  if not exists (select 1 from pg_constraint where conname='store_branch_products_wholesale_min_qty_positive') then
    alter table public.store_branch_products add constraint store_branch_products_wholesale_min_qty_positive check (wholesale_min_qty is null or wholesale_min_qty > 0);
  end if;
end $$;

create table if not exists public.store_wholesale_accounts (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  auth_user_id uuid not null references auth.users(id) on delete cascade,
  company_name text not null,
  tax_number text,
  status text not null default 'pending' check (status in ('pending','approved','rejected','suspended')),
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, auth_user_id),
  check (length(trim(company_name)) between 2 and 160),
  check (tax_number is null or length(trim(tax_number)) <= 60)
);
create index if not exists store_wholesale_accounts_tenant_status_idx
  on public.store_wholesale_accounts(tenant_id,status,created_at desc);
alter table public.store_wholesale_accounts enable row level security;
revoke all on public.store_wholesale_accounts from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.store_manage_wholesale_accounts()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare tid uuid:=public.cx_my_tenant();
begin
  if auth.uid() is null or tid is null or public.cx_my_role() not in ('cfo','branch_manager')
     or not public.cx_has_screen('products') then raise exception 'forbidden'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object(
    'id',a.id,'company_name',a.company_name,'tax_number',a.tax_number,'status',a.status,
    'created_at',a.created_at,'reviewed_at',a.reviewed_at
  ) order by case a.status when 'pending' then 0 when 'approved' then 1 else 2 end,a.created_at desc),'[]'::jsonb)
  from public.store_wholesale_accounts a where a.tenant_id=tid);
end $function$


CREATE OR REPLACE FUNCTION public.store_my_wholesale_status(p_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select case when a.id is null then jsonb_build_object('status','not_requested')
    else jsonb_build_object('id',a.id,'status',a.status,'company_name',a.company_name,'created_at',a.created_at,'reviewed_at',a.reviewed_at)
  end
  from (select 1) seed
  left join public.store_wholesale_accounts a
    on a.tenant_id=p_tenant_id and a.auth_user_id=auth.uid()
$function$


CREATE OR REPLACE FUNCTION public.store_place_order(p_tenant_id uuid, p_customer uuid, p_fulfillment text, p_address text, p_notes text, p_items jsonb, p_branch_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.tenants; pp public.public_profiles; c public.store_customers; br uuid;
  bs public.store_branch_settings; n integer; sub bigint:=0; fee bigint:=0; o public.store_orders;
  it jsonb; pr public.products; bp public.store_branch_products; q integer; total bigint; tax bigint;
  item record; wh record; available numeric; remaining numeric; take_qty numeric; unit_price bigint;
  delivery_ok boolean; pickup_ok boolean; min_order bigint; any_wh boolean; v_wholesale boolean:=false; v_wholesale_price bigint; v_wholesale_min integer;
begin
  select * into t from public.tenants where id=p_tenant_id and is_active and sub_status<>'expired';
  if not found then raise exception 'store_unavailable'; end if;
  select * into pp from public.public_profiles where tenant_id=p_tenant_id and listed and show_catalog;
  if not found then raise exception 'catalog_unavailable'; end if;
  if p_fulfillment not in ('delivery','pickup') then raise exception 'bad_fulfillment'; end if;
  if p_branch_id is null then raise exception 'branch_required'; end if;
  select b.id into br from public.branches b
    left join public.store_branch_settings s on s.tenant_id=b.tenant_id and s.branch_id=b.id
    where b.id=p_branch_id and b.tenant_id=p_tenant_id and b.is_active and coalesce(s.is_store_enabled,true);
  if br is null then raise exception 'bad_branch'; end if;
  select * into bs from public.store_branch_settings where tenant_id=p_tenant_id and branch_id=br;
  select exists(select 1 from public.store_wholesale_accounts a where a.tenant_id=p_tenant_id and a.auth_user_id=auth.uid() and a.status='approved') into v_wholesale;
  delivery_ok:=coalesce(bs.delivery_enabled,pp.delivers);
  pickup_ok:=coalesce(bs.pickup_enabled,true);
  fee:=case when p_fulfillment='delivery' then coalesce(bs.delivery_fee,(t.settings->>'store_delivery_fee')::bigint,0) else 0 end;
  min_order:=coalesce(bs.minimum_order,0);
  if p_fulfillment='delivery' and (not delivery_ok or length(coalesce(trim(p_address),''))<6) then raise exception 'delivery_unavailable'; end if;
  if p_fulfillment='pickup' and not pickup_ok then raise exception 'pickup_unavailable'; end if;
  select * into c from public.store_customers where token=p_customer and tenant_id=p_tenant_id;
  if not found then raise exception 'customer_required'; end if;
  if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 or jsonb_array_length(p_items)>60 then raise exception 'bad_items'; end if;
  if not exists(select 1 from public.warehouses where tenant_id=p_tenant_id and branch_id=br and kind='branch') then raise exception 'no_branch_warehouse'; end if;
  for it in select value from jsonb_array_elements(p_items) loop
    q:=least(99,greatest(1,coalesce((it->>'qty')::integer,1)));
    select * into pr from public.products where id=(it->>'id')::uuid and tenant_id=p_tenant_id and is_active and is_public;
    if not found then raise exception 'product_unavailable'; end if;
    select * into bp from public.store_branch_products where tenant_id=p_tenant_id and branch_id=br and product_id=pr.id;
    if found and not bp.is_available then raise exception 'product_unavailable'; end if;
    v_wholesale_price:=coalesce(bp.wholesale_price,pr.wholesale_price);
    v_wholesale_min:=coalesce(bp.wholesale_min_qty,pr.wholesale_min_qty,1);
    unit_price:=case when v_wholesale and coalesce(bs.wholesale_enabled,false) and v_wholesale_price is not null and q>=v_wholesale_min then v_wholesale_price else coalesce(bp.price,pr.price) end;
    sub:=sub+(unit_price::bigint*q);
  end loop;
  if sub<min_order then raise exception 'minimum_order_not_met'; end if;
  insert into public.tenant_counters(tenant_id,name,value) values(p_tenant_id,'store_order',1)
    on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into n;
  total:=sub+fee;
  insert into public.store_orders(tenant_id,branch_id,order_no,customer_id,customer_name,phone,fulfillment,address,notes,subtotal,delivery_fee,total,payment_method)
  values(p_tenant_id,br,n,c.id,coalesce(c.name,'عميل'),c.phone,p_fulfillment,left(nullif(trim(p_address),''),400),left(nullif(trim(p_notes),''),500),sub,fee,total,'cod')
  returning * into o;
  for it in select value from jsonb_array_elements(p_items) loop
    q:=least(99,greatest(1,coalesce((it->>'qty')::integer,1)));
    select * into pr from public.products where id=(it->>'id')::uuid and tenant_id=p_tenant_id and is_active and is_public;
    select * into bp from public.store_branch_products where tenant_id=p_tenant_id and branch_id=br and product_id=pr.id;
    v_wholesale_price:=coalesce(bp.wholesale_price,pr.wholesale_price);
    v_wholesale_min:=coalesce(bp.wholesale_min_qty,pr.wholesale_min_qty,1);
    unit_price:=case when v_wholesale and coalesce(bs.wholesale_enabled,false) and v_wholesale_price is not null and q>=v_wholesale_min then v_wholesale_price else coalesce(bp.price,pr.price) end;
    tax:=unit_price::bigint*q-round((unit_price::numeric*q)/(1+pr.tax_rate/100));
    insert into public.store_order_items(order_id,tenant_id,product_id,product_name,qty,unit_price,line_total,tax,cost)
    values(o.id,p_tenant_id,pr.id,pr.name,q,unit_price,q*unit_price,tax,pr.cost);
  end loop;
  for item in select product_id,sum(qty) qty from public.store_order_items where order_id=o.id group by product_id order by product_id loop
    perform pg_advisory_xact_lock(hashtext(br::text||':'||item.product_id::text));
    remaining:=item.qty;
    for wh in select id from public.warehouses where tenant_id=p_tenant_id and branch_id=br and kind='branch' order by id loop
      select coalesce(sum(sm.qty),0) into available from public.stock_movements sm
        where sm.tenant_id=p_tenant_id and sm.warehouse_id=wh.id and sm.product_id=item.product_id;
      available:=available-coalesce((select sum(r.qty) from public.store_stock_reservations r
        where r.tenant_id=p_tenant_id and r.warehouse_id=wh.id and r.product_id=item.product_id and r.status='reserved'),0);
      take_qty:=least(greatest(available,0),remaining);
      if take_qty>0 then
        insert into public.store_stock_reservations(tenant_id,order_id,warehouse_id,product_id,qty)
        values(p_tenant_id,o.id,wh.id,item.product_id,take_qty);
        remaining:=remaining-take_qty;
      end if;
      exit when remaining<=0;
    end loop;
    if remaining>0 then raise exception 'insufficient_stock'; end if;
  end loop;
  return jsonb_build_object('id',o.id,'track',o.track_token,'order_no',o.order_no,'total',o.total,'branch_id',br);
end $function$


CREATE OR REPLACE FUNCTION public.store_public_branch_catalog(p_tenant_id uuid, p_branch_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',p.id,'name',p.name,'price',coalesce(bp.price,p.price),
    'category',p.category,'unit',p.unit,'image_url',p.image_url,
    'available_qty',greatest(0,coalesce(st.qty,0)-coalesce(rv.qty,0)),
    'wholesale_price',case when coalesce(bs.wholesale_enabled,false)
      and exists(select 1 from public.store_wholesale_accounts a where a.tenant_id=p_tenant_id and a.auth_user_id=auth.uid() and a.status='approved')
      then coalesce(bp.wholesale_price,p.wholesale_price) else null end,
    'wholesale_min_qty',coalesce(bp.wholesale_min_qty,p.wholesale_min_qty,1),
    'is_available',coalesce(bp.is_available,true) and greatest(0,coalesce(st.qty,0)-coalesce(rv.qty,0))>0
  ) order by coalesce(bp.display_order,0),p.category nulls last,p.name),'[]'::jsonb)
  from public.products p
  join public.branches b on b.id=p_branch_id and b.tenant_id=p_tenant_id and b.is_active
  join public.tenants t on t.id=p_tenant_id and t.is_active and t.sub_status<>'expired'
  join public.public_profiles pp on pp.tenant_id=p_tenant_id and pp.listed and pp.show_catalog
  left join public.store_branch_settings bs on bs.tenant_id=p_tenant_id and bs.branch_id=p_branch_id
  left join public.store_branch_products bp on bp.tenant_id=p.tenant_id and bp.branch_id=p_branch_id and bp.product_id=p.id
  left join lateral (
    select sum(sm.qty) qty from public.stock_movements sm
    join public.warehouses w on w.id=sm.warehouse_id
    where sm.tenant_id=p_tenant_id and sm.product_id=p.id and w.branch_id=p_branch_id and w.kind='branch'
  ) st on true
  left join lateral (
    select sum(r.qty) qty from public.store_stock_reservations r
    join public.warehouses w on w.id=r.warehouse_id
    where r.tenant_id=p_tenant_id and r.product_id=p.id and r.status='reserved'
      and w.branch_id=p_branch_id and w.kind='branch'
  ) rv on true
  where p.tenant_id=p_tenant_id and p.is_active and p.is_public
    and coalesce(bs.is_store_enabled,true) and coalesce(bp.is_available,true)
$function$


CREATE OR REPLACE FUNCTION public.store_request_wholesale(p_tenant_id uuid, p_company_name text, p_tax_number text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_provider text := coalesce(auth.jwt()->'app_metadata'->>'provider','');
        v_confirmed boolean := false;
        v_row public.store_wholesale_accounts;
begin
  if auth.uid() is null then raise exception 'customer_login_required'; end if;
  if v_provider not in ('google','apple','email') then raise exception 'customer_login_required'; end if;
  if v_provider='email' then
    select exists(select 1 from auth.users u where u.id=auth.uid() and u.email_confirmed_at is not null) into v_confirmed;
    if not v_confirmed then raise exception 'email_not_verified'; end if;
  end if;
  if length(trim(coalesce(p_company_name,''))) not between 2 and 160 then raise exception 'company_name_required'; end if;
  if p_tax_number is not null and length(trim(p_tax_number))>60 then raise exception 'tax_number_too_long'; end if;
  if not exists(select 1 from public.tenants t where t.id=p_tenant_id and t.is_active and t.sub_status<>'expired') then raise exception 'store_unavailable'; end if;
  insert into public.store_wholesale_accounts(tenant_id,auth_user_id,company_name,tax_number)
  values(p_tenant_id,auth.uid(),trim(p_company_name),nullif(trim(coalesce(p_tax_number,'')),''))
  on conflict(tenant_id,auth_user_id) do update
    set company_name=excluded.company_name,
        tax_number=excluded.tax_number,
        status=case when store_wholesale_accounts.status='rejected' then 'pending' else store_wholesale_accounts.status end,
        updated_at=now()
  returning * into v_row;
  return jsonb_build_object('id',v_row.id,'status',v_row.status,'company_name',v_row.company_name,'created_at',v_row.created_at);
end $function$


CREATE OR REPLACE FUNCTION public.store_review_wholesale_account(p_account_id uuid, p_status text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare tid uuid:=public.cx_my_tenant(); v_row public.store_wholesale_accounts;
begin
  if auth.uid() is null or tid is null or public.cx_my_role() not in ('cfo','branch_manager')
     or not public.cx_has_screen('products') then raise exception 'forbidden'; end if;
  if p_status not in ('approved','rejected','suspended') then raise exception 'bad_status'; end if;
  update public.store_wholesale_accounts
    set status=p_status,reviewed_by=auth.uid(),reviewed_at=now(),updated_at=now()
    where id=p_account_id and tenant_id=tid
    returning * into v_row;
  if not found then raise exception 'wholesale_account_not_found'; end if;
  return jsonb_build_object('id',v_row.id,'status',v_row.status);
end $function$



revoke all on function public.store_request_wholesale(uuid,text,text) from public,anon;
revoke all on function public.store_my_wholesale_status(uuid) from public,anon;
revoke all on function public.store_manage_wholesale_accounts() from public,anon;
revoke all on function public.store_review_wholesale_account(uuid,text) from public,anon;
grant execute on function public.store_request_wholesale(uuid,text,text) to authenticated;
grant execute on function public.store_my_wholesale_status(uuid) to authenticated;
grant execute on function public.store_manage_wholesale_accounts() to authenticated;
grant execute on function public.store_review_wholesale_account(uuid,text) to authenticated;
