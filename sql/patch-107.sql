-- patch-107: شركات الشحن وتكلفة كل شركة (يضيفها صاحب النشاط)
create table if not exists shipping_companies (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references tenants(id) on delete cascade,
  name text not null,
  fee integer not null default 0 check (fee >= 0),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
create index if not exists shipping_companies_tenant_idx on shipping_companies(tenant_id);
alter table shipping_companies enable row level security;
drop policy if exists p_shc on shipping_companies; create policy p_shc on shipping_companies for all to authenticated using (tenant_id = cx_my_tenant() and cx_my_role() in ('cfo','branch_manager')) with check (tenant_id = cx_my_tenant() and cx_my_role() in ('cfo','branch_manager'));
drop policy if exists p_shc_r on shipping_companies; create policy p_shc_r on shipping_companies for select to authenticated using (tenant_id = cx_my_tenant());
-- ===== ROLLBACK =====
-- drop table if exists shipping_companies;
