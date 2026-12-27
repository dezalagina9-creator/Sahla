-- patch-31: merchant moderation queue for verified store reviews
create or replace function public.store_pending_reviews() returns jsonb
language plpgsql stable security definer set search_path=public as $$
declare tid uuid := public.cx_my_tenant(); result jsonb;
begin
  if tid is null or public.cx_my_role() not in ('cfo','branch_manager') then raise exception 'forbidden'; end if;
  select coalesce(jsonb_agg(x order by x->>'created_at' desc),'[]'::jsonb) into result
  from (
    select jsonb_build_object('id',r.id,'rating',r.rating,'body',r.body,'customer_name',c.name,'order_no',o.order_no,'created_at',r.created_at) as x
    from public.store_reviews r
    join public.rest_orders o on o.id=r.order_id
    join public.rest_customers c on c.id=r.customer_id
    where r.tenant_id=tid and r.status='pending'
    order by r.created_at desc limit 100
  ) q;
  return result;
end $$;
revoke all on function public.store_pending_reviews() from public;
grant execute on function public.store_pending_reviews() to authenticated;
