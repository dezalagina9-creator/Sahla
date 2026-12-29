-- Restrict project and project-entry reads/writes to branches the signed-in profile can access.
drop policy if exists p_pj on public.projects;
create policy p_pj on public.projects for select to authenticated
using (tenant_id=cx_my_tenant() and cx_has_screen('ct_projects') and cx_can_branch(branch_id));
drop policy if exists projects_insert on public.projects;
create policy projects_insert on public.projects for insert to authenticated
with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager']) and cx_has_screen('ct_projects') and cx_can_branch(branch_id));
drop policy if exists projects_update on public.projects;
create policy projects_update on public.projects for update to authenticated
using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager']) and cx_has_screen('ct_projects') and cx_can_branch(branch_id))
with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager']) and cx_has_screen('ct_projects') and cx_can_branch(branch_id));
drop policy if exists projects_delete on public.projects;
create policy projects_delete on public.projects for delete to authenticated
using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager']) and cx_has_screen('ct_projects') and cx_can_branch(branch_id));

drop policy if exists p_pe on public.project_entries;
create policy p_pe on public.project_entries for select to authenticated
using (tenant_id=cx_my_tenant() and cx_has_screen('ct_projects') and exists(
 select 1 from public.projects p where p.id=project_entries.project_id and p.tenant_id=project_entries.tenant_id and cx_can_branch(p.branch_id)
));
drop policy if exists project_entries_insert on public.project_entries;
create policy project_entries_insert on public.project_entries for insert to authenticated
with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','accountant']) and cx_has_screen('ct_projects') and exists(
 select 1 from public.projects p where p.id=project_entries.project_id and p.tenant_id=project_entries.tenant_id and cx_can_branch(p.branch_id)
));
drop policy if exists project_entries_update on public.project_entries;
create policy project_entries_update on public.project_entries for update to authenticated
using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','accountant']) and cx_has_screen('ct_projects') and exists(
 select 1 from public.projects p where p.id=project_entries.project_id and p.tenant_id=project_entries.tenant_id and cx_can_branch(p.branch_id)
))
with check (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','accountant']) and cx_has_screen('ct_projects') and exists(
 select 1 from public.projects p where p.id=project_entries.project_id and p.tenant_id=project_entries.tenant_id and cx_can_branch(p.branch_id)
));
drop policy if exists project_entries_delete on public.project_entries;
create policy project_entries_delete on public.project_entries for delete to authenticated
using (tenant_id=cx_my_tenant() and cx_my_role()=any(array['cfo','branch_manager','accountant']) and cx_has_screen('ct_projects') and exists(
 select 1 from public.projects p where p.id=project_entries.project_id and p.tenant_id=project_entries.tenant_id and cx_can_branch(p.branch_id)
));
