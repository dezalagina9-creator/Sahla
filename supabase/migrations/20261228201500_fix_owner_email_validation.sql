create or replace function public.nv_admin_add_owner(
  p_email text,
  p_name text,
  p_code text,
  p_branches integer,
  p_status text,
  p_engines text[] default '{}'::text[]
)
returns uuid
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  t tenants;
  i int;
  b uuid;
  v_code text := lower(trim(p_code));
  em text := lower(trim(p_email));
begin
  if not cx_is_super() then raise exception 'forbidden'; end if;
  if em !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$' then
    raise exception 'bad_email';
  end if;
  if v_code !~ '^[a-z0-9-]{2,20}$' then raise exception 'bad_code'; end if;
  if exists (select 1 from tenants where tenants.code = v_code) then
    raise exception 'code_taken';
  end if;
  if p_branches is null or p_branches < 1 or p_branches > 100 then
    raise exception 'bad_branches';
  end if;

  insert into tenants (
    name, code, business_type, has_branches, activities, planned_branches,
    sub_status, trial_ends_at, owner_email, engines
  )
  values (
    left(trim(p_name),80), v_code, 'retail', p_branches > 1, '{}', p_branches,
    case when p_status='trial' then 'trial' else 'active' end,
    case when p_status='trial' then now() + interval '15 days' end,
    em, coalesce(p_engines,'{}')
  )
  returning * into t;

  for i in 1..p_branches loop
    insert into branches (tenant_id, name)
    values (t.id, case when p_branches = 1 then 'الفرع' else 'فرع ' || i end)
    returning id into b;

    insert into warehouses (tenant_id, branch_id, name, kind)
    values
      (t.id, b, 'مخزن فرع ' || i, 'branch'),
      (t.id, b, 'هالك فرع ' || i, 'damaged');
  end loop;

  insert into invites (email, tenant_id, role, full_name, created_by)
  values (em, t.id, 'cfo', null, auth.uid())
  on conflict (email) do update
    set tenant_id = excluded.tenant_id, role = 'cfo', claimed_at = null;

  return t.id;
end
$function$;
