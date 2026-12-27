-- patch-61: qualify expense idempotency lookup columns to avoid PL/pgSQL variable ambiguity
create or replace function public.finance_record_expense(
  p_expense_date date,p_branch_id uuid,p_expense_account_id uuid,p_payment_account_id uuid,
  p_amount bigint,p_description text,p_receipt_url text default null,p_idempotency_key text default null
) returns jsonb language plpgsql security definer set search_path=public as $$
declare
  tid uuid:=public.cx_my_tenant(); role_name text:=public.cx_my_role();
  exp public.finance_accounts; pay public.finance_accounts;
  expense_id uuid; journal_id uuid; seq bigint; expense_no text;
begin
  if auth.uid() is null or tid is null or role_name not in ('cfo','accountant') then raise exception 'forbidden'; end if;
  if p_expense_date is null or p_expense_date>current_date+interval '1 day' or p_amount is null or p_amount<=0
     or length(trim(coalesce(p_description,''))) not between 2 and 500
     or length(coalesce(p_receipt_url,''))>2048 then raise exception 'bad_expense'; end if;
  if p_branch_id is not null and not public.cx_can_branch(p_branch_id) then raise exception 'bad_branch'; end if;
  perform public.finance_seed_chart_for_tenant(tid);
  if p_idempotency_key is not null then
    perform pg_advisory_xact_lock(hashtext(tid::text||':expense:'||p_idempotency_key));
    select fe.id,fe.journal_id,fe.expense_no into expense_id,journal_id,expense_no
    from public.finance_expenses fe where fe.tenant_id=tid and fe.idempotency_key=p_idempotency_key;
    if found then return jsonb_build_object('ok',true,'duplicate',true,'id',expense_id,'journal_id',journal_id,'expense_no',expense_no); end if;
  else
    perform pg_advisory_xact_lock(hashtext(tid::text||':expense:'||gen_random_uuid()::text));
  end if;
  select * into exp from public.finance_accounts
  where id=p_expense_account_id and tenant_id=tid and account_type='expense' and not is_group and is_active and allow_manual_entry;
  if not found then raise exception 'bad_expense_account'; end if;
  select * into pay from public.finance_accounts
  where id=p_payment_account_id and tenant_id=tid and account_type='asset' and normal_balance='debit' and not is_group and is_active and allow_manual_entry;
  if not found then raise exception 'bad_payment_account'; end if;
  insert into public.tenant_counters(tenant_id,name,value) values(tid,'finance_expense',1)
    on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
  expense_id:=gen_random_uuid(); expense_no:='EXP-'||lpad(seq::text,7,'0'); journal_id:=gen_random_uuid();
  insert into public.finance_journals(id,tenant_id,branch_id,entry_no,entry_date,description,source_type,source_id,idempotency_key,status,total_debit,total_credit,created_by,posted_by,posted_at)
  values(journal_id,tid,p_branch_id,expense_no,p_expense_date,trim(p_description),'expense',expense_id,'expense:'||expense_id::text,'posted',p_amount,p_amount,auth.uid(),auth.uid(),now());
  insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
  values(tid,journal_id,p_expense_account_id,p_amount,0,trim(p_description));
  insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
  values(tid,journal_id,p_payment_account_id,0,p_amount,trim(p_description));
  insert into public.finance_expenses(id,tenant_id,branch_id,expense_no,expense_date,expense_account_id,payment_account_id,amount,description,receipt_url,journal_id,idempotency_key,created_by)
  values(expense_id,tid,p_branch_id,expense_no,p_expense_date,p_expense_account_id,p_payment_account_id,p_amount,trim(p_description),nullif(trim(p_receipt_url),''),journal_id,p_idempotency_key,auth.uid());
  return jsonb_build_object('ok',true,'duplicate',false,'id',expense_id,'journal_id',journal_id,'expense_no',expense_no);
end $$;
