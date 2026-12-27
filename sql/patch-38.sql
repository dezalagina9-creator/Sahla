-- patch-38: serialize stock posting and aggregate duplicate product lines
create or replace function public.store_finalize_order(p_order uuid) returns jsonb
language plpgsql security definer set search_path=public as $$
declare o public.store_orders; cust uuid; inv uuid; wh uuid; seq bigint; tax_total bigint; missing_product boolean; enough boolean; item record;
begin
  select * into o from public.store_orders where id=p_order for update;
  if not found then raise exception 'not_found'; end if;
  if o.status<>'delivered' then raise exception 'order_not_delivered'; end if;
  if o.invoice_id is not null then return jsonb_build_object('ok',true,'invoice_id',o.invoice_id,'invoice_status',o.invoice_posting_status,'inventory_status',o.inventory_posting_status); end if;
  if o.branch_id is null then
    update public.store_orders set invoice_posting_status='pending_branch',inventory_posting_status='no_warehouse' where id=o.id;
    return jsonb_build_object('ok',false,'reason','branch_required');
  end if;
  select exists(select 1 from public.store_order_items where order_id=o.id and product_id is null) into missing_product;
  if missing_product then
    update public.store_orders set invoice_posting_status='pending_product',inventory_posting_status='pending_product' where id=o.id;
    return jsonb_build_object('ok',false,'reason','product_reference_missing');
  end if;
  select id into cust from public.customers where tenant_id=o.tenant_id and phone=o.phone order by id limit 1;
  if cust is null then insert into public.customers(tenant_id,name,phone,address) values(o.tenant_id,o.customer_name,o.phone,o.address) returning id into cust; end if;
  insert into public.tenant_counters(tenant_id,name,value) values(o.tenant_id,'store_invoice',1)
    on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
  tax_total:=coalesce((select sum(tax) from public.store_order_items where order_id=o.id),0);
  inv:=gen_random_uuid();
  insert into public.invoices(id,tenant_id,branch_id,invoice_no,is_return,subtotal,discount,tax,total,change_given,customer_id,created_by,created_at,delivery_fee,channel,source_order_id)
  values(inv,o.tenant_id,o.branch_id,'WEB-'||lpad(seq::text,7,'0'),false,o.subtotal,0,tax_total,o.total,0,cust,null,now(),o.delivery_fee,'store',o.id);
  insert into public.invoice_items(id,tenant_id,invoice_id,product_id,name,qty,unit_price,discount,tax,cost)
  select gen_random_uuid(),i.tenant_id,inv,i.product_id,i.product_name,i.qty,i.unit_price,0,i.tax,i.cost
  from public.store_order_items i where i.order_id=o.id;
  select id into wh from public.warehouses where tenant_id=o.tenant_id and branch_id=o.branch_id and kind='branch' order by id limit 1;
  if wh is null then select id into wh from public.warehouses where tenant_id=o.tenant_id and kind='main' order by id limit 1; end if;
  if wh is null then
    update public.store_orders set invoice_id=inv,invoice_posting_status='posted',inventory_posting_status='no_warehouse' where id=o.id;
    return jsonb_build_object('ok',true,'invoice_id',inv,'invoice_status','posted','inventory_status','no_warehouse');
  end if;
  -- Serialize each warehouse/product stock check so concurrent deliveries cannot oversell.
  for item in select product_id from public.store_order_items where order_id=o.id group by product_id order by product_id loop
    perform pg_advisory_xact_lock(hashtext(wh::text||':'||item.product_id::text));
  end loop;
  select not exists(
    select 1 from (select product_id,sum(qty) as qty from public.store_order_items where order_id=o.id group by product_id) i
    where coalesce((select sum(sm.qty) from public.stock_movements sm where sm.tenant_id=o.tenant_id and sm.warehouse_id=wh and sm.product_id=i.product_id),0)<i.qty
  ) into enough;
  if not enough then
    update public.store_orders set invoice_id=inv,invoice_posting_status='posted',inventory_posting_status='insufficient_stock' where id=o.id;
    return jsonb_build_object('ok',true,'invoice_id',inv,'invoice_status','posted','inventory_status','insufficient_stock');
  end if;
  for item in select product_id,sum(qty) as qty from public.store_order_items where order_id=o.id group by product_id loop
    insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by)
    values(gen_random_uuid(),o.tenant_id,wh,item.product_id,-item.qty,'sale','store_order',o.id,null);
  end loop;
  update public.store_orders set invoice_id=inv,invoice_posting_status='posted',inventory_posting_status='posted' where id=o.id;
  return jsonb_build_object('ok',true,'invoice_id',inv,'invoice_status','posted','inventory_status','posted');
end $$;
revoke all on function public.store_finalize_order(uuid) from public,anon,authenticated;
