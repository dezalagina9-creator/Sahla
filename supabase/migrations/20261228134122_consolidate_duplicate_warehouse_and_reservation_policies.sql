drop policy if exists store_stock_reservations_read on public.store_stock_reservations;

drop policy if exists p_wh_owner on public.warehouses;
drop policy if exists p_wh_w on public.warehouses;

create policy p_wh_write_insert on public.warehouses
  for insert to authenticated
  with check (
    (tenant_id = public.cx_my_tenant() and public.cx_my_role() = 'cfo')
    or public.cx_is_super()
  );

create policy p_wh_write_update on public.warehouses
  for update to authenticated
  using (
    (tenant_id = public.cx_my_tenant() and public.cx_my_role() = 'cfo')
    or public.cx_is_super()
  )
  with check (
    (tenant_id = public.cx_my_tenant() and public.cx_my_role() = 'cfo')
    or public.cx_is_super()
  );

create policy p_wh_write_delete on public.warehouses
  for delete to authenticated
  using (
    (tenant_id = public.cx_my_tenant() and public.cx_my_role() = 'cfo')
    or public.cx_is_super()
  );