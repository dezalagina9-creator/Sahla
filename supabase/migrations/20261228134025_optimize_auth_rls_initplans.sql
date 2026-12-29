alter policy p_audit_w on public.audit_log
  with check (tenant_id = public.cx_my_tenant() and user_id = (select auth.uid()));

alter policy p_dl_del on public.device_links
  using (tenant_id = public.cx_my_tenant() and (user_id = (select auth.uid()) or public.cx_my_role() = 'cfo'));

alter policy p_dl_ins on public.device_links
  with check (tenant_id = public.cx_my_tenant() and user_id = (select auth.uid()));

alter policy p_ii_w on public.invoice_items
  with check (
    tenant_id = public.cx_my_tenant()
    and exists (
      select 1 from public.invoices i
      where i.id = invoice_items.invoice_id
        and i.created_by = (select auth.uid())
    )
  );

alter policy p_inv_r on public.invoices
  using (
    tenant_id = public.cx_my_tenant()
    and public.cx_can_branch(branch_id)
    and (public.cx_my_role() <> 'cashier' or created_by = (select auth.uid()))
  );

alter policy p_inv_w on public.invoices
  with check (
    tenant_id = public.cx_my_tenant()
    and public.cx_can_branch(branch_id)
    and public.cx_my_role() = any (array['cashier','branch_manager'])
    and created_by = (select auth.uid())
  );

alter policy p_pay_w on public.payments
  with check (
    tenant_id = public.cx_my_tenant()
    and exists (
      select 1 from public.invoices i
      where i.id = payments.invoice_id
        and i.created_by = (select auth.uid())
    )
  );

alter policy p_prof on public.profiles
  using (
    user_id = (select auth.uid())
    or public.cx_is_super()
    or (tenant_id = public.cx_my_tenant() and public.cx_my_role() = 'cfo')
  );

alter policy p_shift_r on public.shifts
  using (
    tenant_id = public.cx_my_tenant()
    and public.cx_can_branch(branch_id)
    and (public.cx_my_role() <> 'cashier' or cashier_id = (select auth.uid()))
  );

alter policy p_shift_u on public.shifts
  using (
    tenant_id = public.cx_my_tenant()
    and cashier_id = (select auth.uid())
    and closed_at is null
  )
  with check (
    tenant_id = public.cx_my_tenant()
    and cashier_id = (select auth.uid())
  );

alter policy p_shift_w on public.shifts
  with check (
    tenant_id = public.cx_my_tenant()
    and public.cx_can_branch(branch_id)
    and cashier_id = (select auth.uid())
  );