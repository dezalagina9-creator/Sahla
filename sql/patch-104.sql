-- patch-104: double-entry customer prepayments and pre-delivery refunds for public store orders
-- Additive, idempotent. Apply and test on an isolated Supabase branch before production rollout.

do $$
declare definition text;
begin
  definition := pg_get_functiondef('public.finance_seed_chart_for_tenant(uuid)'::regprocedure);
  if position('''2000'',''2400'',''دفعات العملاء المقدمة'',''Customer advances'',''liability'',''credit'',false,true' in definition)=0 then
    if position('''2000'',''2300'',''رواتب مستحقة'',''Payroll payable'',''liability'',''credit'',false,true' in definition)=0 then
      raise exception 'chart seed anchor missing; refusing unsafe replacement';
    end if;
    definition := replace(
      definition,
      '(''2000'',''2300'',''رواتب مستحقة'',''Payroll payable'',''liability'',''credit'',false,true)',
      '(''2000'',''2300'',''رواتب مستحقة'',''Payroll payable'',''liability'',''credit'',false,true),
    (''2000'',''2400'',''دفعات العملاء المقدمة'',''Customer advances'',''liability'',''credit'',false,true)'
    );
    execute definition;
  end if;
end $$;

create or replace function public.finance_post_store_prepayment_internal(p_order uuid)
returns jsonb
language plpgsql security definer set search_path=public as $$
declare
  o public.store_orders;
  existing public.finance_journals;
  bank_id uuid;
  advances_id uuid;
  seq bigint;
  jid uuid;
  entry_no text;
begin
  select * into o from public.store_orders where id=p_order for update;
  if not found then raise exception 'store_order_not_found'; end if;
  if o.payment_status <> 'paid' then raise exception 'store_order_not_paid'; end if;
  if lower(coalesce(o.payment_method,'')) not in ('paymob','kashier','manual_transfer','instapay','wallet','bank','bank_transfer') then
    return jsonb_build_object('ok',true,'skipped',true,'reason','not_a_prepaid_payment_method');
  end if;
  if o.total is null or o.total<=0 then raise exception 'invalid_prepayment_amount'; end if;

  perform pg_advisory_xact_lock(hashtext('store-prepayment:'||o.id::text));
  select * into existing from public.finance_journals
   where tenant_id=o.tenant_id and source_type='store_prepayment' and source_id=o.id;
  if found then
    return jsonb_build_object('ok',true,'duplicate',true,'journal_id',existing.id,'entry_no',existing.entry_no);
  end if;

  perform public.finance_seed_chart_for_tenant(o.tenant_id);
  select id into bank_id from public.finance_accounts where tenant_id=o.tenant_id and code='1120' and not is_group and is_active;
  select id into advances_id from public.finance_accounts where tenant_id=o.tenant_id and code='2400' and not is_group and is_active;
  if bank_id is null or advances_id is null then raise exception 'prepayment_chart_incomplete'; end if;

  insert into public.tenant_counters(tenant_id,name,value) values(o.tenant_id,'finance_auto_journal',1)
    on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
  jid:=gen_random_uuid();
  entry_no:='PRE-'||lpad(seq::text,7,'0');
  insert into public.finance_journals(
    id,tenant_id,branch_id,entry_no,entry_date,description,source_type,source_id,idempotency_key,
    status,total_debit,total_credit,created_by,posted_by,posted_at
  ) values (
    jid,o.tenant_id,o.branch_id,entry_no,o.created_at::date,'تحصيل دفعة مقدمة لطلب المتجر '||o.order_no,
    'store_prepayment',o.id,'store-prepayment:'||o.id::text,'posted',o.total,o.total,null,null,now()
  );
  insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
    values(o.tenant_id,jid,bank_id,o.total,0,'تحصيل فعلي عبر بوابة/تحويل التاجر');
  insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
    values(o.tenant_id,jid,advances_id,0,o.total,'التزام دفعة عميل مقدمة حتى التسليم');
  return jsonb_build_object('ok',true,'duplicate',false,'journal_id',jid,'entry_no',entry_no,'amount',o.total);
end $$;

create or replace function public.finance_post_store_prepayment_refund_internal(p_order uuid,p_refund uuid)
returns jsonb
language plpgsql security definer set search_path=public as $$
declare
  o public.store_orders;
  r public.store_pre_delivery_refunds;
  existing public.finance_journals;
  prepayment public.finance_journals;
  bank_id uuid;
  advances_id uuid;
  seq bigint;
  jid uuid;
  entry_no text;
begin
  select * into o from public.store_orders where id=p_order for update;
  if not found then raise exception 'store_order_not_found'; end if;
  select * into r from public.store_pre_delivery_refunds where id=p_refund and order_id=o.id and tenant_id=o.tenant_id;
  if not found then raise exception 'pre_delivery_refund_not_found'; end if;
  if o.status<>'cancelled' or o.payment_status<>'refunded' or r.refund_amount<>o.total then
    raise exception 'pre_delivery_refund_state_mismatch';
  end if;

  perform pg_advisory_xact_lock(hashtext('store-prepayment-refund:'||o.id::text));
  select * into existing from public.finance_journals
   where tenant_id=o.tenant_id and source_type='store_prepayment_refund' and source_id=o.id;
  if found then
    return jsonb_build_object('ok',true,'duplicate',true,'journal_id',existing.id,'entry_no',existing.entry_no);
  end if;

  select * into prepayment from public.finance_journals
   where tenant_id=o.tenant_id and source_type='store_prepayment' and source_id=o.id and status='posted';
  if not found then raise exception 'prepayment_journal_missing_manual_reconciliation_required'; end if;
  select l.account_id into bank_id
   from public.finance_journal_lines l
   where l.tenant_id=o.tenant_id and l.journal_id=prepayment.id and l.debit=r.refund_amount and l.credit=0
   limit 1;
  select id into advances_id from public.finance_accounts
   where tenant_id=o.tenant_id and code='2400' and not is_group and is_active;
  if bank_id is null or advances_id is null then raise exception 'refund_chart_incomplete'; end if;

  insert into public.tenant_counters(tenant_id,name,value) values(o.tenant_id,'finance_auto_journal',1)
    on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
  jid:=gen_random_uuid();
  entry_no:='PRF-'||lpad(seq::text,7,'0');
  insert into public.finance_journals(
    id,tenant_id,branch_id,entry_no,entry_date,description,source_type,source_id,idempotency_key,
    status,total_debit,total_credit,created_by,posted_by,posted_at
  ) values (
    jid,o.tenant_id,o.branch_id,entry_no,current_date,'رد دفعة مقدمة لطلب المتجر '||o.order_no,
    'store_prepayment_refund',o.id,'store-prepayment-refund:'||o.id::text,'posted',r.refund_amount,r.refund_amount,null,null,now()
  );
  insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
    values(o.tenant_id,jid,advances_id,r.refund_amount,0,'إقفال التزام الدفعة المقدمة عند الاسترداد');
  insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
    values(o.tenant_id,jid,bank_id,0,r.refund_amount,'رد فعلي للعميل إلى وسيلة الدفع الأصلية');
  return jsonb_build_object('ok',true,'duplicate',false,'journal_id',jid,'entry_no',entry_no,'amount',r.refund_amount);
end $$;

create or replace function public.finance_store_order_payment_journal_trigger()
returns trigger language plpgsql security definer set search_path=public as $$
begin
  if new.payment_status='paid' and lower(coalesce(new.payment_method,'')) in
    ('paymob','kashier','manual_transfer','instapay','wallet','bank','bank_transfer') then
    if tg_op='INSERT' then
      perform public.finance_post_store_prepayment_internal(new.id);
    elsif old.payment_status is distinct from new.payment_status or old.payment_method is distinct from new.payment_method then
      perform public.finance_post_store_prepayment_internal(new.id);
    end if;
  end if;
  return new;
end $$;

drop trigger if exists store_order_prepayment_journal on public.store_orders;
create trigger store_order_prepayment_journal
after insert or update of payment_status,payment_method on public.store_orders
for each row execute function public.finance_store_order_payment_journal_trigger();

create or replace function public.finance_post_invoice_internal(p_invoice_id uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare
  inv public.invoices; existing public.finance_journals; pay record;
  tid uuid; cash_id uuid; bank_id uuid; ar_id uuid; sales_id uuid; tax_id uuid;
  delivery_id uuid; returns_id uuid; cogs_id uuid; inventory_id uuid; advances_id uuid;
  lines jsonb:='[]'::jsonb; amt bigint; cash_change bigint; paid_total bigint:=0;
  revenue_amt bigint; tax_amt bigint; delivery_amt bigint; cost_amt bigint;
  total_d bigint:=0; total_c bigint:=0; due_amt bigint; seq bigint; jid uuid;
  store_method text; store_paid text; account_id uuid; entry_no text;
  has_prepayment boolean:=false;
begin
  select * into inv from public.invoices where id=p_invoice_id for update;
  if not found then raise exception 'invoice_not_found'; end if;
  tid:=inv.tenant_id;
  perform pg_advisory_xact_lock(hashtext('finance-invoice:'||p_invoice_id::text));
  select * into existing from public.finance_journals where tenant_id=tid and source_type='invoice' and source_id=p_invoice_id;
  if found then return jsonb_build_object('ok',true,'duplicate',true,'journal_id',existing.id,'entry_no',existing.entry_no); end if;
  perform public.finance_seed_chart_for_tenant(tid);
  select id into cash_id from public.finance_accounts where tenant_id=tid and code='1110';
  select id into bank_id from public.finance_accounts where tenant_id=tid and code='1120';
  select id into ar_id from public.finance_accounts where tenant_id=tid and code='1200';
  select id into sales_id from public.finance_accounts where tenant_id=tid and code='4100';
  select id into tax_id from public.finance_accounts where tenant_id=tid and code='2200';
  select id into delivery_id from public.finance_accounts where tenant_id=tid and code='4300';
  select id into returns_id from public.finance_accounts where tenant_id=tid and code='4900';
  select id into cogs_id from public.finance_accounts where tenant_id=tid and code='5100';
  select id into inventory_id from public.finance_accounts where tenant_id=tid and code='1300';
  select id into advances_id from public.finance_accounts where tenant_id=tid and code='2400';
  if cash_id is null or bank_id is null or ar_id is null or sales_id is null or tax_id is null or delivery_id is null or returns_id is null or cogs_id is null or inventory_id is null then
    raise exception 'account_chart_incomplete';
  end if;

  tax_amt:=coalesce(inv.tax,0); delivery_amt:=coalesce(inv.delivery_fee,0);
  revenue_amt:=coalesce(inv.total,0)-tax_amt-delivery_amt;
  if revenue_amt<0 then raise exception 'invoice_totals_invalid'; end if;
  select coalesce(sum(coalesce(ii.cost,0)*ii.qty),0)::bigint into cost_amt
  from public.invoice_items ii where ii.invoice_id=inv.id and ii.tenant_id=tid;
  cash_change:=coalesce(inv.change_given,0);

  if inv.channel='store' then
    select so.payment_method,so.payment_status into store_method,store_paid
    from public.store_orders so where so.id=inv.source_order_id and so.tenant_id=tid;
    if found and store_paid='paid' then
      select exists(select 1 from public.finance_journals j
        where j.tenant_id=tid and j.source_type='store_prepayment' and j.source_id=inv.source_order_id and j.status='posted')
        into has_prepayment;
      if inv.is_return then
        account_id:=case when lower(coalesce(store_method,'')) in ('cash','cod','cash_on_delivery') then cash_id else bank_id end;
        lines:=lines||jsonb_build_array(jsonb_build_object('account_id',account_id,'debit',0,'credit',inv.total,'description','رد قيمة مرتجع إلى وسيلة التحصيل'));
      elsif has_prepayment then
        if advances_id is null then raise exception 'customer_advances_account_missing'; end if;
        account_id:=advances_id;
        lines:=lines||jsonb_build_array(jsonb_build_object('account_id',account_id,'debit',inv.total,'credit',0,'description','تسوية الدفعة المقدمة مع فاتورة البيع'));
      else
        account_id:=case when lower(coalesce(store_method,'')) in ('cash','cod','cash_on_delivery') then cash_id
                         when lower(coalesce(store_method,''))='credit' then ar_id else bank_id end;
        lines:=lines||jsonb_build_array(jsonb_build_object('account_id',account_id,'debit',inv.total,'credit',0,'description','تحصيل طلب المتجر'));
      end if;
      paid_total:=inv.total;
    end if;
  else
    for pay in
      select lower(method) as method,coalesce(sum(amount),0)::bigint as amount
      from public.payments where invoice_id=inv.id and tenant_id=tid group by lower(method)
    loop
      amt:=pay.amount;
      if pay.method='cash' then
        amt:=greatest(0,amt-cash_change);
        cash_change:=greatest(0,cash_change-pay.amount);
        account_id:=cash_id;
      elsif pay.method='credit' then account_id:=ar_id;
      else account_id:=bank_id;
      end if;
      if amt>0 then
        if inv.is_return then
          lines:=lines||jsonb_build_array(jsonb_build_object('account_id',account_id,'debit',0,'credit',amt,'description','وسيلة رد المبلغ: '||pay.method));
        else
          lines:=lines||jsonb_build_array(jsonb_build_object('account_id',account_id,'debit',amt,'credit',0,'description','وسيلة تحصيل: '||pay.method));
        end if;
        paid_total:=paid_total+amt;
      end if;
    end loop;
  end if;

  due_amt:=coalesce(inv.total,0)-paid_total;
  if due_amt>0 then
    if inv.is_return then
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',ar_id,'debit',0,'credit',due_amt,'description','تسوية مرتجع على حساب العميل'));
    else
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',ar_id,'debit',due_amt,'credit',0,'description','مستحق على العميل'));
    end if;
  elsif due_amt<0 then raise exception 'invoice_payment_exceeds_total'; end if;
  if revenue_amt>0 then
    if inv.is_return then
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',returns_id,'debit',revenue_amt,'credit',0,'description','مردودات المبيعات'));
    else
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',sales_id,'debit',0,'credit',revenue_amt,'description','إيرادات المبيعات'));
    end if;
  end if;
  if tax_amt>0 then
    if inv.is_return then
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',tax_id,'debit',tax_amt,'credit',0,'description','تخفيض ضريبة المرتجع'));
    else
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',tax_id,'debit',0,'credit',tax_amt,'description','ضريبة المبيعات'));
    end if;
  end if;
  if delivery_amt>0 then
    if inv.is_return then
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',delivery_id,'debit',delivery_amt,'credit',0,'description','عكس إيراد التوصيل'));
    else
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',delivery_id,'debit',0,'credit',delivery_amt,'description','إيراد التوصيل'));
    end if;
  end if;
  if cost_amt>0 then
    if inv.is_return then
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',inventory_id,'debit',cost_amt,'credit',0,'description','إعادة تكلفة مخزون المرتجع'));
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',cogs_id,'debit',0,'credit',cost_amt,'description','عكس تكلفة البضاعة المباعة'));
    else
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',cogs_id,'debit',cost_amt,'credit',0,'description','تكلفة البضاعة المباعة'));
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',inventory_id,'debit',0,'credit',cost_amt,'description','تخفيض المخزون بالتكلفة'));
    end if;
  end if;

  select coalesce(sum((x->>'debit')::bigint),0),coalesce(sum((x->>'credit')::bigint),0)
  into total_d,total_c from jsonb_array_elements(lines) x;
  if total_d=0 and total_c=0 then return jsonb_build_object('ok',true,'skipped',true,'reason','zero_value_invoice'); end if;
  if total_d<>total_c then raise exception 'invoice_journal_not_balanced'; end if;
  insert into public.tenant_counters(tenant_id,name,value) values(tid,'finance_auto_journal',1)
    on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
  jid:=gen_random_uuid(); entry_no:='AUTO-'||lpad(seq::text,7,'0');
  insert into public.finance_journals(id,tenant_id,branch_id,entry_no,entry_date,description,source_type,source_id,idempotency_key,status,total_debit,total_credit,created_by,posted_by,posted_at)
  values(jid,tid,inv.branch_id,entry_no,inv.created_at::date,'ترحيل تلقائي للفاتورة '||inv.invoice_no,'invoice',inv.id,'invoice:'||inv.id::text,'posted',total_d,total_c,inv.created_by,inv.created_by,now());
  for pay in select * from jsonb_array_elements(lines) loop
    insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
    values(tid,jid,(pay.value->>'account_id')::uuid,coalesce((pay.value->>'debit')::bigint,0),coalesce((pay.value->>'credit')::bigint,0),nullif(pay.value->>'description',''));
  end loop;
  return jsonb_build_object('ok',true,'duplicate',false,'journal_id',jid,'entry_no',entry_no,'total_debit',total_d,'total_credit',total_c);
end $$;

create or replace function public.store_refund_cancel_pre_delivery(p_order uuid,p_reference text,p_note text default null)
returns jsonb language plpgsql security definer set search_path=public as $$
declare o public.store_orders; prior public.store_pre_delivery_refunds; refund_id uuid; ref text:=btrim(coalesce(p_reference,'')); accounting jsonb;
begin
 if auth.uid() is null or public.cx_my_role() not in ('cfo','branch_manager','cashier') then raise exception 'forbidden'; end if;
 if length(ref)<3 or length(ref)>160 then raise exception 'refund_reference_required'; end if;
 select * into o from public.store_orders where id=p_order and tenant_id=public.cx_my_tenant() for update;
 if not found then raise exception 'not_found'; end if;
 if o.branch_id is not null and public.cx_my_role()<>'cfo' and not public.cx_can_branch(o.branch_id) then raise exception 'forbidden_branch'; end if;
 select * into prior from public.store_pre_delivery_refunds where order_id=o.id;
 if found then return jsonb_build_object('ok',true,'duplicate',true,'refund_id',prior.id,'status',o.status,'payment_status',o.payment_status,'refund_amount',prior.refund_amount,'refund_reference',prior.refund_reference); end if;
 if o.status not in ('new','preparing','ready','out') then raise exception 'order_not_pre_delivery'; end if;
 if o.payment_status<>'paid' then raise exception 'order_payment_not_confirmed'; end if;
 if o.total is null or o.total<=0 then raise exception 'invalid_refund_amount'; end if;
 if o.invoice_id is not null or o.invoice_posting_status='posted' then raise exception 'invoice_already_posted_use_return_workflow'; end if;
 if exists(select 1 from public.merchant_settlements where store_order_id=o.id) then raise exception 'settlement_exists_manual_finance_review_required'; end if;
 if exists(select 1 from public.store_return_requests where order_id=o.id and status in ('requested','approved_pending_refund')) then raise exception 'return_workflow_already_open'; end if;
 insert into public.store_pre_delivery_refunds(tenant_id,order_id,payment_method,payment_reference,refund_reference,refund_amount,note,created_by)
 values(o.tenant_id,o.id,o.payment_method,o.pay_ref,ref,o.total,left(nullif(btrim(p_note),''),500),auth.uid()) returning id into refund_id;
 update public.store_orders set status='cancelled',payment_status='refunded',refunded_amount=o.total,delivery_qr_hash=null,delivery_qr_expires_at=null,updated_at=now() where id=o.id;
 update public.store_stock_reservations set status='released',updated_at=now() where order_id=o.id and status='reserved';
 accounting:=public.finance_post_store_prepayment_refund_internal(o.id,refund_id);
 return jsonb_build_object('ok',true,'duplicate',false,'refund_id',refund_id,'status','cancelled','payment_status','refunded','refund_amount',o.total,'refund_reference',ref,'accounting',accounting);
end $$;

revoke all on function public.finance_post_store_prepayment_internal(uuid) from public,anon,authenticated;
revoke all on function public.finance_post_store_prepayment_refund_internal(uuid,uuid) from public,anon,authenticated;
revoke all on function public.finance_store_order_payment_journal_trigger() from public,anon,authenticated;
revoke all on function public.finance_post_invoice_internal(uuid) from public,anon,authenticated;
revoke all on function public.store_refund_cancel_pre_delivery(uuid,text,text) from public,anon;
grant execute on function public.store_refund_cancel_pre_delivery(uuid,text,text) to authenticated;
