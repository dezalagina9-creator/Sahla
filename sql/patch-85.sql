-- patch-85: prevent direct authenticated invocation of the tenant-unscoped internal finalizer
revoke all on function public.store_finalize_order(uuid) from public,anon,authenticated;
grant execute on function public.store_finalize_order(uuid) to service_role;
