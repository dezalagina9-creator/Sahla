create table if not exists public.store_branch_transfer_accounts(
 id uuid primary key default gen_random_uuid(),
 tenant_id uuid not null references public.tenants(id) on delete cascade,
 branch_id uuid not null references public.branches(id) on delete cascade,
 instapay_address text,
 mobile_wallet_number text,
 bank_name text,
 bank_account_name text,
 bank_account_number text,
 is_enabled boolean not null default false,
 updated_at timestamptz not null default now(),
 unique(tenant_id,branch_id)
);
create index if not exists store_branch_transfer_accounts_branch_idx on public.store_branch_transfer_accounts(tenant_id,branch_id);
alter table public.store_branch_transfer_accounts enable row level security;
create policy store_branch_transfer_accounts_manage on public.store_branch_transfer_accounts for all to authenticated
using(tenant_id=cx_my_tenant() and (cx_my_role()='cfo' or cx_is_super() or (cx_can_branch(branch_id) and cx_has_screen('pay_settings'))))
with check(tenant_id=cx_my_tenant() and (cx_my_role()='cfo' or cx_is_super() or (cx_can_branch(branch_id) and cx_has_screen('pay_settings'))));
revoke all on public.store_branch_transfer_accounts from anon,authenticated;
grant select,insert,update,delete on public.store_branch_transfer_accounts to authenticated;

drop trigger if exists sahla_validate_branch_record on public.store_branch_transfer_accounts;
create trigger sahla_validate_branch_record before insert or update of tenant_id,branch_id on public.store_branch_transfer_accounts
for each row execute function public.sahla_validate_branch_record();

create or replace function public.get_store_branch_transfer_account(p_tenant_id uuid,p_branch_id uuid)
returns jsonb language sql stable security definer set search_path=public as $$
 select coalesce(
  (
   select jsonb_build_object(
    'branch_id',a.branch_id,'is_enabled',a.is_enabled,
    'instapay_address',a.instapay_address,
    'mobile_wallet_number',a.mobile_wallet_number,
    'bank_name',a.bank_name,
    'bank_account_name',a.bank_account_name,
    'bank_account_number',a.bank_account_number
   )
   from public.store_branch_transfer_accounts a
   join public.branches b on b.id=a.branch_id and b.tenant_id=a.tenant_id and b.is_active
   join public.public_profiles p on p.tenant_id=a.tenant_id and p.listed and p.show_catalog
   join public.tenants t on t.id=a.tenant_id and t.is_active and t.sub_status<>'expired'
   where a.tenant_id=p_tenant_id and a.branch_id=p_branch_id and a.is_enabled
  ),
  (
   select jsonb_build_object(
    'branch_id',p_branch_id,'is_enabled',true,
    'instapay_address',s.instapay_address,
    'mobile_wallet_number',s.mobile_wallet_number,
    'bank_name',null,'bank_account_name',null,'bank_account_number',null
   )
   from public.store_payment_settings s
   join public.branches b on b.id=p_branch_id and b.tenant_id=p_tenant_id and b.is_active
   join public.public_profiles p on p.tenant_id=p_tenant_id and p.listed and p.show_catalog
   join public.tenants t on t.id=p_tenant_id and t.is_active and t.sub_status<>'expired'
   where s.tenant_id=p_tenant_id and s.is_prepaid_enabled and not s.escrow_enabled
     and s.active_gateway='manual_transfer'
     and (select count(*) from public.branches x where x.tenant_id=p_tenant_id and x.is_active)=1
     and not exists(select 1 from public.store_branch_transfer_accounts a where a.tenant_id=p_tenant_id and a.branch_id=p_branch_id)
  ),
  jsonb_build_object('branch_id',p_branch_id,'is_enabled',false)
 )
$$;
revoke all on function public.get_store_branch_transfer_account(uuid,uuid) from public;
grant execute on function public.get_store_branch_transfer_account(uuid,uuid) to anon,authenticated;
