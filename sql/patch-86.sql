-- patch-86: separate resellable returned goods from damaged goods during inspection
alter table public.store_return_items add column if not exists disposition text not null default 'restock';
alter table public.store_return_items drop constraint if exists store_return_items_disposition_check;
alter table public.store_return_items add constraint store_return_items_disposition_check check(disposition in ('restock','damaged'));

create or replace function public.store_manage_returns()
returns jsonb language plpgsql stable security definer set search_path=public as $$
declare tid uuid:=public.cx_my_tenant(); r text:=public.cx_my_role();
begin
 if auth.uid() is null or tid is null or r not in ('cfo','branch_manager','cashier') then raise exception 'forbidden'; end if;
 return (select coalesce(jsonb_agg(jsonb_build_object(
  'id',rr.id,'order_id',o.id,'order_no',o.order_no,'customer_name',o.customer_name,'phone',o.phone,
  'payment_status',o.payment_status,'payment_method',o.payment_method,'status',rr.status,'reason',rr.reason,
  'owner_note',rr.owner_note,'refund_amount',rr.refund_amount,'refund_reference',rr.refund_reference,
  'return_invoice_no',ri.invoice_no,'created_at',rr.created_at,
  'items',(select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'name',oi.product_name,'qty',x.qty,
    'unit_price',oi.unit_price,'disposition',x.disposition) order by oi.product_name),'[]'::jsonb)
    from public.store_return_items x join public.store_order_items oi on oi.id=x.order_item_id where x.return_id=rr.id)
 ) order by rr.created_at desc),'[]'::jsonb)
 from public.store_return_requests rr join public.store_orders o on o.id=rr.order_id
 left join public.invoices ri on ri.id=rr.return_invoice_id
 where rr.tenant_id=tid and (r='cfo' or o.branch_id is null or public.cx_can_branch(o.branch_id))
 and rr.created_at>=now()-interval '180 days');
end $$;
revoke all on function public.store_manage_returns() from public;
grant execute on function public.store_manage_returns() to authenticated;

drop function if exists public.store_review_return(uuid,text,text);
create function public.store_review_return(
 p_return uuid,p_decision text,p_note text default null,p_damaged_items uuid[] default '{}'::uuid[]
) returns jsonb language plpgsql security definer set search_path=public as $$
declare rr public.store_return_requests; o public.store_orders; it record; wh uuid; seq bigint; inv uuid;
 gross bigint:=0; tax_total bigint:=0; cost_value bigint:=0; prev_qty bigint; prev_tax bigint; tax_part bigint; posted jsonb;
begin
 if auth.uid() is null or public.cx_my_role() not in ('cfo','branch_manager','cashier') then raise exception 'forbidden'; end if;
 if p_decision not in ('approve','reject') then raise exception 'bad_decision'; end if;
 select * into rr from public.store_return_requests where id=p_return and tenant_id=public.cx_my_tenant() for update;
 if not found then raise exception 'return_not_found'; end if;
 select * into o from public.store_orders where id=rr.order_id for update;
 if o.branch_id is not null and public.cx_my_role()<>'cfo' and not public.cx_can_branch(o.branch_id) then raise exception 'forbidden_branch'; end if;
 if rr.status<>'requested' then raise exception 'return_already_processed'; end if;
 if p_decision='reject' then
  update public.store_return_requests set status='rejected',owner_note=left(nullif(trim(p_note),''),500),processed_at=now(),processed_by=auth.uid(),updated_at=now() where id=rr.id;
  return jsonb_build_object('ok',true,'status','rejected');
 end if;
 if exists(select 1 from public.store_return_requests x where x.order_id=o.id and x.id<>rr.id and x.status='approved_pending_refund') then raise exception 'another_refund_is_pending'; end if;
 if o.status<>'delivered' or o.invoice_id is null or o.invoice_posting_status<>'posted' or o.inventory_posting_status<>'posted' then raise exception 'return_requires_posted_invoice_and_stock'; end if;
 if exists(select 1 from unnest(coalesce(p_damaged_items,'{}'::uuid[])) x(id)
   where not exists(select 1 from public.store_return_items ri where ri.id=x.id and ri.return_id=rr.id)) then raise exception 'bad_damaged_return_item'; end if;
 for it in select ri.id return_item_id,ri.order_item_id,ri.qty,oi.product_id,oi.product_name,oi.unit_price,oi.qty sold_qty,oi.tax,oi.cost
  from public.store_return_items ri join public.store_order_items oi on oi.id=ri.order_item_id
  where ri.return_id=rr.id order by oi.product_id
 loop
  select coalesce(sum(x.qty),0),coalesce(sum(x.tax_amount),0) into prev_qty,prev_tax
   from public.store_return_items x join public.store_return_requests r2 on r2.id=x.return_id
   where x.order_item_id=it.order_item_id and r2.status in ('approved_pending_refund','completed');
  if prev_qty+it.qty>=it.sold_qty then tax_part:=it.tax-prev_tax;
  else tax_part:=floor(it.tax::numeric*it.qty/it.sold_qty)::bigint; end if;
  if tax_part<0 then raise exception 'return_tax_calculation_error'; end if;
  if it.return_item_id=any(coalesce(p_damaged_items,'{}'::uuid[])) then
   update public.store_return_items set tax_amount=tax_part,cost_amount=0,disposition='damaged' where id=it.return_item_id;
   select id into wh from public.warehouses where tenant_id=o.tenant_id and kind='damaged'
    and (branch_id=o.branch_id or branch_id is null) order by (branch_id=o.branch_id) desc limit 1;
   if wh is null then raise exception 'damaged_warehouse_missing'; end if;
  else
   update public.store_return_items set tax_amount=tax_part,cost_amount=coalesce(it.cost,0)*it.qty,disposition='restock' where id=it.return_item_id;
   select sm.warehouse_id into wh from public.stock_movements sm
    where sm.tenant_id=o.tenant_id and sm.ref_id=o.id and sm.product_id=it.product_id and sm.kind='sale' and sm.qty<0 order by sm.created_at limit 1;
   if wh is null then raise exception 'original_stock_movement_missing'; end if;
   cost_value:=cost_value+coalesce(it.cost,0)*it.qty;
  end if;
  gross:=gross+it.unit_price*it.qty; tax_total:=tax_total+tax_part;
  perform pg_advisory_xact_lock(hashtext(wh::text||':'||it.product_id::text));
  insert into public.stock_movements(tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by)
   values(o.tenant_id,wh,it.product_id,it.qty,'return',case when it.return_item_id=any(coalesce(p_damaged_items,'{}'::uuid[])) then 'store_return_damaged' else 'store_return' end,rr.id,auth.uid());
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
 select gen_random_uuid(),o.tenant_id,inv,oi.product_id,oi.product_name,ri.qty,oi.unit_price,0,ri.tax_amount,
  case when ri.disposition='damaged' then 0 else oi.cost end
 from public.store_return_items ri join public.store_order_items oi on oi.id=ri.order_item_id where ri.return_id=rr.id;
 if o.payment_status='paid' then
  update public.store_return_requests set status='approved_pending_refund',owner_note=left(nullif(trim(p_note),''),500),
   return_invoice_id=inv,refund_amount=gross,processed_at=now(),processed_by=auth.uid(),updated_at=now() where id=rr.id;
  return jsonb_build_object('ok',true,'status','approved_pending_refund','return_invoice_id',inv,'refund_amount',gross,'restocked_cost',cost_value);
 end if;
 posted:=public.finance_post_invoice_internal(inv);
 update public.store_return_requests set status='completed',owner_note=left(nullif(trim(p_note),''),500),
  return_invoice_id=inv,refund_amount=gross,processed_at=now(),processed_by=auth.uid(),updated_at=now() where id=rr.id;
 return jsonb_build_object('ok',true,'status','completed','return_invoice_id',inv,'refund_amount',gross,'accounting',posted);
end $$;
revoke all on function public.store_review_return(uuid,text,text,uuid[]) from public;
grant execute on function public.store_review_return(uuid,text,text,uuid[]) to authenticated;
