-- Auditable history for platform, company and branch subscription pricing changes.
create table if not exists public.branch_pricing_audit(
 id uuid primary key default gen_random_uuid(),
 entity_type text not null check(entity_type in ('platform','tenant','branch')),
 entity_id uuid,
 entity_key text,
 tenant_id uuid references public.tenants(id) on delete set null,
 branch_id uuid references public.branches(id) on delete set null,
 old_value jsonb,
 new_value jsonb,
 changed_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now()
);
create index if not exists branch_pricing_audit_created_idx on public.branch_pricing_audit(created_at desc);
create index if not exists branch_pricing_audit_tenant_idx on public.branch_pricing_audit(tenant_id,created_at desc);
alter table public.branch_pricing_audit enable row level security;
drop policy if exists branch_pricing_audit_super_read on public.branch_pricing_audit;
create policy branch_pricing_audit_super_read on public.branch_pricing_audit
 for select to authenticated using(cx_is_super());
revoke all on public.branch_pricing_audit from public,anon,authenticated;
grant select on public.branch_pricing_audit to authenticated;

create or replace function public.audit_platform_branch_pricing()
returns trigger language plpgsql security definer set search_path=public as $$
declare k text; oldv jsonb; newv jsonb;
begin
 if tg_op='DELETE' then k:=old.key; oldv:=to_jsonb(old.value); newv:=null;
 elsif tg_op='INSERT' then k:=new.key; oldv:=null; newv:=to_jsonb(new.value);
 else k:=new.key; oldv:=to_jsonb(old.value); newv:=to_jsonb(new.value); end if;
 if k not in ('price_per_branch','branch_discount_tiers') then
   if tg_op='DELETE' then return old; else return new; end if;
 end if;
 if tg_op='UPDATE' and old.value is not distinct from new.value then return new; end if;
 insert into public.branch_pricing_audit(entity_type,entity_key,old_value,new_value,changed_by)
 values('platform',k,oldv,newv,auth.uid());
 if tg_op='DELETE' then return old; else return new; end if;
end $$;
drop trigger if exists audit_platform_branch_pricing on public.platform_settings;
create trigger audit_platform_branch_pricing after insert or update or delete on public.platform_settings
 for each row execute function public.audit_platform_branch_pricing();

create or replace function public.audit_tenant_branch_price()
returns trigger language plpgsql security definer set search_path=public as $$
begin
 if old.monthly_fee_override is distinct from new.monthly_fee_override then
  insert into public.branch_pricing_audit(entity_type,entity_id,tenant_id,entity_key,old_value,new_value,changed_by)
  values('tenant',new.id,new.id,'monthly_fee_override',to_jsonb(old.monthly_fee_override),to_jsonb(new.monthly_fee_override),auth.uid());
 end if;
 return new;
end $$;
drop trigger if exists audit_tenant_branch_price on public.tenants;
create trigger audit_tenant_branch_price after update of monthly_fee_override on public.tenants
 for each row execute function public.audit_tenant_branch_price();

create or replace function public.audit_branch_price()
returns trigger language plpgsql security definer set search_path=public as $$
begin
 if old.monthly_fee is distinct from new.monthly_fee then
  insert into public.branch_pricing_audit(entity_type,entity_id,tenant_id,branch_id,entity_key,old_value,new_value,changed_by)
  values('branch',new.id,new.tenant_id,new.id,'monthly_fee',to_jsonb(old.monthly_fee),to_jsonb(new.monthly_fee),auth.uid());
 end if;
 return new;
end $$;
drop trigger if exists audit_branch_price on public.branches;
create trigger audit_branch_price after update of monthly_fee on public.branches
 for each row execute function public.audit_branch_price();
