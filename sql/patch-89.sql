-- patch-89: include product identifiers in the return-hold stock transfer movements
create or replace function public.store_confirm_return_refund(p_return uuid,p_reference text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare rr public.store_return_requests; o public.store_orders; posted jsonb; new_refunded bigint; it record; hold_wh uuid; dest_wh uuid;
begin
 if auth.uid() is null or public.cx_my_role() not in ('cfo','branch_manager','cashier') then raise exception 'forbidden'; end if;
 if length(coalesce(trim(p_reference),''))<3 or length(p_reference)>160 then raise exception 'refund_reference_required'; end if;
 select * into rr from public.store_return_requests where id=p_return and tenant_id=public.cx_my_tenant() for update;
 if not found then raise exception 'return_not_found'; end if;
 if rr.status='completed' then return jsonb_build_object('ok',true,'duplicate',true,'status','completed'); end if;
 if rr.status<>'approved_pending_refund' or rr.return_invoice_id is null then raise exception 'return_not_ready_for_refund'; end if;
 select * into o from public.store_orders where id=rr.order_id for update;
 if o.branch_id is not null and public.cx_my_role()<>'cfo' and not public.cx_can_branch(o.branch_id) then raise exception 'forbidden_branch'; end if;
 if o.payment_status<>'paid' then raise exception 'original_payment_not_paid'; end if;
 new_refunded:=o.refunded_amount+rr.refund_amount;
 if new_refunded>o.subtotal then raise exception 'refund_exceeds_order_subtotal'; end if;
 for it in select ri.id return_item_id,ri.qty,ri.disposition,oi.product_id from public.store_return_items ri
  join public.store_order_items oi on oi.id=ri.order_item_id where ri.return_id=rr.id
 loop
  select sm.warehouse_id into hold_wh from public.stock_movements sm
   where sm.tenant_id=o.tenant_id and sm.ref_id=it.return_item_id and sm.reason='store_return_pending'
    and sm.kind='return' and sm.product_id=it.product_id order by sm.created_at limit 1;
  if hold_wh is null then raise exception 'return_hold_stock_missing'; end if;
  if it.disposition='damaged' then
   select id into dest_wh from public.warehouses where tenant_id=o.tenant_id and kind='damaged'
    and (branch_id=o.branch_id or branch_id is null) order by (branch_id=o.branch_id) desc limit 1;
   if dest_wh is null then raise exception 'damaged_warehouse_missing'; end if;
  else
   select sm.warehouse_id into dest_wh from public.stock_movements sm
    where sm.tenant_id=o.tenant_id and sm.ref_id=o.id and sm.product_id=it.product_id and sm.kind='sale' and sm.qty<0
    order by sm.created_at limit 1;
   if dest_wh is null then raise exception 'original_stock_movement_missing'; end if;
  end if;
  perform pg_advisory_xact_lock(hashtext(hold_wh::text||':'||it.product_id::text));
  perform pg_advisory_xact_lock(hashtext(dest_wh::text||':'||it.product_id::text));
  insert into public.stock_movements(tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by)
   values(o.tenant_id,hold_wh,it.product_id,-it.qty,'adjust','store_return_release',rr.id,auth.uid());
  insert into public.stock_movements(tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by)
   values(o.tenant_id,dest_wh,it.product_id,it.qty,'return',
    case when it.disposition='damaged' then 'store_return_damaged' else 'store_return' end,rr.id,auth.uid());
 end loop;
 posted:=public.finance_post_invoice_internal(rr.return_invoice_id);
 update public.store_return_requests set status='completed',refund_reference=trim(p_reference),updated_at=now() where id=rr.id;
 update public.store_orders set refunded_amount=new_refunded,
  payment_status=case when new_refunded>=subtotal then 'refunded' else payment_status end,updated_at=now() where id=o.id;
 return jsonb_build_object('ok',true,'status','completed','refunded_amount',new_refunded,
  'payment_status',case when new_refunded>=o.subtotal then 'refunded' else 'paid' end,'accounting',posted);
end $$;
revoke all on function public.store_confirm_return_refund(uuid,text) from public;
grant execute on function public.store_confirm_return_refund(uuid,text) to authenticated;
