-- patch-63: cash and bank transfer vouchers with automatic balanced ledger entries
create table if not exists public.finance_cash_transfers (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  branch_id uuid references public.branches(id) on delete set null,
  transfer_no text not null,
  transfer_date date not null,
  from_account_id uuid not null,
  to_account_id uuid not null,
  amount bigint not null check(amount>0),
  description text not null,
  journal_id uuid,
  idempotency_key text,
  created_by uuid,
  created_at timestamptz not null default now(),
  unique(tenant_id,id),
  unique(tenant_id,transfer_no),
  check(from_account_id<>to_account_id),
  foreign key(tenant_id,from_account_id) references public.finance_accounts(tenant_id,id) on delete restrict,
  foreign key(tenant_id,to_account_id) references public.finance_accounts(tenant_id,id) on delete restrict,
  foreign key(tenant_id,journal_id) references public.finance_journals(tenant_id,id) on delete restrict
);
create unique index if not exists finance_cash_transfers_idempotency_idx
  on public.finance_cash_transfers(tenant_id,idempotency_key) where idempotency_key is not null;
create index if not exists finance_cash_transfers_date_idx
  on public.finance_cash_transfers(tenant_id,transfer_date desc,branch_id);
alter table public.finance_cash_transfers enable row level security;
revoke all on public.finance_cash_transfers from anon,authenticated;
grant select on public.finance_cash_transfers to authenticated;
drop policy if exists finance_cash_transfers_read on public.finance_cash_transfers;
create policy finance_cash_transfers_read on public.finance_cash_transfers
for select to authenticated
using (tenant_id=public.cx_my_tenant() and public.cx_my_role() in ('cfo','accountant','branch_manager')
  and (branch_id is null or public.cx_can_branch(branch_id)));

create or replace function public.finance_record_transfer(
  p_transfer_date date,p_branch_id uuid,p_from_account_id uuid,p_to_account_id uuid,
  p_amount bigint,p_description text,p_idempotency_key text default null
) returns jsonb language plpgsql security definer set search_path=public as $$
declare
  tid uuid:=public.cx_my_tenant(); role_name text:=public.cx_my_role();
  cash_bank_parent uuid; from_acc public.finance_accounts; to_acc public.finance_accounts;
  transfer_id uuid; journal_id uuid; seq bigint; transfer_no text;
begin
  if auth.uid() is null or tid is null or role_name not in ('cfo','accountant') then raise exception 'forbidden'; end if;
  if p_transfer_date is null or p_transfer_date>current_date+interval '1 day' or p_amount is null or p_amount<=0
     or length(trim(coalesce(p_description,''))) not between 2 and 300 or p_from_account_id=p_to_account_id then raise exception 'bad_transfer'; end if;
  if p_branch_id is not null and not public.cx_can_branch(p_branch_id) then raise exception 'bad_branch'; end if;
  perform public.finance_seed_chart_for_tenant(tid);
  if p_idempotency_key is not null then
    perform pg_advisory_xact_lock(hashtext(tid::text||':transfer:'||p_idempotency_key));
    select t.id,t.journal_id,t.transfer_no into transfer_id,journal_id,transfer_no
    from public.finance_cash_transfers t where t.tenant_id=tid and t.idempotency_key=p_idempotency_key;
    if found then return jsonb_build_object('ok',true,'duplicate',true,'id',transfer_id,'journal_id',journal_id,'transfer_no',transfer_no); end if;
  end if;
  select id into cash_bank_parent from public.finance_accounts where tenant_id=tid and code='1100' and is_group;
  select * into from_acc from public.finance_accounts
  where id=p_from_account_id and tenant_id=tid and account_type='asset' and normal_balance='debit' and not is_group and is_active and allow_manual_entry
    and (code in ('1110','1120') or parent_id=cash_bank_parent);
  if not found then raise exception 'bad_from_account'; end if;
  select * into to_acc from public.finance_accounts
  where id=p_to_account_id and tenant_id=tid and account_type='asset' and normal_balance='debit' and not is_group and is_active and allow_manual_entry
    and (code in ('1110','1120') or parent_id=cash_bank_parent);
  if not found then raise exception 'bad_to_account'; end if;
  insert into public.tenant_counters(tenant_id,name,value) values(tid,'finance_transfer',1)
    on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
  transfer_id:=gen_random_uuid(); transfer_no:='TRF-'||lpad(seq::text,7,'0'); journal_id:=gen_random_uuid();
  insert into public.finance_journals(id,tenant_id,branch_id,entry_no,entry_date,description,source_type,source_id,idempotency_key,status,total_debit,total_credit,created_by,posted_by,posted_at)
  values(journal_id,tid,p_branch_id,transfer_no,p_transfer_date,trim(p_description),'cash_transfer',transfer_id,'cash-transfer:'||transfer_id::text,'posted',p_amount,p_amount,auth.uid(),auth.uid(),now());
  insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
  values(tid,journal_id,p_to_account_id,p_amount,0,'إلى حساب: '||to_acc.name);
  insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
  values(tid,journal_id,p_from_account_id,0,p_amount,'من حساب: '||from_acc.name);
  insert into public.finance_cash_transfers(id,tenant_id,branch_id,transfer_no,transfer_date,from_account_id,to_account_id,amount,description,journal_id,idempotency_key,created_by)
  values(transfer_id,tid,p_branch_id,transfer_no,p_transfer_date,p_from_account_id,p_to_account_id,p_amount,trim(p_description),journal_id,p_idempotency_key,auth.uid());
  return jsonb_build_object('ok',true,'duplicate',false,'id',transfer_id,'journal_id',journal_id,'transfer_no',transfer_no);
end $$;
revoke all on function public.finance_record_transfer(date,uuid,uuid,uuid,bigint,text,text) from public,anon;
grant execute on function public.finance_record_transfer(date,uuid,uuid,uuid,bigint,text,text) to authenticated;
