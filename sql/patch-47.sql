-- patch-47: keep internal tenant and stocktake SECURITY DEFINER helpers off the public API
-- These functions are used by authenticated RLS policies and application screens, not anonymous visitors.
revoke execute on function public.cx_can_branch(uuid) from public, anon;
revoke execute on function public.cx_can_report_all() from public, anon;
revoke execute on function public.cx_has_screen(text) from public, anon;
revoke execute on function public.cx_is_super() from public, anon;
revoke execute on function public.cx_my_role() from public, anon;
revoke execute on function public.cx_my_tenant() from public, anon;
revoke execute on function public.cx_next_barcode() from public, anon;
revoke execute on function public.nv_count_add(uuid, uuid, text, numeric) from public, anon;
revoke execute on function public.nv_count_close(uuid, text) from public, anon;
revoke execute on function public.nv_count_open(uuid, boolean) from public, anon;
revoke execute on function public.nv_count_set(uuid, uuid, text, numeric) from public, anon;
revoke execute on function public.nv_link_device(text) from public, anon;

grant execute on function public.cx_can_branch(uuid) to authenticated;
grant execute on function public.cx_can_report_all() to authenticated;
grant execute on function public.cx_has_screen(text) to authenticated;
grant execute on function public.cx_is_super() to authenticated;
grant execute on function public.cx_my_role() to authenticated;
grant execute on function public.cx_my_tenant() to authenticated;
grant execute on function public.cx_next_barcode() to authenticated;
grant execute on function public.nv_count_add(uuid, uuid, text, numeric) to authenticated;
grant execute on function public.nv_count_close(uuid, text) to authenticated;
grant execute on function public.nv_count_open(uuid, boolean) to authenticated;
grant execute on function public.nv_count_set(uuid, uuid, text, numeric) to authenticated;
grant execute on function public.nv_link_device(text) to authenticated;
