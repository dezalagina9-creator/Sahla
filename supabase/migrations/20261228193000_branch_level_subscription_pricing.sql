-- Branch-level subscription pricing and support for up to 100 branches per tenant.
-- NULL monthly_fee inherits the platform-wide price_per_branch (stored in minor currency units).

alter table public.branches
  add column if not exists monthly_fee bigint;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.branches'::regclass
      and conname = 'branches_monthly_fee_nonnegative'
  ) then
    alter table public.branches
      add constraint branches_monthly_fee_nonnegative
      check (monthly_fee is null or monthly_fee >= 0);
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.tenants'::regclass
      and conname = 'tenants_planned_branches_range'
  ) then
    alter table public.tenants
      add constraint tenants_planned_branches_range
      check (planned_branches between 1 and 100);
  end if;
end $$;

comment on column public.branches.monthly_fee is
  'Monthly subscription fee for this branch in minor currency units; NULL inherits platform_settings.price_per_branch.';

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
  if em !~ '^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$' then raise exception 'bad_email'; end if;
  if v_code !~ '^[a-z0-9-]{2,20}$' then raise exception 'bad_code'; end if;
  if exists (select 1 from tenants where tenants.code = v_code) then raise exception 'code_taken'; end if;
  if p_branches is null or p_branches < 1 or p_branches > 100 then raise exception 'bad_branches'; end if;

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

create or replace function public.nv_my_subscription()
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public'
as $function$
declare
  p profiles;
  t tenants;
  st text;
  dl int;
  pr payment_requests;
  base_price bigint;
  monthly_total bigint;
begin
  select * into p
  from profiles
  where user_id = auth.uid() and is_active;

  if not found then return null; end if;
  if p.tenant_id is null then return jsonb_build_object('state', 'active'); end if;

  select * into t from tenants where id = p.tenant_id;
  st := case
    when not t.is_active then 'suspended'
    when cx_tenant_ok(t) then case when t.sub_status = 'trial' then 'trial' else 'active' end
    else 'expired'
  end;
  dl := case
    when t.sub_status = 'trial' then ceil(extract(epoch from (t.trial_ends_at - now())) / 86400)::int
    when t.subscription_until is not null then ceil(extract(epoch from (t.subscription_until - now())) / 86400)::int
    else null
  end;

  select * into pr
  from payment_requests
  where tenant_id = t.id
  order by created_at desc
  limit 1;

  base_price := coalesce((select value::bigint from platform_settings where key = 'price_per_branch'), 0);
  select coalesce(
    sum(coalesce(b.monthly_fee, base_price)),
    base_price * greatest(1, t.planned_branches)
  )
  into monthly_total
  from branches b
  where b.tenant_id = t.id and b.is_active;

  return jsonb_build_object(
    'state', st,
    'days_left', dl,
    'trial_ends_at', t.trial_ends_at,
    'subscription_until', t.subscription_until,
    'planned_branches', t.planned_branches,
    'role', p.role,
    'bank_info', (select value from platform_settings where key = 'bank_info'),
    'price_per_branch', base_price,
    'monthly_total', monthly_total,
    'last_request', case
      when pr.id is null then null
      else jsonb_build_object(
        'status', pr.status,
        'reference', pr.reference,
        'months', pr.months,
        'amount', pr.amount,
        'created_at', pr.created_at
      )
    end
  );
end
$function$;

create or replace function public.nv_request_payment(
  p_months integer,
  p_reference text,
  p_note text default null
)
returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  p profiles;
  t tenants;
  base_price bigint;
  monthly_total bigint;
  term_months integer;
begin
  select * into p
  from profiles
  where user_id = auth.uid() and is_active and role = 'cfo';

  if not found then raise exception 'forbidden'; end if;
  if coalesce(trim(p_reference),'') = '' then raise exception 'reference_required'; end if;

  select * into t from tenants where id = p.tenant_id;
  base_price := coalesce((select value::bigint from platform_settings where key = 'price_per_branch'), 0);

  select coalesce(
    sum(coalesce(b.monthly_fee, base_price)),
    base_price * greatest(1, t.planned_branches)
  )
  into monthly_total
  from branches b
  where b.tenant_id = t.id and b.is_active;

  term_months := greatest(1, least(24, p_months));

  insert into payment_requests (
    tenant_id, requested_by, months, amount, reference, note
  )
  values (
    t.id,
    auth.uid(),
    term_months,
    monthly_total * term_months,
    left(p_reference, 120),
    left(p_note, 300)
  );
end
$function$;
