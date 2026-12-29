alter table public.tenants
  drop constraint if exists tenants_business_type_check;

alter table public.tenants
  add constraint tenants_business_type_check
  check (business_type = any (array[
    'retail','pharmacy','supermarket','restaurant','mall',
    'contracting','other','health','tourism','service','manufacturing'
  ]::text[]));

create or replace function public.nv_set_activities(p_activities text[], p_biz text)
returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  p profiles;
  t tenants;
begin
  select * into p
  from profiles
  where user_id = auth.uid() and is_active and role = 'cfo';

  if not found then raise exception 'forbidden'; end if;

  select * into t from tenants where id = p.tenant_id;
  if coalesce(array_length(t.activities,1),0) > 0 then
    raise exception 'already_set';
  end if;

  if p_biz not in (
    'retail','pharmacy','supermarket','restaurant','mall',
    'contracting','health','tourism','service','other','manufacturing'
  ) then
    raise exception 'bad_biz';
  end if;

  if coalesce(array_length(p_activities,1),0) = 0 then
    raise exception 'no_activity';
  end if;

  update tenants
  set activities = p_activities,
      business_type = p_biz,
      engines = coalesce((
        select array_agg(distinct e)
        from unnest(
          coalesce(engines,'{}') ||
          array_remove(array[
            case when p_biz='restaurant' then 'restaurant' end,
            case when p_biz='contracting' then 'contracting' end,
            case when p_biz='manufacturing' then 'manufacturing' end
          ], null)
        ) e
      ), '{}')
  where id = t.id;
end
$function$;
