-- Per-company base price and configurable, date-bounded branch-count discounts.
-- Branch-specific monthly_fee overrides remain explicit and are not discounted.
alter table public.tenants add column if not exists monthly_fee_override bigint;
do $$
begin
 if not exists(select 1 from pg_constraint where conrelid='public.tenants'::regclass and conname='tenants_monthly_fee_override_nonnegative') then
  alter table public.tenants add constraint tenants_monthly_fee_override_nonnegative
   check(monthly_fee_override is null or monthly_fee_override>=0);
 end if;
end $$;
comment on column public.tenants.monthly_fee_override is
 'Company-level monthly base price per branch in minor currency units; NULL inherits platform price.';

create or replace function public.nv_my_subscription()
returns jsonb language plpgsql stable security definer set search_path=public as $$
declare
 p public.profiles;
 t public.tenants;
 st text;
 dl int;
 pr public.payment_requests;
 base_price bigint;
 tenant_base_price bigint;
 monthly_total bigint;
 override_total bigint;
 active_count integer;
 override_count integer;
 base_slots integer;
 discount_percent numeric:=0;
 tiers jsonb:='[]'::jsonb;
begin
 select * into p from public.profiles where user_id=auth.uid() and is_active;
 if not found then return null; end if;
 if p.tenant_id is null then return jsonb_build_object('state','active'); end if;
 select * into t from public.tenants where id=p.tenant_id;
 st:=case when not t.is_active then 'suspended'
   when cx_tenant_ok(t) then case when t.sub_status='trial' then 'trial' else 'active' end
   else 'expired' end;
 dl:=case when t.sub_status='trial' then ceil(extract(epoch from (t.trial_ends_at-now()))/86400)::int
   when t.subscription_until is not null then ceil(extract(epoch from (t.subscription_until-now()))/86400)::int else null end;
 select * into pr from public.payment_requests where tenant_id=t.id order by created_at desc limit 1;
 base_price:=coalesce((select value::bigint from public.platform_settings where key='price_per_branch'),0);
 tenant_base_price:=coalesce(t.monthly_fee_override,base_price);
 tiers:=coalesce((select value::jsonb from public.platform_settings where key='branch_discount_tiers'),'[]'::jsonb);
 select coalesce(max((tier->>'discount_percent')::numeric),0)
 into discount_percent
 from jsonb_array_elements(tiers) as x(tier)
 where coalesce((tier->>'min_branches')::integer,0)<=greatest(1,coalesce(t.planned_branches,1),(select count(*) from public.branches b where b.tenant_id=t.id and b.is_active))
   and coalesce((tier->>'discount_percent')::numeric,0) between 0 and 90
   and (nullif(tier->>'valid_from','') is null or (tier->>'valid_from')::date<=current_date)
   and (nullif(tier->>'valid_until','') is null or (tier->>'valid_until')::date>=current_date);
 select coalesce(sum(b.monthly_fee) filter(where b.monthly_fee is not null),0),
        count(b.id),count(b.id) filter(where b.monthly_fee is not null)
 into override_total,active_count,override_count
 from public.branches b where b.tenant_id=t.id and b.is_active;
 base_slots:=greatest(0,greatest(coalesce(t.planned_branches,1),active_count)-override_count);
 monthly_total:=override_total+round(tenant_base_price::numeric*base_slots*(100-discount_percent)/100)::bigint;
 return jsonb_build_object(
  'state',st,'days_left',dl,'trial_ends_at',t.trial_ends_at,'subscription_until',t.subscription_until,
  'planned_branches',t.planned_branches,'role',p.role,
  'bank_info',(select value from public.platform_settings where key='bank_info'),
  'price_per_branch',tenant_base_price,'platform_price_per_branch',base_price,
  'company_price_override',t.monthly_fee_override,'branch_discount_percent',discount_percent,
  'active_branches',active_count,'override_branches',override_count,'base_price_slots',base_slots,
  'override_total',override_total,'discounted_base_total',monthly_total-override_total,
  'monthly_total',monthly_total,
  'last_request',case when pr.id is null then null else jsonb_build_object(
    'status',pr.status,'reference',pr.reference,'months',pr.months,'amount',pr.amount,'created_at',pr.created_at) end
 );
end $$;

create or replace function public.nv_request_payment(p_months integer,p_reference text,p_note text default null)
returns void language plpgsql security definer set search_path=public as $$
declare
 p public.profiles;
 t public.tenants;
 base_price bigint;
 tenant_base_price bigint;
 monthly_total bigint;
 override_total bigint;
 active_count integer;
 override_count integer;
 base_slots integer;
 discount_percent numeric:=0;
 tiers jsonb:='[]'::jsonb;
 term_months integer;
begin
 select * into p from public.profiles where user_id=auth.uid() and is_active and role='cfo';
 if not found then raise exception 'forbidden'; end if;
 if coalesce(trim(p_reference),'')='' then raise exception 'reference_required'; end if;
 select * into t from public.tenants where id=p.tenant_id;
 if not found or not t.is_active then raise exception 'tenant_unavailable'; end if;
 base_price:=coalesce((select value::bigint from public.platform_settings where key='price_per_branch'),0);
 tenant_base_price:=coalesce(t.monthly_fee_override,base_price);
 tiers:=coalesce((select value::jsonb from public.platform_settings where key='branch_discount_tiers'),'[]'::jsonb);
 select coalesce(max((tier->>'discount_percent')::numeric),0)
 into discount_percent
 from jsonb_array_elements(tiers) as tier
 where coalesce((tier->>'min_branches')::integer,0)<=greatest(1,coalesce(t.planned_branches,1),(select count(*) from public.branches b where b.tenant_id=t.id and b.is_active))
   and coalesce((tier->>'discount_percent')::numeric,0) between 0 and 90
   and (nullif(tier->>'valid_from','') is null or (tier->>'valid_from')::date<=current_date)
   and (nullif(tier->>'valid_until','') is null or (tier->>'valid_until')::date>=current_date);
 select coalesce(sum(b.monthly_fee) filter(where b.monthly_fee is not null),0),
        count(b.id),count(b.id) filter(where b.monthly_fee is not null)
 into override_total,active_count,override_count
 from public.branches b where b.tenant_id=t.id and b.is_active;
 base_slots:=greatest(0,greatest(coalesce(t.planned_branches,1),active_count)-override_count);
 monthly_total:=override_total+round(tenant_base_price::numeric*base_slots*(100-discount_percent)/100)::bigint;
 term_months:=greatest(1,least(24,p_months));
 insert into public.payment_requests(tenant_id,requested_by,months,amount,reference,note)
 values(t.id,auth.uid(),term_months,monthly_total*term_months,left(p_reference,120),left(p_note,300));
end $$;
