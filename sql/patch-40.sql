-- patch-40: expose posted invoice and inventory state in order tracking and merchant queue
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
      'invoice_no',inv.invoice_no,'invoice_posting_status',o.invoice_posting_status,'inventory_posting_status',o.inventory_posting_status,
      'items',(select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'product_name',i.product_name,'qty',i.qty,'unit_price',i.unit_price,'line_total',i.line_total)),'[]'::jsonb) from public.store_order_items i where i.order_id=o.id)
    ) order by o.created_at desc),'[]'::jsonb)
    from (select * from public.store_orders where tenant_id=tid and created_at>=now()-interval '45 days' order by created_at desc limit 300) o
    left join public.invoices inv on inv.id=o.invoice_id
  );
end $$;

create or replace function public.store_track_order(p_track text) returns jsonb
language sql stable security definer set search_path=public as $$
  select jsonb_build_object('order_no',o.order_no,'status',o.status,'fulfillment',o.fulfillment,'subtotal',o.subtotal,'delivery_fee',o.delivery_fee,'total',o.total,'payment_status',o.payment_status,'payment_method',o.payment_method,'created_at',o.created_at,'delivery_confirmed_at',o.delivery_confirmed_at,'store_name',t.name,'invoice_id',o.invoice_id,'invoice_no',inv.invoice_no,'invoice_posting_status',o.invoice_posting_status,'inventory_posting_status',o.inventory_posting_status,
    'items',coalesce((select jsonb_agg(jsonb_build_object('name',i.product_name,'qty',i.qty,'price',i.unit_price)) from public.store_order_items i where i.order_id=o.id),'[]'::jsonb))
  from public.store_orders o join public.tenants t on t.id=o.tenant_id left join public.invoices inv on inv.id=o.invoice_id where o.track_token=p_track
$$;
revoke all on function public.store_manage_orders(),public.store_track_order(text) from public;
grant execute on function public.store_manage_orders() to authenticated;
grant execute on function public.store_track_order(text) to anon,authenticated;
