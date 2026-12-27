-- patch-98: keep internal purchase posting helper inaccessible to authenticated clients
revoke all on function public.finance_post_purchase_internal(uuid) from public,authenticated;
grant execute on function public.finance_post_purchase_internal(uuid) to service_role;
revoke all on function public.nv_manage_purchase_returns() from public;
revoke all on function public.nv_return_purchase(uuid,jsonb,text,uuid) from public;
revoke all on function public.nv_receive_po(uuid) from public;
grant execute on function public.nv_manage_purchase_returns() to authenticated;
grant execute on function public.nv_return_purchase(uuid,jsonb,text,uuid) to authenticated;
grant execute on function public.nv_receive_po(uuid) to authenticated;
