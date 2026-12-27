-- patch-96: authenticated, tenant-scoped read API for purchase return workflow
create or replace function public.nv_manage_purchase_returns()
returns jsonb language plpgsql stable security definer set search_path=public as $$
declare tid uuid:=public.cx_my_tenant(); role_name text:=public.cx_my_role(); orders_json jsonb; returns_json jsonb;
begin
 if auth.uid() is null or tid is null or role_name not in ('cfo','branch_manager','storekeeper','accountant') then raise exception 'forbidden'; end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'id',o.id,'return_no',o.return_no,'supplier_id',o.supplier_id,'supplier_name',o.supplier_name,
  'warehouse_id',o.warehouse_id,'warehouse_name',o.warehouse_name,'total',o.total,'note',o.note,
  'created_at',o.created_at,'purchase_order_id',o.purchase_order_id,'lines',o.lines
 ) order by o.created_at desc),'[]'::jsonb) into returns_json
 from (
  select r.id,r.return_no,r.supplier_id,s.name supplier_name,r.warehouse_id,w.name warehouse_name,
   r.total,r.note,r.created_at,r.purchase_order_id,
   (select coalesce(jsonb_agg(jsonb_build_object('product_id',p.id,'product_name',p.name,'qty',rl.qty,'unit_cost',rl.unit_cost,'line_total',rl.line_total) order by p.name),'[]'::jsonb)
    from public.purchase_return_lines rl join public.products p on p.id=rl.product_id
    where rl.return_id=r.id and rl.tenant_id=tid) as lines
  from public.purchase_returns r join public.suppliers s on s.id=r.supplier_id and s.tenant_id=tid
  join public.warehouses w on w.id=r.warehouse_id and w.tenant_id=tid
  where r.tenant_id=tid and (w.branch_id is null or public.cx_can_branch(w.branch_id))
  order by r.created_at desc limit 50
 ) o;
 select coalesce(jsonb_agg(jsonb_build_object(
  'id',o.id,'created_at',o.created_at,'supplier_id',o.supplier_id,'supplier_name',o.supplier_name,
  'warehouse_id',o.warehouse_id,'warehouse_name',o.warehouse_name,'purchase_order_id',o.purchase_order_id,
  'purchase_order_date',o.purchase_order_date,'total',o.total,'pay_kind',o.pay_kind,'lines',o.lines
 ) order by o.created_at desc),'[]'::jsonb) into orders_json
 from (
  select po.id,po.created_at,po.supplier_id,s.name supplier_name,po.warehouse_id,w.name warehouse_name,
   po.id as purchase_order_id,po.created_at as purchase_order_date,po.total,po.pay_kind,
   (select coalesce(jsonb_agg(jsonb_build_object(
    'id',pl.id,'product_id',pl.product_id,'product_name',p.name,'qty',pl.qty,'unit_cost',pl.unit_cost,
    'returned_qty',coalesce(x.returned_qty,0),'returnable_qty',greatest(0,pl.qty-coalesce(x.returned_qty,0))
   ) order by p.name),'[]'::jsonb)
    from public.purchase_lines pl join public.products p on p.id=pl.product_id and p.tenant_id=tid
    left join lateral (
     select sum(rl.qty) returned_qty from public.purchase_return_lines rl
     join public.purchase_returns rr on rr.id=rl.return_id and rr.status='posted'
     where rl.purchase_line_id=pl.id and rl.tenant_id=tid
    ) x on true
    where pl.po_id=po.id and pl.tenant_id=tid and pl.qty>coalesce(x.returned_qty,0)) as lines
  from public.purchase_orders po join public.suppliers s on s.id=po.supplier_id and s.tenant_id=tid
  join public.warehouses w on w.id=po.warehouse_id and w.tenant_id=tid
  where po.tenant_id=tid and po.status='received' and po.supplier_id is not null
   and (w.branch_id is null or public.cx_can_branch(w.branch_id))
   and exists (
    select 1 from public.purchase_lines pl
    left join lateral (
     select sum(rl.qty) returned_qty from public.purchase_return_lines rl
     join public.purchase_returns rr on rr.id=rl.return_id and rr.status='posted'
     where rl.purchase_line_id=pl.id and rl.tenant_id=tid
    ) x on true
    where pl.po_id=po.id and pl.tenant_id=tid and pl.qty>coalesce(x.returned_qty,0)
   )
  order by po.created_at desc limit 100
 ) o;
 return jsonb_build_object('orders',coalesce(orders_json,'[]'::jsonb),'returns',coalesce(returns_json,'[]'::jsonb));
end $$;
revoke all on function public.nv_manage_purchase_returns() from public;
grant execute on function public.nv_manage_purchase_returns() to authenticated;
