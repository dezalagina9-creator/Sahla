-- Exclude the NULL-extended row from LEFT JOIN before summing branch prices.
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
  select coalesce(sum(coalesce(b.monthly_fee, base_price)) filter (where b.id is not null), 0)
    + base_price * greatest(0, t.planned_branches - count(b.id))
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

  select coalesce(sum(coalesce(b.monthly_fee, base_price)) filter (where b.id is not null), 0)
    + base_price * greatest(0, t.planned_branches - count(b.id))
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
