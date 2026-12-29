
alter table public.purchase_orders add column if not exists request_key uuid;
create unique index if not exists purchase_orders_request_key_uidx
  on public.purchase_orders(tenant_id,request_key) where request_key is not null;

create or replace function public.nv_receive_po(p_po uuid)
returns text
language plpgsql
security definer
set search_path = public
as $function$
declare
  o public.purchase_orders;
  w public.warehouses;
  l record;
  p public.products;
  v_total bigint:=0;
  v_old_qty numeric;
  v_old_cost bigint;
  v_new_cost bigint;
  v_lock_scope uuid;
begin
  if auth.uid() is null or public.cx_my_tenant() is null
     or public.cx_my_role() not in ('cfo','branch_manager','storekeeper','accountant')
     or not public.cx_has_screen('pur_orders') then
    raise exception 'forbidden';
  end if;
  select * into o from public.purchase_orders
  where id=p_po and tenant_id=public.cx_my_tenant() for update;
  if not found then raise exception 'أمر الشراء غير موجود'; end if;
  if o.supplier_id is not null and not exists(
    select 1 from public.suppliers s where s.id=o.supplier_id and s.tenant_id=o.tenant_id
  ) then raise exception 'purchase_supplier_not_found'; end if;
  if o.pay_kind='credit' and o.supplier_id is null then raise exception 'purchase_supplier_required'; end if;
  select * into w from public.warehouses where id=o.warehouse_id and tenant_id=o.tenant_id;
  if not found or w.kind<>'branch' or w.branch_id is null then raise exception 'purchase_warehouse_not_found'; end if;
  if not public.cx_can_branch(w.branch_id) then raise exception 'لا توجد صلاحية للفرع'; end if;
  if o.status='received' then
    perform public.finance_post_purchase_internal(p_po);
    return 'already';
  end if;
  if o.status<>'draft' then raise exception 'purchase_order_not_draft'; end if;

  for l in
    select * from public.purchase_lines
    where po_id=p_po and tenant_id=o.tenant_id
    order by product_id
  loop
    if l.qty<=0 or l.qty>1000000000 or l.unit_cost<0 then raise exception 'بيانات صنف غير صحيحة'; end if;
    select * into p from public.products
    where id=l.product_id and tenant_id=o.tenant_id and is_active=true
    for update;
    if not found then raise exception 'purchase_product_not_found_or_inactive'; end if;

    v_lock_scope:=coalesce(w.branch_id,w.id);
    perform pg_advisory_xact_lock(hashtext(v_lock_scope::text||':'||l.product_id::text));
    select coalesce(sum(sm.qty),0) into v_old_qty
    from public.stock_movements sm
    where sm.tenant_id=o.tenant_id and sm.warehouse_id=o.warehouse_id and sm.product_id=l.product_id;
    v_old_cost:=coalesce(p.cost,0);
    insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,created_by)
    values(gen_random_uuid(),o.tenant_id,o.warehouse_id,l.product_id,l.qty,'purchase','PO '||p_po::text,auth.uid());
    v_new_cost:=case when v_old_qty>0
      then round((v_old_qty*v_old_cost+l.qty*l.unit_cost)/(v_old_qty+l.qty))::bigint
      else l.unit_cost end;
    update public.products set cost=v_new_cost,updated_at=now()
    where id=l.product_id and tenant_id=o.tenant_id;
    v_total:=v_total+round(l.qty*l.unit_cost)::bigint;
  end loop;

  if v_total<=0 then raise exception 'أمر الشراء فارغ أو إجماليه صفر'; end if;
  update public.purchase_orders
  set status='received',received_at=now(),total=v_total
  where id=p_po and tenant_id=o.tenant_id and status='draft';
  if not found then raise exception 'purchase_order_state_changed'; end if;
  insert into public.purchases(tenant_id,warehouse_id,supplier_id,total,created_by)
  values(o.tenant_id,o.warehouse_id,o.supplier_id,v_total,auth.uid());
  if o.pay_kind='credit' then
    insert into public.party_ledger(tenant_id,party_kind,party_id,kind,delta,note)
    values(o.tenant_id,'supplier',o.supplier_id,'credit',v_total,'فاتورة مشتريات '||p_po::text);
  end if;
  perform public.finance_post_purchase_internal(p_po);
  return 'ok';
end
$function$;

create or replace function public.nv_create_purchase_order(
  p_supplier uuid,
  p_warehouse uuid,
  p_pay_kind text,
  p_lines jsonb,
  p_receive boolean,
  p_request_key uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  tid uuid:=public.cx_my_tenant();
  role_name text:=public.cx_my_role();
  w public.warehouses;
  l jsonb;
  v_product public.products;
  v_id uuid:=gen_random_uuid();
  v_qty numeric;
  v_cost bigint;
  v_total bigint:=0;
  v_status text:='draft';
  v_receive_result text;
  v_existing public.purchase_orders;
begin
  if auth.uid() is null or tid is null
     or role_name not in ('cfo','branch_manager','storekeeper','accountant')
     or not public.cx_has_screen('pur_orders') then
    raise exception 'forbidden';
  end if;
  if p_request_key is null then raise exception 'purchase_request_key_required'; end if;
  if lower(coalesce(p_pay_kind,'')) not in ('cash','bank','credit') then raise exception 'purchase_pay_kind_invalid'; end if;
  if lower(p_pay_kind)='credit' and p_supplier is null then raise exception 'purchase_supplier_required'; end if;
  if p_supplier is not null and not exists(select 1 from public.suppliers s where s.id=p_supplier and s.tenant_id=tid) then
    raise exception 'purchase_supplier_not_found';
  end if;
  if coalesce(jsonb_typeof(p_lines),'')<>'array'
     or jsonb_array_length(coalesce(p_lines,'[]'::jsonb))<1
     or jsonb_array_length(coalesce(p_lines,'[]'::jsonb))>500 then
    raise exception 'purchase_lines_required';
  end if;
  if exists(
    select 1 from jsonb_array_elements(p_lines) x
    group by (x->>'product_id') having count(*)>1
  ) then raise exception 'duplicate_purchase_product_line'; end if;

  perform pg_advisory_xact_lock(hashtext('purchase-order-request:'||tid::text||':'||p_request_key::text));
  select * into v_existing from public.purchase_orders
  where tenant_id=tid and request_key=p_request_key;
  if found then
    return jsonb_build_object('ok',true,'duplicate',true,'id',v_existing.id,'status',v_existing.status,'total',v_existing.total);
  end if;

  select * into w from public.warehouses
  where id=p_warehouse and tenant_id=tid and kind='branch';
  if not found or w.branch_id is null then raise exception 'purchase_warehouse_not_found'; end if;
  if not public.cx_can_branch(w.branch_id) then raise exception 'forbidden_branch'; end if;

  for l in select value from jsonb_array_elements(p_lines)
  loop
    if nullif(l->>'product_id','') is null or nullif(l->>'qty','') is null or nullif(l->>'unit_cost','') is null then
      raise exception 'bad_purchase_line';
    end if;
    v_qty:=(l->>'qty')::numeric;
    v_cost:=(l->>'unit_cost')::bigint;
    if v_qty<=0 or v_qty>1000000000 or v_cost<0 then raise exception 'purchase_qty_or_cost_invalid'; end if;
    select * into v_product from public.products
    where id=(l->>'product_id')::uuid and tenant_id=tid and is_active=true
    for share;
    if not found then raise exception 'purchase_product_not_found_or_inactive'; end if;
    v_total:=v_total+round(v_qty*v_cost)::bigint;
  end loop;

  insert into public.purchase_orders(
    id,tenant_id,supplier_id,warehouse_id,status,pay_kind,total,created_by,request_key
  ) values(v_id,tid,p_supplier,p_warehouse,'draft',lower(p_pay_kind),v_total,auth.uid(),p_request_key);
  for l in select value from jsonb_array_elements(p_lines)
  loop
    insert into public.purchase_lines(tenant_id,po_id,product_id,qty,unit_cost)
    values(tid,v_id,(l->>'product_id')::uuid,(l->>'qty')::numeric,(l->>'unit_cost')::bigint);
  end loop;

  if coalesce(p_receive,false) then
    v_receive_result:=public.nv_receive_po(v_id);
    v_status:='received';
    select total into v_total from public.purchase_orders where id=v_id and tenant_id=tid;
  end if;
  return jsonb_build_object('ok',true,'duplicate',false,'id',v_id,'status',v_status,'total',v_total,'receive_result',v_receive_result);
end
$function$;

revoke all on function public.nv_create_purchase_order(uuid,uuid,text,jsonb,boolean,uuid) from public,anon;
grant execute on function public.nv_create_purchase_order(uuid,uuid,text,jsonb,boolean,uuid) to authenticated;

CREATE OR REPLACE FUNCTION public.nv_manage_purchase_returns()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare tid uuid:=public.cx_my_tenant(); role_name text:=public.cx_my_role(); orders_json jsonb; returns_json jsonb;
begin
 if auth.uid() is null or tid is null or role_name not in ('cfo','branch_manager','storekeeper','accountant') or not public.cx_has_screen('pur_orders') then raise exception 'forbidden'; end if;
 select coalesce(jsonb_agg(jsonb_build_object(
   'id',o.id,'return_no',o.return_no,'supplier_id',o.supplier_id,'supplier_name',o.supplier_name,
   'warehouse_id',o.warehouse_id,'warehouse_name',o.warehouse_name,'total',o.total,'note',o.note,
   'created_at',o.created_at,'purchase_order_id',o.purchase_order_id,'lines',o.lines
 ) order by o.created_at desc),'[]'::jsonb) into returns_json
 from (
   select r.id,r.return_no,r.supplier_id,s.name supplier_name,r.warehouse_id,w.name warehouse_name,
     r.total,r.note,r.created_at,r.purchase_order_id,
     (select coalesce(jsonb_agg(jsonb_build_object(
       'product_id',p.id,'product_name',p.name,'qty',rl.qty,'unit_cost',rl.unit_cost,'line_total',rl.line_total
     ) order by p.name),'[]'::jsonb)
      from public.purchase_return_lines rl join public.products p on p.id=rl.product_id and p.tenant_id=tid
      where rl.return_id=r.id and rl.tenant_id=tid) as lines
   from public.purchase_returns r
   join public.suppliers s on s.id=r.supplier_id and s.tenant_id=tid
   join public.warehouses w on w.id=r.warehouse_id and w.tenant_id=tid
   where r.tenant_id=tid and w.kind='branch' and ((w.branch_id is not null and public.cx_can_branch(w.branch_id)) or (role_name<>'branch_manager' and w.branch_id is null))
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
       'id',pl.id,'product_id',pl.product_id,'product_name',p.name,'qty',pl.qty,
       'unit_cost',pl.unit_cost,'returned_qty',coalesce(x.returned_qty,0),
       'returnable_qty',greatest(0,pl.qty-coalesce(x.returned_qty,0))
     ) order by p.name),'[]'::jsonb)
      from public.purchase_lines pl
      join public.products p on p.id=pl.product_id and p.tenant_id=tid
      left join lateral (
        select sum(rl.qty) returned_qty from public.purchase_return_lines rl
        join public.purchase_returns rr on rr.id=rl.return_id and rr.status='posted'
        where rl.purchase_line_id=pl.id and rl.tenant_id=tid
      ) x on true
      where pl.po_id=po.id and pl.tenant_id=tid and pl.qty>coalesce(x.returned_qty,0)) as lines
   from public.purchase_orders po
   join public.suppliers s on s.id=po.supplier_id and s.tenant_id=tid
   join public.warehouses w on w.id=po.warehouse_id and w.tenant_id=tid
   where po.tenant_id=tid and po.status='received' and po.supplier_id is not null
     and ((w.branch_id is not null and public.cx_can_branch(w.branch_id)) or (role_name<>'branch_manager' and w.branch_id is null))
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
end $function$
;
CREATE OR REPLACE FUNCTION public.nv_return_purchase(p_po uuid, p_lines jsonb, p_note text DEFAULT NULL::text, p_request_key uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
 tid uuid:=public.cx_my_tenant(); role_name text:=public.cx_my_role();
 o public.purchase_orders; w public.warehouses; pl public.purchase_lines; mov record;
 it jsonb; line_id uuid; q numeric; returned_qty numeric; line_total bigint;
 total_amount bigint:=0; seq bigint; rid uuid; return_no text; existing public.purchase_returns;
 inventory_id uuid; payable_id uuid; jid uuid; entry_no text;
begin
 if auth.uid() is null or tid is null or role_name not in ('cfo','branch_manager','storekeeper','accountant') or not public.cx_has_screen('pur_orders') then raise exception 'forbidden'; end if;
 if p_lines is null or jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)=0 then raise exception 'purchase_return_lines_required'; end if;
 if p_request_key is not null then
  select * into existing from public.purchase_returns where tenant_id=tid and request_key=p_request_key;
  if found then return jsonb_build_object('ok',true,'duplicate',true,'return_id',existing.id,'return_no',existing.return_no,'total',existing.total); end if;
 end if;
 select * into o from public.purchase_orders where id=p_po and tenant_id=tid for update;
 if not found or o.status<>'received' then raise exception 'purchase_order_not_received'; end if;
 if not exists(select 1 from public.suppliers s where s.id=o.supplier_id and s.tenant_id=tid) then raise exception 'purchase_supplier_not_found'; end if;
 if o.supplier_id is null then raise exception 'purchase_supplier_required'; end if;
 select * into w from public.warehouses where id=o.warehouse_id and tenant_id=tid;
 if not found or w.kind<>'branch' then raise exception 'purchase_warehouse_not_found'; end if;
 if w.branch_id is not null and not public.cx_can_branch(w.branch_id) then raise exception 'forbidden_branch'; end if;
 if role_name='branch_manager' and w.branch_id is null then raise exception 'branch_warehouse_required'; end if;
 perform pg_advisory_xact_lock(hashtext('purchase-return:'||p_po::text));
 if p_request_key is not null then
  select * into existing from public.purchase_returns where tenant_id=tid and request_key=p_request_key;
  if found then return jsonb_build_object('ok',true,'duplicate',true,'return_id',existing.id,'return_no',existing.return_no,'total',existing.total); end if;
 end if;
 insert into public.tenant_counters(tenant_id,name,value) values(tid,'purchase_return',1)
 on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
 return_no:='PRT-'||lpad(seq::text,7,'0'); rid:=gen_random_uuid();
 insert into public.purchase_returns(id,tenant_id,purchase_order_id,supplier_id,warehouse_id,return_no,request_key,status,total,note,created_by)
 values(rid,tid,o.id,o.supplier_id,o.warehouse_id,return_no,p_request_key,'posted',1,left(nullif(trim(p_note),''),500),auth.uid());
 for it in select value from jsonb_array_elements(p_lines) loop
  if nullif(it->>'purchase_line_id','') is null or nullif(it->>'qty','') is null then raise exception 'bad_purchase_return_line'; end if;
  line_id:=(it->>'purchase_line_id')::uuid; q:=(it->>'qty')::numeric;
  if q<=0 then raise exception 'purchase_return_qty_must_be_positive'; end if;
  select * into pl from public.purchase_lines where id=line_id and po_id=o.id and tenant_id=tid for update;
  if not found then raise exception 'purchase_line_not_in_order'; end if;
  if not exists(select 1 from public.products p where p.id=pl.product_id and p.tenant_id=tid and p.is_active) then raise exception 'purchase_product_not_found'; end if;
  select coalesce(sum(rl.qty),0) into returned_qty
  from public.purchase_return_lines rl join public.purchase_returns rr on rr.id=rl.return_id
  where rl.purchase_line_id=pl.id and rl.tenant_id=tid and rr.status='posted';
  if returned_qty+q>pl.qty then raise exception 'purchase_return_exceeds_received_qty'; end if;
  line_total:=round(q*pl.unit_cost)::bigint;
  insert into public.purchase_return_lines(tenant_id,return_id,purchase_line_id,product_id,qty,unit_cost,line_total)
  values(tid,rid,pl.id,pl.product_id,q,pl.unit_cost,line_total);
  total_amount:=total_amount+line_total;
 end loop;
 if total_amount<=0 then raise exception 'purchase_return_total_must_be_positive'; end if;
 -- Match the stock lock used by store_place_order so reservations and supplier returns cannot race.
 for mov in select distinct rl.product_id from public.purchase_return_lines rl
  where rl.return_id=rid and rl.tenant_id=tid order by rl.product_id loop
  perform pg_advisory_xact_lock(hashtext(coalesce(w.branch_id::text,o.warehouse_id::text)||':'||mov.product_id::text));
 end loop;
 -- Never return units already reserved for a pending customer order.
 if exists (
  select 1 from (
   select product_id,sum(qty) qty from public.purchase_return_lines
   where return_id=rid and tenant_id=tid group by product_id
  ) x
  where x.qty > (
   select coalesce((select sum(sm.qty) from public.stock_movements sm
     where sm.tenant_id=tid and sm.warehouse_id=o.warehouse_id and sm.product_id=x.product_id),0)
    -coalesce((select sum(sr.qty) from public.store_stock_reservations sr
     where sr.tenant_id=tid and sr.warehouse_id=o.warehouse_id and sr.product_id=x.product_id and sr.status='reserved'),0)
  )
 ) then raise exception 'purchase_return_exceeds_available_unreserved_stock'; end if;
 update public.purchase_returns set total=total_amount where id=rid and tenant_id=tid;
 for mov in select rl.product_id,rl.qty from public.purchase_return_lines rl
  where rl.return_id=rid and rl.tenant_id=tid loop
  insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by)
  values(gen_random_uuid(),tid,o.warehouse_id,mov.product_id,-mov.qty,'return','Purchase return '||return_no,rid,auth.uid());
 end loop;
 perform public.finance_seed_chart_for_tenant(tid);
 select id into inventory_id from public.finance_accounts where tenant_id=tid and code='1300';
 select id into payable_id from public.finance_accounts where tenant_id=tid and code='2100';
 if inventory_id is null or payable_id is null then raise exception 'account_chart_incomplete'; end if;
 select id into jid from public.finance_journals where tenant_id=tid and source_type='purchase_return' and source_id=rid;
 if jid is null then
  insert into public.tenant_counters(tenant_id,name,value) values(tid,'finance_auto_journal',1)
  on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
  entry_no:='PRT-'||lpad(seq::text,7,'0'); jid:=gen_random_uuid();
  insert into public.finance_journals(id,tenant_id,branch_id,entry_no,entry_date,description,source_type,source_id,idempotency_key,status,total_debit,total_credit,created_by,posted_by,posted_at)
  values(jid,tid,w.branch_id,entry_no,now()::date,'إشعار خصم مرتجع مشتريات '||return_no,'purchase_return',rid,'purchase_return:'||rid::text,'posted',total_amount,total_amount,auth.uid(),auth.uid(),now());
  insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description,party_kind,party_id)
  values(tid,jid,payable_id,total_amount,0,'تخفيض مستحقات المورد بإشعار خصم','supplier',o.supplier_id);
  insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
  values(tid,jid,inventory_id,0,total_amount,'تخفيض قيمة المخزون المرتجع للمورد');
 end if;
 insert into public.party_ledger(tenant_id,party_kind,party_id,kind,delta,note,created_by)
 values(tid,'supplier',o.supplier_id,'payment',-total_amount,'إشعار خصم مرتجع مشتريات '||return_no,auth.uid());
 return jsonb_build_object('ok',true,'duplicate',false,'return_id',rid,'return_no',return_no,'total',total_amount,'journal_id',jid,'stock_reversed',true,'supplier_credit_note',true);
end $function$
;
