-- patch-99: supplier purchase returns must preserve stock reserved for pending store orders
create or replace function public.nv_return_purchase(
 p_po uuid,p_lines jsonb,p_note text default null,p_request_key uuid default null
) returns jsonb
language plpgsql security definer set search_path=public as $$
declare
 tid uuid:=public.cx_my_tenant(); role_name text:=public.cx_my_role();
 o public.purchase_orders; w public.warehouses; pl public.purchase_lines; mov record;
 it jsonb; line_id uuid; q numeric; returned_qty numeric; line_total bigint;
 total_amount bigint:=0; seq bigint; rid uuid; return_no text; existing public.purchase_returns;
 inventory_id uuid; payable_id uuid; jid uuid; entry_no text;
begin
 if auth.uid() is null or tid is null or role_name not in ('cfo','branch_manager','storekeeper','accountant') then raise exception 'forbidden'; end if;
 if p_lines is null or jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)=0 then raise exception 'purchase_return_lines_required'; end if;
 if p_request_key is not null then
  select * into existing from public.purchase_returns where tenant_id=tid and request_key=p_request_key;
  if found then return jsonb_build_object('ok',true,'duplicate',true,'return_id',existing.id,'return_no',existing.return_no,'total',existing.total); end if;
 end if;
 select * into o from public.purchase_orders where id=p_po and tenant_id=tid for update;
 if not found or o.status<>'received' then raise exception 'purchase_order_not_received'; end if;
 if o.supplier_id is null then raise exception 'purchase_supplier_required'; end if;
 select * into w from public.warehouses where id=o.warehouse_id and tenant_id=tid;
 if not found then raise exception 'purchase_warehouse_not_found'; end if;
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
  perform pg_advisory_xact_lock(hashtext(o.warehouse_id::text||':'||mov.product_id::text));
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
 values(tid,'supplier',o.supplier_id,'payment',total_amount,'إشعار خصم مرتجع مشتريات '||return_no,auth.uid());
 return jsonb_build_object('ok',true,'duplicate',false,'return_id',rid,'return_no',return_no,'total',total_amount,'journal_id',jid,'stock_reversed',true,'supplier_credit_note',true);
end $$;
revoke all on function public.nv_return_purchase(uuid,jsonb,text,uuid) from public;
grant execute on function public.nv_return_purchase(uuid,jsonb,text,uuid) to authenticated;