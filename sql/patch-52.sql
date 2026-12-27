-- patch-52: POS sale posting is an authenticated cashier operation, never an anonymous endpoint
revoke execute on function public.cx_post_sale(jsonb) from public, anon;
grant execute on function public.cx_post_sale(jsonb) to authenticated;
