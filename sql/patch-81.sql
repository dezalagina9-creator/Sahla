-- patch-81: do not finalize unpaid online orders or cancel orders with unresolved online payment
create or replace function public.store_finalize_order(p_order uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare o public.store_orders; cust uuid; inv uuid; wh uuid; seq bigint; tax_total bigint; missing_product boolean; enough boolean; item record; has_reservation boolean; accounting jsonb;
begin
 select * into o from public.store_orders where id=p_order for update;
 if not found then raise exception 'not_found'; end if;
 if o.status<>'delivered' then raise exception 'order_not_delivered'; end if;
 if o.payment_method in ('kashier','paymob') and o.payment_status<>'paid' then raise exception 'online_payment_required'; end if;
 if o.invoice_id is not null then accounting:=public.finance_post_invoice_internal(o.invoice_id);
  return jsonb_build_object('ok',true,'invoice_id',o.invoice_id,'invoice_status',o.invoice_posting_status,'inventory_status',o.inventory_posting_status,'accounting',accounting); end if;
 if o.branch_id is null then update public.store_orders set invoice_posting_status='pending_branch',inventory_posting_status='no_warehouse' where id=o.id; return jsonb_build_object('ok',false,'reason','branch_required'); end if;
 select exists(select 1 from public.store_order_items where order_id=o.id and product_id is null) into missing_product;
 if missing_product then update public.store_orders set invoice_posting_status='pending_product',inventory_posting_status='pending_product' where id=o.id; return jsonb_build_object('ok',false,'reason','product_reference_missing'); end if;
 select id into cust from public.customers where tenant_id=o.tenant_id and phone=o.phone order by id limit 1;
 if cust is null then insert into public.customers(tenant_id,name,phone,address) values(o.tenant_id,o.customer_name,o.phone,o.address) returning id into cust; end if;
 insert into public.tenant_counters(tenant_id,name,value) values(o.tenant_id,'store_invoice',1)
  on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
 tax_total:=coalesce((select sum(tax) from public.store_order_items where order_id=o.id),0);
 inv:=gen_random_uuid();
 insert into public.invoices(id,tenant_id,branch_id,invoice_no,is_return,subtotal,discount,tax,total,change_given,customer_id,created_by,created_at,delivery_fee,channel,source_order_id)
 values(inv,o.tenant_id,o.branch_id,'WEB-'||lpad(seq::text,7,'0'),false,o.subtotal,0,tax_total,o.total,0,cust,null,now(),o.delivery_fee,'store',o.id);
 insert into public.invoice_items(id,tenant_id,invoice_id,product_id,name,qty,unit_price,discount,tax,cost)
 select gen_random_uuid(),i.tenant_id,inv,i.product_id,i.product_name,i.qty,i.unit_price,0,i.tax,i.cost from public.store_order_items i where i.order_id=o.id;
 accounting:=public.finance_post_invoice_internal(inv);
 select id into wh from public.warehouses where tenant_id=o.tenant_id and branch_id=o.branch_id and kind='branch' order by id limit 1;
 if wh is null then select id into wh from public.warehouses where tenant_id=o.tenant_id and kind='main' order by id limit 1; end if;
 if wh is null then update public.store_orders set invoice_id=inv,invoice_posting_status='posted',inventory_posting_status='no_warehouse' where id=o.id;
  return jsonb_build_object('ok',true,'invoice_id',inv,'invoice_status','posted','inventory_status','no_warehouse','accounting',accounting); end if;
 for item in select product_id from public.store_order_items where order_id=o.id group by product_id order by product_id loop
  perform pg_advisory_xact_lock(hashtext(wh::text||':'||item.product_id::text)); end loop;
 select exists(select 1 from public.store_stock_reservations where order_id=o.id and status='reserved') into has_reservation;
 select not exists(select 1 from (select product_id,sum(qty) qty from public.store_order_items where order_id=o.id group by product_id) i
  where coalesce((select sum(sm.qty) from public.stock_movements sm where sm.tenant_id=o.tenant_id and sm.warehouse_id=wh and sm.product_id=i.product_id),0)<i.qty) into enough;
 if not enough then update public.store_orders set invoice_id=inv,invoice_posting_status='posted',inventory_posting_status='insufficient_stock' where id=o.id;
  return jsonb_build_object('ok',true,'invoice_id',inv,'invoice_status','posted','inventory_status','insufficient_stock','accounting',accounting); end if;
 for item in select product_id,sum(qty) qty from public.store_order_items where order_id=o.id group by product_id loop
  insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by)
  values(gen_random_uuid(),o.tenant_id,wh,item.product_id,-item.qty,'sale','store_order',o.id,null); end loop;
 update public.store_stock_reservations set status='consumed',updated_at=now() where order_id=o.id and status='reserved';
 update public.store_orders set invoice_id=inv,invoice_posting_status='posted',inventory_posting_status='posted' where id=o.id;
 return jsonb_build_object('ok',true,'invoice_id',inv,'invoice_status','posted','inventory_status','posted','reservation_used',has_reservation,'accounting',accounting);
end $$;

create or replace function public.store_set_status(p_order uuid,p_status text)
returns void language plpgsql security definer set search_path=public as $$
declare o public.store_orders; r text:=public.cx_my_role(); ok boolean:=false;
begin
 select * into o from public.store_orders where id=p_order and tenant_id=public.cx_my_tenant() for update;
 if not found then raise exception 'not_found'; end if;
 if r='driver' then if o.driver_id is distinct from auth.uid() then raise exception 'not_yours'; end if; ok:=o.status='ready' and p_status='out';
 elsif r in ('cfo','branch_manager','cashier') then
  ok:=(p_status='cancelled' and o.status in ('new','preparing')) or (o.status='new' and p_status='preparing')
   or (o.status='preparing' and p_status='ready') or (o.status='ready' and p_status='out' and o.fulfillment='delivery')
   or (o.status='ready' and p_status='delivered' and o.fulfillment='pickup');
 end if;
 if not ok then raise exception 'bad_transition'; end if;
 if p_status='cancelled' and o.payment_status='paid' then raise exception 'refund_required_before_cancel'; end if;
 if p_status='cancelled' and o.payment_method in ('kashier','paymob') and o.payment_status<>'paid' then raise exception 'online_payment_pending'; end if;
 update public.store_orders set status=p_status,delivery_confirmed_at=case when p_status='delivered' and fulfillment='pickup' then now() else delivery_confirmed_at end,updated_at=now() where id=o.id;
 if p_status='cancelled' then update public.store_stock_reservations set status='released',updated_at=now() where order_id=o.id and status='reserved'; end if;
 if p_status='delivered' and o.fulfillment='pickup' then perform public.store_finalize_order(o.id); end if;
end $$;
revoke all on function public.store_finalize_order(uuid) from public;
grant execute on function public.store_finalize_order(uuid) to authenticated,service_role;
revoke all on function public.store_set_status(uuid,text) from public;
grant execute on function public.store_set_status(uuid,text) to authenticated;
