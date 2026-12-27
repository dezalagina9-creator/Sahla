-- patch-66: post customer and supplier opening balances to the general ledger once
create or replace function public.finance_post_opening_balances()
returns jsonb language plpgsql security definer set search_path=public as $$
declare
  tid uuid:=public.cx_my_tenant(); role_name text:=public.cx_my_role();
  existing public.finance_journals; ar_id uuid; ap_id uuid; equity_id uuid;
  customer_debit bigint; customer_credit bigint; supplier_credit bigint; supplier_debit bigint;
  total_amount bigint; seq bigint; jid uuid; entry_no text;
begin
  if auth.uid() is null or tid is null or role_name not in ('cfo','accountant') then raise exception 'forbidden'; end if;
  perform public.finance_seed_chart_for_tenant(tid);
  perform pg_advisory_xact_lock(hashtext('finance-opening:'||tid::text));
  select * into existing from public.finance_journals where tenant_id=tid and source_type='opening_balance' and source_id=tid;
  if found then return jsonb_build_object('ok',true,'duplicate',true,'journal_id',existing.id,'entry_no',existing.entry_no); end if;
  select id into ar_id from public.finance_accounts where tenant_id=tid and code='1200';
  select id into ap_id from public.finance_accounts where tenant_id=tid and code='2100';
  select id into equity_id from public.finance_accounts where tenant_id=tid and code='3200';
  select coalesce(sum(greatest(opening_balance,0)),0)::bigint,coalesce(sum(greatest(-opening_balance,0)),0)::bigint
    into customer_debit,customer_credit from public.customers where tenant_id=tid;
  select coalesce(sum(greatest(opening_balance,0)),0)::bigint,coalesce(sum(greatest(-opening_balance,0)),0)::bigint
    into supplier_credit,supplier_debit from public.suppliers where tenant_id=tid;
  total_amount:=customer_debit+customer_credit+supplier_credit+supplier_debit;
  if total_amount=0 then return jsonb_build_object('ok',true,'skipped',true,'reason','no_opening_balances'); end if;
  insert into public.tenant_counters(tenant_id,name,value) values(tid,'finance_auto_journal',1)
    on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
  jid:=gen_random_uuid(); entry_no:='OPEN-'||lpad(seq::text,7,'0');
  insert into public.finance_journals(id,tenant_id,branch_id,entry_no,entry_date,description,source_type,source_id,idempotency_key,status,total_debit,total_credit,created_by,posted_by,posted_at)
  values(jid,tid,null,entry_no,current_date,'ترحيل الأرصدة الافتتاحية للعملاء والموردين','opening_balance',tid,'opening-balance:'||tid::text,'posted',total_amount,total_amount,auth.uid(),auth.uid(),now());
  if customer_debit>0 then insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description) values(tid,jid,ar_id,customer_debit,0,'أرصدة مدينة افتتاحية للعملاء'); end if;
  if customer_credit>0 then insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description) values(tid,jid,ar_id,0,customer_credit,'أرصدة دائنة افتتاحية للعملاء'); end if;
  if supplier_debit>0 then insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description) values(tid,jid,ap_id,supplier_debit,0,'أرصدة مدينة افتتاحية للموردين'); end if;
  if supplier_credit>0 then insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description) values(tid,jid,ap_id,0,supplier_credit,'أرصدة دائنة افتتاحية للموردين'); end if;
  if customer_credit+supplier_credit>0 then insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description) values(tid,jid,equity_id,customer_credit+supplier_credit,0,'مقابل الأرصدة الافتتاحية الدائنة'); end if;
  if customer_debit+supplier_debit>0 then insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description) values(tid,jid,equity_id,0,customer_debit+supplier_debit,'مقابل الأرصدة الافتتاحية المدينة'); end if;
  return jsonb_build_object('ok',true,'duplicate',false,'journal_id',jid,'entry_no',entry_no,'total',total_amount);
end $$;
revoke all on function public.finance_post_opening_balances() from public,anon;
grant execute on function public.finance_post_opening_balances() to authenticated;
