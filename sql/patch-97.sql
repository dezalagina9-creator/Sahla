-- patch-97: atomic partial supplier returns, stock availability locks, supplier subledger and double-entry
create or replace function public.nv_return_purchase(p_po uuid,p_lines jsonb,p_note text default null,p_request_key uuid default null)
returns jsonb language plpgsql security definer set search_path=public as $$
declare
 tid uuid:=public.cx_my_tenant(); role_name text:=public.cx_my_role(); o public.purchase_orders; w public.warehouses;
 pl public.purchase_lines; mov record; it jsonb; line_id uuid; q numeric; returned_qty numeric; line_total bigint;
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
  select coalesce(sum(rl.qty),0) into returned_qty from public.purchase_return_lines rl
   join public.purchase_returns rr on rr.id=rl.return_id
   where rl.purchase_line_id=pl.id and rl.tenant_id=tid and rr.status='posted';
  if returned_qty+q>pl.qty then raise exception 'purchase_return_exceeds_received_qty'; end if;
  line_total:=round(q*pl.unit_cost)::bigint;
  insert into public.purchase_return_lines(tenant_id,return_id,purchase_line_id,product_id,qty,unit_cost,line_total)
  values(tid,rid,pl.id,pl.product_id,q,pl.unit_cost,line_total);
  total_amount:=total_amount+line_total;
 end loop;
 if total_amount<=0 then raise exception 'purchase_return_total_must_be_positive'; end if;
 for mov in select distinct rl.product_id from public.purchase_return_lines rl where rl.return_id=rid and rl.tenant_id=tid order by rl.product_id loop
  perform pg_advisory_xact_lock(hashtext(o.warehouse_id::text||':'||mov.product_id::text));
 end loop;
 if exists (
  select 1 from (select product_id,sum(qty) qty from public.purchase_return_lines where return_id=rid and tenant_id=tid group by product_id) x
  where x.qty>(select coalesce(sum(sm.qty),0) from public.stock_movements sm
   where sm.tenant_id=tid and sm.warehouse_id=o.warehouse_id and sm.product_id=x.product_id)
 ) then raise exception 'purchase_return_exceeds_available_stock'; end if;
 update public.purchase_returns set total=total_amount where id=rid and tenant_id=tid;
 for mov in select rl.product_id,rl.qty from public.purchase_return_lines rl where rl.return_id=rid and rl.tenant_id=tid loop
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

create or replace function public.finance_post_purchase_internal(p_po uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare o public.purchase_orders; existing public.finance_journals; tid uuid; wh_branch uuid;
 inventory_id uuid; cash_id uuid; bank_id uuid; payable_id uuid; counter bigint; jid uuid; entry_no text;
 payment_account uuid; total_amount bigint;
begin
 select * into o from public.purchase_orders where id=p_po for update;
 if not found then raise exception 'purchase_order_not_found'; end if;
 if o.status<>'received' then raise exception 'purchase_not_received'; end if;
 if o.pay_kind='credit' and o.supplier_id is null then raise exception 'purchase_supplier_required'; end if;
 tid:=o.tenant_id; perform pg_advisory_xact_lock(hashtext('finance-purchase:'||p_po::text));
 select * into existing from public.finance_journals where tenant_id=tid and source_type='purchase' and source_id=p_po;
 if found then return jsonb_build_object('ok',true,'duplicate',true,'journal_id',existing.id,'entry_no',existing.entry_no); end if;
 perform public.finance_seed_chart_for_tenant(tid);
 select id into inventory_id from public.finance_accounts where tenant_id=tid and code='1300';
 select id into cash_id from public.finance_accounts where tenant_id=tid and code='1110';
 select id into bank_id from public.finance_accounts where tenant_id=tid and code='1120';
 select id into payable_id from public.finance_accounts where tenant_id=tid and code='2100';
 select branch_id into wh_branch from public.warehouses where id=o.warehouse_id and tenant_id=tid;
 total_amount:=coalesce(o.total,0);
 if total_amount<=0 then return jsonb_build_object('ok',true,'skipped',true,'reason','zero_value_purchase'); end if;
 if inventory_id is null or cash_id is null or bank_id is null or payable_id is null then raise exception 'account_chart_incomplete'; end if;
 payment_account:=case when o.pay_kind='credit' then payable_id when o.pay_kind='bank' then bank_id else cash_id end;
 insert into public.tenant_counters(tenant_id,name,value) values(tid,'finance_auto_journal',1)
 on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into counter;
 jid:=gen_random_uuid(); entry_no:='PUR-'||lpad(counter::text,7,'0');
 insert into public.finance_journals(id,tenant_id,branch_id,entry_no,entry_date,description,source_type,source_id,idempotency_key,status,total_debit,total_credit,created_by,posted_by,posted_at)
 values(jid,tid,wh_branch,entry_no,coalesce(o.received_at,o.created_at)::date,'ترحيل أمر شراء '||p_po::text,'purchase',p_po,'purchase:'||p_po::text,'posted',total_amount,total_amount,o.created_by,o.created_by,now());
 insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
 values(tid,jid,inventory_id,total_amount,0,'إضافة قيمة المشتريات إلى المخزون');
 insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description,party_kind,party_id)
 values(tid,jid,payment_account,0,total_amount,case when o.pay_kind='credit' then 'مستحق للمورد' else 'سداد قيمة المشتريات' end,
  case when o.pay_kind='credit' and o.supplier_id is not null then 'supplier' else null end,
  case when o.pay_kind='credit' then o.supplier_id else null end);
 return jsonb_build_object('ok',true,'duplicate',false,'journal_id',jid,'entry_no',entry_no,'total',total_amount);
end $$;

create or replace function public.nv_receive_po(p_po uuid) returns text
language plpgsql security definer set search_path=public as $$
declare o public.purchase_orders; l record; w public.warehouses; v_total bigint:=0; v_old numeric; v_new numeric;
begin
 select * into o from public.purchase_orders where id=p_po and tenant_id=public.cx_my_tenant() for update;
 if not found then raise exception 'أمر الشراء غير موجود'; end if;
 if public.cx_my_role() not in ('cfo','branch_manager','storekeeper','accountant') then raise exception 'لا توجد صلاحية'; end if;
 if o.pay_kind='credit' and o.supplier_id is null then raise exception 'purchase_supplier_required'; end if;
 if o.status='received' then
  select * into w from public.warehouses where id=o.warehouse_id and tenant_id=o.tenant_id;
  if not found then raise exception 'المخزن غير موجود'; end if;
  if w.branch_id is not null and not public.cx_can_branch(w.branch_id) then raise exception 'لا توجد صلاحية للفرع'; end if;
  perform public.finance_post_purchase_internal(p_po); return 'already';
 end if;
 select * into w from public.warehouses where id=o.warehouse_id and tenant_id=o.tenant_id;
 if not found then raise exception 'المخزن غير موجود'; end if;
 if w.branch_id is not null and not public.cx_can_branch(w.branch_id) then raise exception 'لا توجد صلاحية للفرع'; end if;
 for l in select * from public.purchase_lines where po_id=p_po and tenant_id=o.tenant_id loop
  if l.qty<=0 or l.unit_cost<0 then raise exception 'بيانات صنف غير صحيحة'; end if;
  perform pg_advisory_xact_lock(hashtext(o.warehouse_id::text||':'||l.product_id::text));
  select coalesce(sum(qty),0) into v_old from public.stock_movements where tenant_id=o.tenant_id and warehouse_id=o.warehouse_id and product_id=l.product_id;
  select coalesce(cost,0) into v_new from public.products where id=l.product_id and tenant_id=o.tenant_id;
  insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,created_by)
  values(gen_random_uuid(),o.tenant_id,o.warehouse_id,l.product_id,l.qty,'purchase','PO '||p_po::text,auth.uid());
  update public.products set cost=case when v_old+l.qty>0 then round((v_old*v_new+l.qty*l.unit_cost)/(v_old+l.qty))::bigint else l.unit_cost end
   where id=l.product_id and tenant_id=o.tenant_id;
  v_total:=v_total+round(l.qty*l.unit_cost)::bigint;
 end loop;
 if v_total<=0 then raise exception 'أمر الشراء فارغ'; end if;
 update public.purchase_orders set status='received',received_at=now(),total=v_total where id=p_po;
 insert into public.purchases(tenant_id,warehouse_id,supplier_id,total,created_by) values(o.tenant_id,o.warehouse_id,o.supplier_id,v_total,auth.uid());
 if o.pay_kind='credit' and o.supplier_id is not null then
  insert into public.party_ledger(tenant_id,party_kind,party_id,kind,delta,note)
  values(o.tenant_id,'supplier',o.supplier_id,'credit',v_total,'فاتورة مشتريات '||p_po::text);
 end if;
 perform public.finance_post_purchase_internal(p_po); return 'ok';
end $$;
