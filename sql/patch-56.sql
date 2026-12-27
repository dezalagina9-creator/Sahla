-- patch-56: automatically post received purchase orders to inventory and supplier/cash ledger
create or replace function public.finance_post_purchase_internal(p_po uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare
  o public.purchase_orders; existing public.finance_journals;
  tid uuid; wh_branch uuid; inventory_id uuid; cash_id uuid; bank_id uuid; payable_id uuid;
  counter bigint; jid uuid; entry_no text; payment_account uuid; total_amount bigint;
begin
  select * into o from public.purchase_orders where id=p_po for update;
  if not found then raise exception 'purchase_order_not_found'; end if;
  if o.status<>'received' then raise exception 'purchase_not_received'; end if;
  tid:=o.tenant_id;
  perform pg_advisory_xact_lock(hashtext('finance-purchase:'||p_po::text));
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
  insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
  values(tid,jid,payment_account,0,total_amount,case when o.pay_kind='credit' then 'مستحق للمورد' else 'سداد قيمة المشتريات' end);
  return jsonb_build_object('ok',true,'duplicate',false,'journal_id',jid,'entry_no',entry_no,'total',total_amount);
end $$;

create or replace function public.nv_receive_po(p_po uuid)
returns text language plpgsql security definer set search_path=public as $$
declare o purchase_orders; l record; w warehouses; v_total bigint:=0; v_old numeric; v_new numeric;
begin
  select * into o from purchase_orders where id=p_po and tenant_id=cx_my_tenant() for update;
  if not found then raise exception 'أمر الشراء غير موجود'; end if;
  if cx_my_role() not in ('cfo','branch_manager','storekeeper','accountant') then raise exception 'لا توجد صلاحية'; end if;
  if o.status='received' then
    perform public.finance_post_purchase_internal(p_po);
    return 'already';
  end if;
  select * into w from warehouses where id=o.warehouse_id and tenant_id=o.tenant_id;
  if not found then raise exception 'المخزن غير موجود'; end if;
  for l in select * from purchase_lines where po_id=p_po and tenant_id=o.tenant_id loop
    if l.qty<=0 or l.unit_cost<0 then raise exception 'بيانات صنف غير صحيحة'; end if;
    perform pg_advisory_xact_lock(hashtext(o.warehouse_id::text||':'||l.product_id::text));
    select coalesce(sum(qty),0) into v_old from stock_movements where tenant_id=o.tenant_id and warehouse_id=o.warehouse_id and product_id=l.product_id;
    select coalesce(cost,0) into v_new from products where id=l.product_id and tenant_id=o.tenant_id;
    insert into stock_movements(tenant_id,warehouse_id,product_id,qty,kind,reason,created_by)
    values(o.tenant_id,o.warehouse_id,l.product_id,l.qty,'purchase','PO '||p_po::text,auth.uid());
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
revoke all on function public.finance_post_purchase_internal(uuid) from public,anon,authenticated;
