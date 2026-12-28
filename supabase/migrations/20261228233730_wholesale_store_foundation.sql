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

create or replace function public.store_request_wholesale(
  p_tenant_id uuid,
  p_company_name text,
  p_tax_number text default null
) returns jsonb
language plpgsql security definer set search_path=public
as $$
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
end $$;

create or replace function public.store_my_wholesale_status(p_tenant_id uuid)
returns jsonb language sql stable security definer set search_path=public
as $$
  select case when a.id is null then jsonb_build_object('status','not_requested')
    else jsonb_build_object('id',a.id,'status',a.status,'company_name',a.company_name,'created_at',a.created_at,'reviewed_at',a.reviewed_at)
  end
  from (select 1) seed
  left join public.store_wholesale_accounts a
    on a.tenant_id=p_tenant_id and a.auth_user_id=auth.uid()
$$;

create or replace function public.store_manage_wholesale_accounts()
returns jsonb language plpgsql stable security definer set search_path=public
as $$
declare tid uuid:=public.cx_my_tenant();
begin
  if auth.uid() is null or tid is null or public.cx_my_role() not in ('cfo','branch_manager')
     or not public.cx_has_screen('products') then raise exception 'forbidden'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object(
    'id',a.id,'company_name',a.company_name,'tax_number',a.tax_number,'status',a.status,
    'created_at',a.created_at,'reviewed_at',a.reviewed_at
  ) order by case a.status when 'pending' then 0 when 'approved' then 1 else 2 end,a.created_at desc),'[]'::jsonb)
  from public.store_wholesale_accounts a where a.tenant_id=tid);
end $$;

create or replace function public.store_review_wholesale_account(p_account_id uuid,p_status text)
returns jsonb language plpgsql security definer set search_path=public
as $$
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
end $$;

revoke all on function public.store_request_wholesale(uuid,text,text) from public,anon;
revoke all on function public.store_my_wholesale_status(uuid) from public,anon;
revoke all on function public.store_manage_wholesale_accounts() from public,anon;
revoke all on function public.store_review_wholesale_account(uuid,text) from public,anon;
grant execute on function public.store_request_wholesale(uuid,text,text) to authenticated;
grant execute on function public.store_my_wholesale_status(uuid) to authenticated;
grant execute on function public.store_manage_wholesale_accounts() to authenticated;
grant execute on function public.store_review_wholesale_account(uuid,text) to authenticated;

do $migration$
declare def text;
begin
  select pg_get_functiondef('public.store_place_order(uuid,uuid,text,text,text,jsonb,uuid)'::regprocedure) into def;
  if def is null then raise exception 'store_place_order_missing'; end if;
  if position('any_wh boolean;' in def)=0 or position('select * into bs from public.store_branch_settings where tenant_id=p_tenant_id and branch_id=br;' in def)=0 then
    raise exception 'store_place_order_shape_changed'; end if;
  if (length(def)-length(replace(def,'unit_price:=coalesce(bp.price,pr.price);','')))/length('unit_price:=coalesce(bp.price,pr.price);') <> 2 then
    raise exception 'store_place_order_price_expression_changed';
  end if;
  def:=replace(def,'any_wh boolean;','any_wh boolean; v_wholesale boolean:=false; v_wholesale_price bigint; v_wholesale_min integer;');
  def:=replace(def,
    'select * into bs from public.store_branch_settings where tenant_id=p_tenant_id and branch_id=br;',
    'select * into bs from public.store_branch_settings where tenant_id=p_tenant_id and branch_id=br;
  select exists(select 1 from public.store_wholesale_accounts a where a.tenant_id=p_tenant_id and a.auth_user_id=auth.uid() and a.status=''approved'') into v_wholesale;');
  def:=replace(def,'unit_price:=coalesce(bp.price,pr.price);',
    'v_wholesale_price:=coalesce(bp.wholesale_price,pr.wholesale_price);
    v_wholesale_min:=coalesce(bp.wholesale_min_qty,pr.wholesale_min_qty,1);
    unit_price:=case when v_wholesale and coalesce(bs.wholesale_enabled,false) and v_wholesale_price is not null and q>=v_wholesale_min then v_wholesale_price else coalesce(bp.price,pr.price) end;');
  execute def;

  select pg_get_functiondef('public.store_public_branch_catalog(uuid,uuid)'::regprocedure) into def;
  if def is null then raise exception 'store_public_branch_catalog_missing'; end if;
  if position('''available_qty'',greatest(0,coalesce(st.qty,0)-coalesce(rv.qty,0))' in def)=0 then
    raise exception 'store_catalog_shape_changed'; end if;
  def:=replace(def,
    '''available_qty'',greatest(0,coalesce(st.qty,0)-coalesce(rv.qty,0)),',
    '''available_qty'',greatest(0,coalesce(st.qty,0)-coalesce(rv.qty,0)),
    ''wholesale_price'',case when coalesce(bs.wholesale_enabled,false)
      and exists(select 1 from public.store_wholesale_accounts a where a.tenant_id=p_tenant_id and a.auth_user_id=auth.uid() and a.status=''approved'')
      then coalesce(bp.wholesale_price,p.wholesale_price) else null end,
    ''wholesale_min_qty'',coalesce(bp.wholesale_min_qty,p.wholesale_min_qty,1),');
  execute def;
end $migration$;
