-- patch-46: enforce tenant and branch RLS through the warehouse stock view
-- The view previously ran as its postgres owner and bypassed source-table RLS.
-- Let authenticated users read only reservations belonging to warehouses they can access.
grant select on public.store_stock_reservations to authenticated;

drop policy if exists store_stock_reservations_read on public.store_stock_reservations;
create policy store_stock_reservations_read
on public.store_stock_reservations
for select
to authenticated
using (
  tenant_id = public.cx_my_tenant()
  and exists (
    select 1
    from public.warehouses w
    where w.id = store_stock_reservations.warehouse_id
      and w.tenant_id = store_stock_reservations.tenant_id
      and (
        (
          public.cx_my_role() <> 'cashier'
          and (w.branch_id is null or public.cx_can_branch(w.branch_id))
        )
        or (
          public.cx_my_role() = 'cashier'
          and public.cx_can_branch(w.branch_id)
        )
      )
  )
);

-- PostgreSQL 15+: evaluate the view using the caller's grants and RLS policies.
alter view public.warehouse_stock set (security_invoker = true);

-- This view is an authenticated inventory screen, not a public catalog endpoint.
revoke all on public.warehouse_stock from anon, authenticated;
grant select on public.warehouse_stock to authenticated;
