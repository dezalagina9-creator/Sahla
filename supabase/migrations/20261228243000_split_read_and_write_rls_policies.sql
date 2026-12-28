-- Split broad ALL policies into write-only policies. Existing SELECT policies remain the single source of read access.
drop policy if exists p_w on public.batches;
create policy batches_insert on public.batches for insert to authenticated with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper']));
create policy batches_update on public.batches for update to authenticated using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper'])) with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper']));
create policy batches_delete on public.batches for delete to authenticated using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper']));

drop policy if exists p_branches_w on public.branches;
create policy branches_insert on public.branches for insert to authenticated with check (cx_is_super());
create policy branches_update on public.branches for update to authenticated using (cx_is_super()) with check (cx_is_super());
create policy branches_delete on public.branches for delete to authenticated using (cx_is_super());

drop policy if exists p_w on public.customers;
drop policy if exists p_cust_cashier on public.customers;
create policy customers_insert on public.customers for insert to authenticated with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper','cashier']));
create policy customers_update on public.customers for update to authenticated using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper'])) with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper']));
create policy customers_delete on public.customers for delete to authenticated using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper']));

drop policy if exists p_mc on public.menu_categories;
create policy menu_categories_insert on public.menu_categories for insert to authenticated with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager']));
create policy menu_categories_update on public.menu_categories for update to authenticated using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager'])) with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager']));
create policy menu_categories_delete on public.menu_categories for delete to authenticated using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager']));

drop policy if exists p_mi on public.menu_items;
create policy menu_items_insert on public.menu_items for insert to authenticated with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager']));
create policy menu_items_update on public.menu_items for update to authenticated using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager'])) with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager']));
create policy menu_items_delete on public.menu_items for delete to authenticated using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager']));

drop policy if exists p_w on public.product_barcodes;
create policy product_barcodes_insert on public.product_barcodes for insert to authenticated with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper']));
create policy product_barcodes_update on public.product_barcodes for update to authenticated using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper'])) with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper']));
create policy product_barcodes_delete on public.product_barcodes for delete to authenticated using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper']));

drop policy if exists p_w on public.products;
create policy products_insert on public.products for insert to authenticated with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper']));
create policy products_update on public.products for update to authenticated using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper'])) with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper']));
create policy products_delete on public.products for delete to authenticated using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper']));

drop policy if exists p_prof_w on public.profiles;
create policy profiles_insert on public.profiles for insert to authenticated with check (cx_is_super());
create policy profiles_update on public.profiles for update to authenticated using (cx_is_super()) with check (cx_is_super());
create policy profiles_delete on public.profiles for delete to authenticated using (cx_is_super());

drop policy if exists p_pe_w on public.project_entries;
create policy project_entries_insert on public.project_entries for insert to authenticated with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','accountant']) and cx_has_screen('ct_projects'));
create policy project_entries_update on public.project_entries for update to authenticated using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','accountant']) and cx_has_screen('ct_projects')) with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','accountant']) and cx_has_screen('ct_projects'));
create policy project_entries_delete on public.project_entries for delete to authenticated using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','accountant']) and cx_has_screen('ct_projects'));

drop policy if exists p_pj_w on public.projects;
create policy projects_insert on public.projects for insert to authenticated with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager']) and cx_has_screen('ct_projects'));
create policy projects_update on public.projects for update to authenticated using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager']) and cx_has_screen('ct_projects')) with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager']) and cx_has_screen('ct_projects'));
create policy projects_delete on public.projects for delete to authenticated using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager']) and cx_has_screen('ct_projects'));

drop policy if exists p_w on public.promotions;
create policy promotions_insert on public.promotions for insert to authenticated with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper']));
create policy promotions_update on public.promotions for update to authenticated using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper'])) with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper']));
create policy promotions_delete on public.promotions for delete to authenticated using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper']));

drop policy if exists p_w on public.suppliers;
create policy suppliers_insert on public.suppliers for insert to authenticated with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper']));
create policy suppliers_update on public.suppliers for update to authenticated using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper'])) with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper']));
create policy suppliers_delete on public.suppliers for delete to authenticated using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','storekeeper']));

drop policy if exists p_tenants_w on public.tenants;
create policy tenants_insert on public.tenants for insert to authenticated with check (cx_is_super());
create policy tenants_update on public.tenants for update to authenticated using (cx_is_super()) with check (cx_is_super());
create policy tenants_delete on public.tenants for delete to authenticated using (cx_is_super());
