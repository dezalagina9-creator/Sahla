-- patch-59: expense vouchers with automatic double-entry posting
create table if not exists public.finance_expenses (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  branch_id uuid references public.branches(id) on delete set null,
  expense_no text not null,
  expense_date date not null,
  expense_account_id uuid not null,
  payment_account_id uuid not null,
  amount bigint not null check (amount>0),
  description text not null,
  receipt_url text,
  journal_id uuid,
  idempotency_key text,
  created_by uuid,
  created_at timestamptz not null default now(),
  unique(tenant_id,id),
  unique(tenant_id,expense_no),
  foreign key(tenant_id,expense_account_id) references public.finance_accounts(tenant_id,id) on delete restrict,
  foreign key(tenant_id,payment_account_id) references public.finance_accounts(tenant_id,id) on delete restrict,
  foreign key(tenant_id,journal_id) references public.finance_journals(tenant_id,id) on delete restrict
);
create unique index if not exists finance_expenses_idempotency_idx
  on public.finance_expenses(tenant_id,idempotency_key) where idempotency_key is not null;
create index if not exists finance_expenses_tenant_date_idx
  on public.finance_expenses(tenant_id,expense_date desc,branch_id);
alter table public.finance_expenses enable row level security;
revoke all on public.finance_expenses from anon,authenticated;
grant select on public.finance_expenses to authenticated;
drop policy if exists finance_expenses_read on public.finance_expenses;
create policy finance_expenses_read on public.finance_expenses
for select to authenticated
using (
  tenant_id=public.cx_my_tenant()
  and public.cx_my_role() in ('cfo','accountant','branch_manager')
  and (branch_id is null or public.cx_can_branch(branch_id))
);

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
     or length(trim(coalesce(p_description,''))) not between 2 and 500 then raise exception 'bad_expense'; end if;
  if p_branch_id is not null and not public.cx_can_branch(p_branch_id) then raise exception 'bad_branch'; end if;
  if p_idempotency_key is not null then
    select id,journal_id,expense_no into expense_id,journal_id,expense_no
    from public.finance_expenses where tenant_id=tid and idempotency_key=p_idempotency_key;
    if found then return jsonb_build_object('ok',true,'duplicate',true,'id',expense_id,'journal_id',journal_id,'expense_no',expense_no); end if;
  end if;
  select * into exp from public.finance_accounts
  where id=p_expense_account_id and tenant_id=tid and account_type='expense' and not is_group and is_active and allow_manual_entry;
  if not found then raise exception 'bad_expense_account'; end if;
  select * into pay from public.finance_accounts
  where id=p_payment_account_id and tenant_id=tid and account_type='asset' and normal_balance='debit' and not is_group and is_active and allow_manual_entry;
  if not found then raise exception 'bad_payment_account'; end if;
  perform pg_advisory_xact_lock(hashtext(tid::text||':expense:'||coalesce(p_idempotency_key,gen_random_uuid()::text)));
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
revoke all on function public.finance_record_expense(date,uuid,uuid,uuid,bigint,text,text,text) from public,anon;
grant execute on function public.finance_record_expense(date,uuid,uuid,uuid,bigint,text,text,text) to authenticated;
