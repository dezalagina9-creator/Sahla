-- Rate-limit public restaurant PIN authentication and require PIN re-verification for account deletion.
create table if not exists public.rest_customer_auth_limits (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  phone text not null,
  failed_attempts integer not null default 0,
  window_started_at timestamptz not null default now(),
  blocked_until timestamptz,
  updated_at timestamptz not null default now(),
  primary key (tenant_id,phone)
);
alter table public.rest_customer_auth_limits enable row level security;
revoke all on table public.rest_customer_auth_limits from public,anon,authenticated;

create or replace function public.rs_customer_auth(
  p_code text,p_phone text,p_pin text,p_name text default null
)
returns jsonb
language plpgsql
security definer
set search_path to 'public','extensions'
as $function$
declare
  t public.tenants;
  c public.rest_customers;
  lim public.rest_customer_auth_limits;
  ph text:=regexp_replace(coalesce(p_phone,''),'[^0-9+]','','g');
  failures integer;
begin
  select * into t from public.tenants
  where code=lower(p_code) and is_active and business_type='restaurant';
  if not found then raise exception 'no_restaurant'; end if;
  if length(regexp_replace(ph,'[^0-9]','','g'))<8 or length(ph)>16 or p_pin !~ '^[0-9]{4,8}$' then
    raise exception 'bad_input';
  end if;

  insert into public.rest_customer_auth_limits(tenant_id,phone)
  values(t.id,ph) on conflict(tenant_id,phone) do nothing;
  select * into lim from public.rest_customer_auth_limits
  where tenant_id=t.id and phone=ph for update;
  if lim.blocked_until is not null and lim.blocked_until>now() then
    return jsonb_build_object('error','auth_rate_limited');
  end if;

  select * into c from public.rest_customers where tenant_id=t.id and phone=ph;
  if not found then
    insert into public.rest_customers(tenant_id,phone,name,pin_hash)
    values(t.id,ph,nullif(left(trim(p_name),80),''),crypt(p_pin,gen_salt('bf')))
    returning * into c;
  elsif c.pin_hash is null or c.pin_hash<>crypt(p_pin,c.pin_hash) then
    failures:=case when lim.window_started_at<now()-interval '15 minutes' then 1 else lim.failed_attempts+1 end;
    update public.rest_customer_auth_limits
    set failed_attempts=case when failures>=5 then 0 else failures end,
        window_started_at=case when lim.window_started_at<now()-interval '15 minutes' then now() else lim.window_started_at end,
        blocked_until=case when failures>=5 then now()+interval '15 minutes' else null end,
        updated_at=now()
    where tenant_id=t.id and phone=ph;
    return jsonb_build_object('error','wrong_pin');
  end if;

  update public.rest_customer_auth_limits
  set failed_attempts=0,blocked_until=null,window_started_at=now(),updated_at=now()
  where tenant_id=t.id and phone=ph;
  update public.rest_customers
  set token=gen_random_uuid(),name=coalesce(name,nullif(left(trim(p_name),80),''))
  where id=c.id returning * into c;
  return jsonb_build_object('token',c.token,'name',c.name,'phone',c.phone);
end
$function$;

create or replace function public.rs_delete_customer_secure(p_customer uuid,p_pin text)
returns jsonb
language plpgsql
security definer
set search_path to 'public','extensions'
as $function$
declare
  c public.rest_customers;
  lim public.rest_customer_auth_limits;
  failures integer;
begin
  if p_customer is null or p_pin !~ '^[0-9]{4,8}$' then
    return jsonb_build_object('error','bad_input');
  end if;
  select * into c from public.rest_customers where token=p_customer for update;
  if not found then return jsonb_build_object('error','invalid_customer_session'); end if;

  insert into public.rest_customer_auth_limits(tenant_id,phone)
  values(c.tenant_id,c.phone) on conflict(tenant_id,phone) do nothing;
  select * into lim from public.rest_customer_auth_limits
  where tenant_id=c.tenant_id and phone=c.phone for update;
  if lim.blocked_until is not null and lim.blocked_until>now() then
    return jsonb_build_object('error','auth_rate_limited');
  end if;

  if c.pin_hash is null or c.pin_hash<>crypt(p_pin,c.pin_hash) then
    failures:=case when lim.window_started_at<now()-interval '15 minutes' then 1 else lim.failed_attempts+1 end;
    update public.rest_customer_auth_limits
    set failed_attempts=case when failures>=5 then 0 else failures end,
        window_started_at=case when lim.window_started_at<now()-interval '15 minutes' then now() else lim.window_started_at end,
        blocked_until=case when failures>=5 then now()+interval '15 minutes' else null end,
        updated_at=now()
    where tenant_id=c.tenant_id and phone=c.phone;
    return jsonb_build_object('error','wrong_pin');
  end if;

  delete from public.rest_customers where id=c.id and tenant_id=c.tenant_id;
  delete from public.rest_customer_auth_limits where tenant_id=c.tenant_id and phone=c.phone;
  return jsonb_build_object('ok',true);
end
$function$;

revoke all on function public.rs_delete_customer_secure(uuid,text) from public;
grant execute on function public.rs_delete_customer_secure(uuid,text) to anon,authenticated;
