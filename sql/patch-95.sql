-- patch-95: supplier purchase return headers and line details
create table if not exists public.purchase_returns (
 id uuid primary key default gen_random_uuid(),tenant_id uuid not null references public.tenants(id) on delete cascade,
 purchase_order_id uuid not null references public.purchase_orders(id) on delete restrict,
 supplier_id uuid not null references public.suppliers(id) on delete restrict,
 warehouse_id uuid not null references public.warehouses(id) on delete restrict,
 return_no text not null,request_key uuid,status text not null default 'posted' check(status='posted'),
 total bigint not null check(total>0),note text,created_by uuid references auth.users(id),created_at timestamptz not null default now(),
 unique(tenant_id,return_no)
);
create unique index if not exists purchase_returns_request_key_uidx on public.purchase_returns(tenant_id,request_key) where request_key is not null;
create index if not exists purchase_returns_tenant_created_idx on public.purchase_returns(tenant_id,created_at desc);
create index if not exists purchase_returns_po_idx on public.purchase_returns(tenant_id,purchase_order_id,status);
create table if not exists public.purchase_return_lines (
 id uuid primary key default gen_random_uuid(),tenant_id uuid not null references public.tenants(id) on delete cascade,
 return_id uuid not null references public.purchase_returns(id) on delete cascade,
 purchase_line_id uuid not null references public.purchase_lines(id) on delete restrict,
 product_id uuid not null references public.products(id) on delete restrict,
 qty numeric not null check(qty>0),unit_cost bigint not null check(unit_cost>=0),line_total bigint not null check(line_total>=0),
 unique(return_id,purchase_line_id)
);
create index if not exists purchase_return_lines_purchase_line_idx on public.purchase_return_lines(purchase_line_id);
alter table public.purchase_returns enable row level security;
alter table public.purchase_return_lines enable row level security;
revoke all on public.purchase_returns,public.purchase_return_lines from anon,authenticated;
