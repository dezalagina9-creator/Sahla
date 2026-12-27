-- patch-91: pin each approved return line to its destination warehouse before any refund is issued
alter table public.store_return_items add column if not exists destination_warehouse_id uuid references public.warehouses(id) on delete restrict;

create or replace function public.store_review_return(
 p_return uuid,p_decision text,p_note text default null,p_damaged_items uuid[] default '{}'::uuid[]
) returns jsonb language plpgsql security definer set search_path=public as $$
declare rr public.store_return_requests; o public.store_orders; it record; wh uuid; dest_wh uuid; seq bigint; inv uuid;
 gross bigint:=0; tax_total bigint:=0; cost_value bigint:=0; prev_qty bigint; prev_tax bigint; tax_part bigint; posted jsonb;
begin
 if auth.uid() is null or public.cx_my_role() not in ('cfo','branch_manager','cashier') then raise exception 'forbidden'; end if;
 if p_decision not in ('approve','reject') then raise exception 'bad_decision'; end if;
 select * into rr from public.store_return_requests where id=p_return and tenant_id=public.cx_my_tenant() for update;
 if not found then raise exception 'return_not_found'; end if;
 select * into o from public.store_orders where id=rr.order_id for update;
 if o.branch_id is not null and public.cx_my_role()<>'cfo' and not public.cx_can_branch(o.branch_id) then raise exception 'forbidden_branch'; end if;
 if rr.status<>'requested' then raise exception 'return_already_processed'; end if;
 if p_decision='reject' then update public.store_return_requests set status='rejected',owner_note=left(nullif(trim(p_note),''),500),processed_at=now(),processed_by=auth.uid(),updated_at=now() where id=rr.id; return jsonb_build_object('ok',true,'status','rejected'); end if;
 if exists(select 1 from public.store_return_requests x where x.order_id=o.id and x.id<>rr.id and x.status='approved_pending_refund') then raise exception 'another_refund_is_pending'; end if;
 if o.status<>'delivered' or o.invoice_id is null or o.invoice_posting_status<>'posted' or o.inventory_posting_status<>'posted' then raise exception 'return_requires_posted_invoice_and_stock'; end if;
 if exists(select 1 from unnest(coalesce(p_damaged_items,'{}'::uuid[])) x(id) where not exists(select 1 from public.store_return_items ri where ri.id=x.id and ri.return_id=rr.id)) then raise exception 'bad_damaged_return_item'; end if;
 if o.payment_status='paid' then
  select id into wh from public.warehouses where tenant_id=o.tenant_id and kind='returns' and (branch_id=o.branch_id or branch_id is null)
   order by (branch_id=o.branch_id) desc limit 1;
  if wh is null then raise exception 'returns_warehouse_missing'; end if;
 end if;
 for it in select ri.id return_item_id,ri.order_item_id,ri.qty,oi.product_id,oi.product_name,oi.unit_price,oi.qty sold_qty,oi.tax,oi.cost
  from public.store_return_items ri join public.store_order_items oi on oi.id=ri.order_item_id where ri.return_id=rr.id order by oi.product_id
 loop
  select coalesce(sum(x.qty),0),coalesce(sum(x.tax_amount),0) into prev_qty,prev_tax from public.store_return_items x
   join public.store_return_requests r2 on r2.id=x.return_id where x.order_item_id=it.order_item_id and r2.status in ('approved_pending_refund','completed');
  if prev_qty+it.qty>=it.sold_qty then tax_part:=it.tax-prev_tax; else tax_part:=floor(it.tax::numeric*it.qty/it.sold_qty)::bigint; end if;
  if tax_part<0 then raise exception 'return_tax_calculation_error'; end if;
  if it.return_item_id=any(coalesce(p_damaged_items,'{}'::uuid[])) then
   select id into dest_wh from public.warehouses where tenant_id=o.tenant_id and kind='damaged' and (branch_id=o.branch_id or branch_id is null) order by (branch_id=o.branch_id) desc limit 1;
   if dest_wh is null then raise exception 'damaged_warehouse_missing'; end if;
   update public.store_return_items set tax_amount=tax_part,cost_amount=0,disposition='damaged',destination_warehouse_id=dest_wh where id=it.return_item_id;
  else
   select sm.warehouse_id into dest_wh from public.stock_movements sm where sm.tenant_id=o.tenant_id and sm.ref_id=o.id and sm.product_id=it.product_id and sm.kind='sale' and sm.qty<0 order by sm.created_at limit 1;
   if dest_wh is null then raise exception 'original_stock_movement_missing'; end if;
   update public.store_return_items set tax_amount=tax_part,cost_amount=coalesce(it.cost,0)*it.qty,disposition='restock',destination_warehouse_id=dest_wh where id=it.return_item_id;
   cost_value:=cost_value+coalesce(it.cost,0)*it.qty;
  end if;
  if o.payment_status='paid' then
   perform pg_advisory_xact_lock(hashtext(wh::text||':'||it.product_id::text));
   insert into public.stock_movements(tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by)
    values(o.tenant_id,wh,it.product_id,it.qty,'return','store_return_pending',it.return_item_id,auth.uid());
  else
   perform pg_advisory_xact_lock(hashtext(dest_wh::text||':'||it.product_id::text));
   insert into public.stock_movements(tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by)
    values(o.tenant_id,dest_wh,it.product_id,it.qty,'return',case when it.return_item_id=any(coalesce(p_damaged_items,'{}'::uuid[])) then 'store_return_damaged' else 'store_return' end,rr.id,auth.uid());
  end if;
  gross:=gross+it.unit_price*it.qty; tax_total:=tax_total+tax_part;
 end loop;
 if gross<=0 or tax_total>gross then raise exception 'bad_return_total'; end if;
 insert into public.tenant_counters(tenant_id,name,value) values(o.tenant_id,'store_return_invoice',1)
  on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
 inv:=gen_random_uuid();
 insert into public.invoices(id,tenant_id,branch_id,invoice_no,is_return,ref_invoice_id,subtotal,discount,tax,total,change_given,customer_id,created_by,created_at,delivery_fee,channel,source_order_id)
 select inv,o.tenant_id,o.branch_id,'RET-'||lpad(seq::text,7,'0'),true,o.invoice_id,gross,0,tax_total,gross,0,original.customer_id,auth.uid(),now(),0,'store',o.id
 from public.invoices original where original.id=o.invoice_id and original.tenant_id=o.tenant_id;
 if not found then raise exception 'original_invoice_not_found'; end if;
 insert into public.invoice_items(id,tenant_id,invoice_id,product_id,name,qty,unit_price,discount,tax,cost)
 select gen_random_uuid(),o.tenant_id,inv,oi.product_id,oi.product_name,ri.qty,oi.unit_price,0,ri.tax_amount,case when ri.disposition='damaged' then 0 else oi.cost end
 from public.store_return_items ri join public.store_order_items oi on oi.id=ri.order_item_id where ri.return_id=rr.id;
 if o.payment_status='paid' then
  update public.store_return_requests set status='approved_pending_refund',owner_note=left(nullif(trim(p_note),''),500),return_invoice_id=inv,refund_amount=gross,processed_at=now(),processed_by=auth.uid(),updated_at=now() where id=rr.id;
  return jsonb_build_object('ok',true,'status','approved_pending_refund','return_invoice_id',inv,'refund_amount',gross,'restocked_cost',cost_value,'held_in_returns_warehouse',true);
 end if;
 posted:=public.finance_post_invoice_internal(inv);
 update public.store_return_requests set status='completed',owner_note=left(nullif(trim(p_note),''),500),return_invoice_id=inv,refund_amount=gross,processed_at=now(),processed_by=auth.uid(),updated_at=now() where id=rr.id;
 return jsonb_build_object('ok',true,'status','completed','return_invoice_id',inv,'refund_amount',gross,'accounting',posted);
end $$;
revoke all on function public.store_review_return(uuid,text,text,uuid[]) from public;
grant execute on function public.store_review_return(uuid,text,text,uuid[]) to authenticated;

create or replace function public.store_confirm_return_refund(p_return uuid,p_reference text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare rr public.store_return_requests; o public.store_orders; posted jsonb; new_refunded bigint; it record; hold_wh uuid; dest_wh uuid; new_status text;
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
 new_status:=case when new_refunded>=o.subtotal and coalesce(o.delivery_fee,0)=0 then 'refunded' else 'paid' end;
 for it in select ri.id return_item_id,ri.qty,ri.destination_warehouse_id,oi.product_id from public.store_return_items ri
  join public.store_order_items oi on oi.id=ri.order_item_id where ri.return_id=rr.id
 loop
  select sm.warehouse_id into hold_wh from public.stock_movements sm where sm.tenant_id=o.tenant_id and sm.ref_id=it.return_item_id
   and sm.reason='store_return_pending' and sm.kind='return' and sm.product_id=it.product_id order by sm.created_at limit 1;
  if hold_wh is null then raise exception 'return_hold_stock_missing'; end if;
  dest_wh:=it.destination_warehouse_id;
  if dest_wh is null or not exists(select 1 from public.warehouses where id=dest_wh and tenant_id=o.tenant_id) then raise exception 'return_destination_warehouse_missing'; end if;
  perform pg_advisory_xact_lock(hashtext(hold_wh::text||':'||it.product_id::text));
  perform pg_advisory_xact_lock(hashtext(dest_wh::text||':'||it.product_id::text));
  insert into public.stock_movements(tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by)
   values(o.tenant_id,hold_wh,it.product_id,-it.qty,'adjust','store_return_release',rr.id,auth.uid());
  insert into public.stock_movements(tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by)
   values(o.tenant_id,dest_wh,it.product_id,it.qty,'return',case when (select disposition from public.store_return_items where id=it.return_item_id)='damaged' then 'store_return_damaged' else 'store_return' end,rr.id,auth.uid());
 end loop;
 posted:=public.finance_post_invoice_internal(rr.return_invoice_id);
 update public.store_return_requests set status='completed',refund_reference=trim(p_reference),updated_at=now() where id=rr.id;
 update public.store_orders set refunded_amount=new_refunded,payment_status=new_status,updated_at=now() where id=o.id;
 return jsonb_build_object('ok',true,'status','completed','refunded_amount',new_refunded,'payment_status',new_status,'accounting',posted);
end $$;
revoke all on function public.store_confirm_return_refund(uuid,text) from public;
grant execute on function public.store_confirm_return_refund(uuid,text) to authenticated;
