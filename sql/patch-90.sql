-- patch-90: prevent returns after a full refund and do not label retained delivery fees as fully refunded
create or replace function public.store_request_return(p_track text,p_customer uuid,p_reason text,p_items jsonb)
returns jsonb language plpgsql security definer set search_path=public as $$
declare o public.store_orders; c public.store_customers; rid uuid; it jsonb; oi public.store_order_items; q integer; used_qty bigint; line_count integer:=0;
begin
 if length(coalesce(p_track,''))<24 or length(p_track)>80 then raise exception 'bad_track'; end if;
 if length(coalesce(trim(p_reason),''))<5 or length(p_reason)>500 then raise exception 'bad_return_reason'; end if;
 if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)<1 or jsonb_array_length(p_items)>60 then raise exception 'bad_return_items'; end if;
 select * into o from public.store_orders where track_token=p_track for update;
 if not found then raise exception 'order_not_found'; end if;
 select * into c from public.store_customers where token=p_customer and id=o.customer_id and tenant_id=o.tenant_id;
 if not found then raise exception 'customer_mismatch'; end if;
 if o.status<>'delivered' then raise exception 'return_after_delivery_only'; end if;
 if o.payment_status='refunded' then raise exception 'order_already_refunded'; end if;
 if o.invoice_id is null or o.invoice_posting_status<>'posted' or o.inventory_posting_status<>'posted' then raise exception 'return_requires_posted_invoice_and_stock'; end if;
 if exists(select 1 from (select value->>'id' id,count(*) n from jsonb_array_elements(p_items) group by value->>'id') x where x.n>1) then raise exception 'duplicate_return_item'; end if;
 insert into public.store_return_requests(tenant_id,order_id,customer_id,reason) values(o.tenant_id,o.id,c.id,trim(p_reason)) returning id into rid;
 for it in select value from jsonb_array_elements(p_items) loop
  begin q:=(it->>'qty')::integer; exception when others then raise exception 'bad_return_quantity'; end;
  if q<1 or q>99 then raise exception 'bad_return_quantity'; end if;
  select * into oi from public.store_order_items where id=(it->>'id')::uuid and order_id=o.id and tenant_id=o.tenant_id;
  if not found then raise exception 'return_item_not_in_order'; end if;
  select coalesce(sum(ri.qty),0) into used_qty from public.store_return_items ri join public.store_return_requests rr on rr.id=ri.return_id
   where ri.order_item_id=oi.id and rr.status in ('requested','approved_pending_refund','completed');
  if used_qty+q>oi.qty then raise exception 'return_quantity_exceeds_purchased'; end if;
  insert into public.store_return_items(return_id,order_item_id,qty) values(rid,oi.id,q);
  line_count:=line_count+1;
 end loop;
 if line_count=0 then raise exception 'bad_return_items'; end if;
 return jsonb_build_object('ok',true,'return_id',rid,'status','requested');
end $$;
revoke all on function public.store_request_return(text,uuid,text,jsonb) from public;
grant execute on function public.store_request_return(text,uuid,text,jsonb) to anon,authenticated;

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
 update public.store_orders set refunded_amount=new_refunded,payment_status=new_status,updated_at=now() where id=o.id;
 return jsonb_build_object('ok',true,'status','completed','refunded_amount',new_refunded,'payment_status',new_status,'accounting',posted);
end $$;
revoke all on function public.store_confirm_return_refund(uuid,text) from public;
grant execute on function public.store_confirm_return_refund(uuid,text) to authenticated;
