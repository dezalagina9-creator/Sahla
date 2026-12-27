-- patch-70: validate the warehouse tenant and branch before retrying purchase journal posting
create or replace function public.nv_receive_po(p_po uuid)
returns text language plpgsql security definer set search_path=public as $$
declare o purchase_orders; l record; w warehouses; v_total bigint:=0; v_old numeric; v_new numeric;
begin
  select * into o from purchase_orders where id=p_po and tenant_id=cx_my_tenant() for update;
  if not found then raise exception 'أمر الشراء غير موجود'; end if;
  if cx_my_role() not in ('cfo','branch_manager','storekeeper','accountant') then raise exception 'لا توجد صلاحية'; end if;
  if o.status='received' then
    select * into w from warehouses where id=o.warehouse_id and tenant_id=o.tenant_id;
    if not found then raise exception 'المخزن غير موجود'; end if;
    if w.branch_id is not null and not public.cx_can_branch(w.branch_id) then raise exception 'لا توجد صلاحية للفرع'; end if;
    perform public.finance_post_purchase_internal(p_po);
    return 'already';
  end if;
  select * into w from warehouses where id=o.warehouse_id and tenant_id=o.tenant_id;
  if not found then raise exception 'المخزن غير موجود'; end if;
  if w.branch_id is not null and not public.cx_can_branch(w.branch_id) then raise exception 'لا توجد صلاحية للفرع'; end if;
  for l in select * from purchase_lines where po_id=p_po and tenant_id=o.tenant_id loop
    if l.qty<=0 or l.unit_cost<0 then raise exception 'بيانات صنف غير صحيحة'; end if;
    perform pg_advisory_xact_lock(hashtext(o.warehouse_id::text||':'||l.product_id::text));
    select coalesce(sum(qty),0) into v_old from stock_movements where tenant_id=o.tenant_id and warehouse_id=o.warehouse_id and product_id=l.product_id;
    select coalesce(cost,0) into v_new from products where id=l.product_id and tenant_id=o.tenant_id;
    insert into stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,created_by)
    values(gen_random_uuid(),o.tenant_id,o.warehouse_id,l.product_id,l.qty,'purchase','PO '||p_po::text,auth.uid());
    update products set cost=case when v_old+l.qty>0 then round((v_old*v_new+l.qty*l.unit_cost)/(v_old+l.qty))::bigint else l.unit_cost end
    where id=l.product_id and tenant_id=o.tenant_id;
    v_total:=v_total+round(l.qty*l.unit_cost)::bigint;
  end loop;
  if v_total<=0 then raise exception 'أمر الشراء فارغ'; end if;
  update purchase_orders set status='received',received_at=now(),total=v_total where id=p_po;
  insert into purchases(tenant_id,warehouse_id,supplier_id,total,created_by)
  values(o.tenant_id,o.warehouse_id,o.supplier_id,v_total,auth.uid());
  if o.pay_kind='credit' and o.supplier_id is not null then
    insert into party_ledger(tenant_id,party_kind,party_id,kind,delta,note)
    values(o.tenant_id,'supplier',o.supplier_id,'credit',v_total,'فاتورة مشتريات '||p_po::text);
  end if;
  perform public.finance_post_purchase_internal(p_po);
  return 'ok';
end $$;
