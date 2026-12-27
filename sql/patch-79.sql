-- patch-79: expose return quantities only when original invoice and stock were posted
create or replace function public.store_track_order(p_track text)
returns jsonb language sql stable security definer set search_path=public as $$
 select jsonb_build_object(
  'order_no',o.order_no,'status',o.status,'fulfillment',o.fulfillment,'subtotal',o.subtotal,
  'delivery_fee',o.delivery_fee,'total',o.total,'payment_status',o.payment_status,'payment_method',o.payment_method,
  'created_at',o.created_at,'delivery_confirmed_at',o.delivery_confirmed_at,'store_name',t.name,
  'invoice_id',o.invoice_id,'invoice_no',inv.invoice_no,'invoice_posting_status',o.invoice_posting_status,
  'inventory_posting_status',o.inventory_posting_status,'refunded_amount',o.refunded_amount,
  'items',coalesce((select jsonb_agg(jsonb_build_object(
    'id',i.id,'name',i.product_name,'qty',i.qty,'price',i.unit_price,
    'returnable_qty',case when o.invoice_posting_status='posted' and o.inventory_posting_status='posted'
      then greatest(0,i.qty-coalesce((select sum(ri.qty) from public.store_return_items ri
        join public.store_return_requests rr on rr.id=ri.return_id
        where ri.order_item_id=i.id and rr.status in ('requested','approved_pending_refund','completed')),0))
      else 0 end
   ) order by i.created_at) from public.store_order_items i where i.order_id=o.id),'[]'::jsonb),
  'returns',coalesce((select jsonb_agg(jsonb_build_object('status',rr.status,'reason',rr.reason,
   'refund_amount',rr.refund_amount,'refund_reference',rr.refund_reference,'created_at',rr.created_at,
   'invoice_no',ri.invoice_no) order by rr.created_at desc)
   from public.store_return_requests rr left join public.invoices ri on ri.id=rr.return_invoice_id
   where rr.order_id=o.id),'[]'::jsonb)
 )
 from public.store_orders o join public.tenants t on t.id=o.tenant_id
 left join public.invoices inv on inv.id=o.invoice_id where o.track_token=p_track
$$;
revoke all on function public.store_track_order(text) from public;
grant execute on function public.store_track_order(text) to anon,authenticated;
