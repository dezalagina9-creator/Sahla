create or replace function public.mtn_list_warehouses()
returns jsonb language plpgsql stable security definer set search_path=public
as $$
declare tid uuid:=public.mtn_guard('maintenance_orders'); r text:=public.cx_my_role();
begin
 return (select coalesce(jsonb_agg(jsonb_build_object('id',w.id,'name',w.name,'kind',w.kind,'branch_id',w.branch_id) order by w.name),'[]'::jsonb) from public.warehouses w where w.tenant_id=tid and w.kind not in ('damaged','transit','returns') and (r='cfo' or public.cx_can_branch(w.branch_id)));
end $$;
create or replace function public.mtn_list_technicians()
returns jsonb language plpgsql stable security definer set search_path=public
as $$
declare tid uuid:=public.mtn_guard('maintenance_orders'); r text:=public.cx_my_role();
begin
 return (select coalesce(jsonb_agg(jsonb_build_object('id',e.id,'name',e.name,'job_title',e.job_title,'branch_id',e.branch_id) order by e.name),'[]'::jsonb) from public.employees e where e.tenant_id=tid and e.is_active and (r='cfo' or public.cx_can_branch(e.branch_id)));
end $$;
revoke all on function public.mtn_list_warehouses() from public,anon;
revoke all on function public.mtn_list_technicians() from public,anon;
grant execute on function public.mtn_list_warehouses() to authenticated;
grant execute on function public.mtn_list_technicians() to authenticated;