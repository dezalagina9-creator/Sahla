-- patch-43: rate-limit customer PIN authentication and rotate bearer tokens
create table if not exists public.store_customer_auth_limits(
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  phone text not null,
  failed_attempts integer not null default 0,
  window_started_at timestamptz not null default now(),
  blocked_until timestamptz,
  updated_at timestamptz not null default now(),
  primary key(tenant_id,phone)
);
alter table public.store_customer_auth_limits enable row level security;
revoke all on public.store_customer_auth_limits from anon,authenticated;
grant all on public.store_customer_auth_limits to service_role;

create or replace function public.store_customer_auth(p_tenant_id uuid,p_phone text,p_pin text,p_name text default null) returns jsonb
language plpgsql security definer set search_path=public,extensions
as $$
declare t public.tenants; c public.store_customers; lim public.store_customer_auth_limits;
  ph text:=regexp_replace(coalesce(p_phone,''),'[^0-9+]','','g'); failures integer;
begin
  select * into t from public.tenants where id=p_tenant_id and is_active and sub_status<>'expired';
  if not found or not exists(select 1 from public.public_profiles where tenant_id=p_tenant_id and listed and show_catalog) then raise exception 'store_unavailable'; end if;
  if length(regexp_replace(ph,'\\D','','g'))<8 or length(ph)>16 or p_pin !~ '^\\d{4,8}$' then raise exception 'bad_input'; end if;
  insert into public.store_customer_auth_limits(tenant_id,phone) values(p_tenant_id,ph) on conflict(tenant_id,phone) do nothing;
  select * into lim from public.store_customer_auth_limits where tenant_id=p_tenant_id and phone=ph for update;
  if lim.blocked_until is not null and lim.blocked_until>now() then raise exception 'auth_rate_limited'; end if;
  select * into c from public.store_customers where tenant_id=p_tenant_id and phone=ph;
  if not found then
    insert into public.store_customers(tenant_id,phone,name,pin_hash) values(p_tenant_id,ph,nullif(left(trim(p_name),80),''),crypt(p_pin,gen_salt('bf'))) returning * into c;
    update public.store_customer_auth_limits set failed_attempts=0,blocked_until=null,window_started_at=now(),updated_at=now() where tenant_id=p_tenant_id and phone=ph;
  elsif c.pin_hash <> crypt(p_pin,c.pin_hash) then
    failures:=case when lim.window_started_at<now()-interval '15 minutes' then 1 else lim.failed_attempts+1 end;
    update public.store_customer_auth_limits set failed_attempts=case when failures>=5 then 0 else failures end,
      window_started_at=case when lim.window_started_at<now()-interval '15 minutes' then now() else lim.window_started_at end,
      blocked_until=case when failures>=5 then now()+interval '15 minutes' else null end,updated_at=now()
      where tenant_id=p_tenant_id and phone=ph;
    raise exception 'wrong_pin';
  else
    update public.store_customer_auth_limits set failed_attempts=0,blocked_until=null,window_started_at=now(),updated_at=now()
      where tenant_id=p_tenant_id and phone=ph;
    update public.store_customers set token=gen_random_uuid(),name=coalesce(name,nullif(left(trim(p_name),80),'')) where id=c.id returning * into c;
  end if;
  return jsonb_build_object('token',c.token,'name',c.name,'phone',c.phone);
end $$;
revoke all on function public.store_customer_auth(uuid,text,text,text) from public;
grant execute on function public.store_customer_auth(uuid,text,text,text) to anon,authenticated;
