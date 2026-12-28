-- patch-104 isolated regression test. Run only on a disposable Supabase development branch.
-- All fixtures are rolled back. Never run against production.
begin;
do $$
declare
  tid uuid:=gen_random_uuid(); bid uuid; cust uuid; order_sale uuid; order_refund uuid;
  invoice_id uuid:=gen_random_uuid(); refund_id uuid:=gen_random_uuid();
  pre_journal uuid; invoice_journal uuid; refund_journal uuid; result jsonb;
  bank_id uuid; advance_id uuid; d bigint; c bigint; test_user uuid;
begin
  select id into test_user from auth.users order by created_at limit 1;
  if test_user is null then raise exception 'TEST FAILED: requires one existing auth user for created_by foreign key'; end if;
  insert into public.tenants(id,name,business_type) values(tid,'TEST ONLY - prepayment','retail');
  insert into public.branches(tenant_id,name) values(tid,'TEST ONLY') returning id into bid;
  insert into public.store_customers(tenant_id,phone,name,pin_hash)
    values(tid,'0000000000','TEST ONLY','not-a-real-password-hash') returning id into cust;

  insert into public.store_orders(tenant_id,branch_id,order_no,customer_id,customer_name,phone,fulfillment,subtotal,total,payment_status,payment_method,pay_ref)
    values(tid,bid,910001,cust,'TEST ONLY','0000000000','delivery',1000,1000,'unpaid','paymob','TEST-PAYMENT-REF')
    returning id into order_sale;
  update public.store_orders set payment_status='paid' where id=order_sale;

  select id into pre_journal from public.finance_journals
    where tenant_id=tid and source_type='store_prepayment' and source_id=order_sale and status='posted';
  if pre_journal is null then raise exception 'TEST FAILED: prepayment journal not created by paid transition'; end if;
  select sum(debit),sum(credit) into d,c from public.finance_journal_lines where journal_id=pre_journal;
  if d<>1000 or c<>1000 then raise exception 'TEST FAILED: prepayment journal unbalanced'; end if;

  result:=public.finance_post_store_prepayment_internal(order_sale);
  if coalesce((result->>'duplicate')::boolean,false) is not true then raise exception 'TEST FAILED: prepayment is not idempotent'; end if;

  update public.store_orders set status='delivered' where id=order_sale;
  insert into public.invoices(id,tenant_id,branch_id,invoice_no,is_return,subtotal,discount,tax,total,change_given,created_at,delivery_fee,channel,source_order_id)
    values(invoice_id,tid,bid,'TEST-PRE-104',false,1000,0,0,1000,0,now(),0,'store',order_sale);
  result:=public.finance_post_invoice_internal(invoice_id);
  select id into invoice_journal from public.finance_journals where tenant_id=tid and source_type='invoice' and source_id=invoice_id;
  select id into advance_id from public.finance_accounts where tenant_id=tid and code='2400';
  if invoice_journal is null or advance_id is null then raise exception 'TEST FAILED: invoice or customer advances account missing'; end if;
  if not exists(select 1 from public.finance_journal_lines where journal_id=invoice_journal and account_id=advance_id and debit=1000 and credit=0)
    then raise exception 'TEST FAILED: invoice did not consume the advance'; end if;
  select sum(debit),sum(credit) into d,c from public.finance_journal_lines where journal_id=invoice_journal;
  if d<>1000 or c<>1000 then raise exception 'TEST FAILED: invoice journal unbalanced'; end if;

  insert into public.store_orders(tenant_id,branch_id,order_no,customer_id,customer_name,phone,fulfillment,subtotal,total,payment_status,payment_method,pay_ref)
    values(tid,bid,910002,cust,'TEST ONLY','0000000000','delivery',750,750,'unpaid','manual_transfer','TEST-TRANSFER-REF')
    returning id into order_refund;
  update public.store_orders set payment_status='paid' where id=order_refund;
  insert into public.store_pre_delivery_refunds(tenant_id,order_id,payment_method,payment_reference,refund_reference,refund_amount,created_by)
    values(tid,order_refund,'manual_transfer','TEST-TRANSFER-REF','TEST-REFUND-REF',750,test_user)
    returning id into refund_id;
  update public.store_orders set status='cancelled',payment_status='refunded',refunded_amount=750 where id=order_refund;
  result:=public.finance_post_store_prepayment_refund_internal(order_refund,refund_id);
  if coalesce((result->>'ok')::boolean,false) is not true then raise exception 'TEST FAILED: refund journal not posted'; end if;
  select id into refund_journal from public.finance_journals where tenant_id=tid and source_type='store_prepayment_refund' and source_id=order_refund;
  select id into bank_id from public.finance_accounts where tenant_id=tid and code='1120';
  select id into advance_id from public.finance_accounts where tenant_id=tid and code='2400';
  if not exists(select 1 from public.finance_journal_lines where journal_id=refund_journal and account_id=advance_id and debit=750 and credit=0)
    or not exists(select 1 from public.finance_journal_lines where journal_id=refund_journal and account_id=bank_id and debit=0 and credit=750)
    then raise exception 'TEST FAILED: refund debit/credit sides incorrect'; end if;
  result:=public.finance_post_store_prepayment_refund_internal(order_refund,refund_id);
  if coalesce((result->>'duplicate')::boolean,false) is not true then raise exception 'TEST FAILED: refund is not idempotent'; end if;

  if exists(select 1 from public.finance_journals where tenant_id=tid and total_debit<>total_credit) then
    raise exception 'TEST FAILED: unbalanced journal header detected';
  end if;
  raise notice 'PASS: prepayment receipt, invoice application, pre-delivery refund, balance and idempotency';
end $$;
rollback;
