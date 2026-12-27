-- patch-35: merchant work queue for general storefront orders
create or replace function public.store_manage_orders() returns jsonb
language plpgsql stable security definer set search_path=public as $$
declare tid uuid:=public.cx_my_tenant();
begin
  if tid is null or public.cx_my_role() not in ('cfo','branch_manager','cashier') then raise exception 'forbidden'; end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
      'id',o.id,'order_no',o.order_no,'status',o.status,'fulfillment',o.fulfillment,'customer_name',o.customer_name,
      'phone',o.phone,'address',o.address,'subtotal',o.subtotal,'delivery_fee',o.delivery_fee,'total',o.total,
      'driver_id',o.driver_id,'payment_status',o.payment_status,'payment_method',o.payment_method,'created_at',o.created_at,
      'items',(select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'product_name',i.product_name,'qty',i.qty,'unit_price',i.unit_price,'line_total',i.line_total)),'[]'::jsonb) from public.store_order_items i where i.order_id=o.id)
    ) order by o.created_at desc),'[]'::jsonb)
    from (select * from public.store_orders where tenant_id=tid and created_at>=now()-interval '45 days' order by created_at desc limit 300) o
  );
end $$;
revoke all on function public.store_manage_orders() from public;
grant execute on function public.store_manage_orders() to authenticated;
