-- patch-49: double-entry accounting foundation, tenant-scoped chart of accounts and journal posting
create table if not exists public.finance_accounts (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  parent_id uuid,
  code text not null,
  name text not null,
  name_en text,
  account_type text not null check (account_type in ('asset','liability','equity','revenue','expense')),
  normal_balance text not null check (normal_balance in ('debit','credit')),
  is_group boolean not null default false,
  is_active boolean not null default true,
  allow_manual_entry boolean not null default true,
  created_at timestamptz not null default now(),
  unique (tenant_id, code),
  unique (tenant_id, id),
  foreign key (tenant_id, parent_id) references public.finance_accounts(tenant_id, id) on delete restrict
);
create index if not exists finance_accounts_parent_idx on public.finance_accounts(tenant_id,parent_id,code);

create table if not exists public.finance_journals (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  branch_id uuid references public.branches(id) on delete set null,
  entry_no text not null,
  entry_date date not null,
  description text not null,
  source_type text not null default 'manual',
  source_id uuid,
  idempotency_key text,
  status text not null default 'posted' check (status in ('draft','posted','reversed')),
  total_debit bigint not null default 0 check (total_debit >= 0),
  total_credit bigint not null default 0 check (total_credit >= 0),
  created_by uuid,
  posted_by uuid,
  created_at timestamptz not null default now(),
  posted_at timestamptz,
  unique (tenant_id,id),
  unique (tenant_id,entry_no)
);
create unique index if not exists finance_journals_idempotency_idx
  on public.finance_journals(tenant_id,idempotency_key) where idempotency_key is not null;
create unique index if not exists finance_journals_source_idx
  on public.finance_journals(tenant_id,source_type,source_id) where source_id is not null;
create index if not exists finance_journals_tenant_date_idx
  on public.finance_journals(tenant_id,entry_date desc,status);
create index if not exists finance_journals_branch_date_idx
  on public.finance_journals(tenant_id,branch_id,entry_date desc) where branch_id is not null;

create table if not exists public.finance_journal_lines (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  journal_id uuid not null,
  account_id uuid not null,
  debit bigint not null default 0 check (debit >= 0),
  credit bigint not null default 0 check (credit >= 0),
  description text,
  party_kind text check (party_kind in ('customer','supplier')),
  party_id uuid,
  created_at timestamptz not null default now(),
  check ((debit > 0 and credit = 0) or (credit > 0 and debit = 0)),
  foreign key (tenant_id,journal_id) references public.finance_journals(tenant_id,id) on delete cascade,
  foreign key (tenant_id,account_id) references public.finance_accounts(tenant_id,id) on delete restrict
);
create index if not exists finance_journal_lines_account_idx
  on public.finance_journal_lines(tenant_id,account_id,journal_id);
create index if not exists finance_journal_lines_journal_idx
  on public.finance_journal_lines(tenant_id,journal_id);

alter table public.finance_accounts enable row level security;
alter table public.finance_journals enable row level security;
alter table public.finance_journal_lines enable row level security;
revoke all on public.finance_accounts,public.finance_journals,public.finance_journal_lines from anon,authenticated;
grant select on public.finance_accounts,public.finance_journals,public.finance_journal_lines to authenticated;

drop policy if exists finance_accounts_read on public.finance_accounts;
create policy finance_accounts_read on public.finance_accounts
for select to authenticated
using (tenant_id=public.cx_my_tenant() and public.cx_my_role() in ('cfo','accountant','branch_manager'));

drop policy if exists finance_journals_read on public.finance_journals;
create policy finance_journals_read on public.finance_journals
for select to authenticated
using (
  tenant_id=public.cx_my_tenant()
  and public.cx_my_role() in ('cfo','accountant','branch_manager')
  and (branch_id is null or public.cx_can_branch(branch_id))
);

drop policy if exists finance_journal_lines_read on public.finance_journal_lines;
create policy finance_journal_lines_read on public.finance_journal_lines
for select to authenticated
using (
  tenant_id=public.cx_my_tenant()
  and exists (
    select 1 from public.finance_journals j
    where j.id=finance_journal_lines.journal_id
      and j.tenant_id=finance_journal_lines.tenant_id
  )
);

create or replace function public.finance_ensure_chart()
returns jsonb language plpgsql security definer set search_path=public as $$
declare tid uuid:=public.cx_my_tenant(); n integer:=0;
begin
  if auth.uid() is null or tid is null or public.cx_my_role() not in ('cfo','accountant','branch_manager') then
    raise exception 'forbidden';
  end if;
  insert into public.finance_accounts(tenant_id,code,name,name_en,account_type,normal_balance,is_group,allow_manual_entry)
  values
    (tid,'1000','الأصول','Assets','asset','debit',true,false),
    (tid,'2000','الالتزامات','Liabilities','liability','credit',true,false),
    (tid,'3000','حقوق الملكية','Equity','equity','credit',true,false),
    (tid,'4000','الإيرادات','Revenue','revenue','credit',true,false),
    (tid,'5000','تكلفة المبيعات','Cost of Sales','expense','debit',true,false),
    (tid,'6000','المصروفات','Expenses','expense','debit',true,false)
  on conflict(tenant_id,code) do nothing;
  get diagnostics n=row_count;
  insert into public.finance_accounts(tenant_id,parent_id,code,name,name_en,account_type,normal_balance,is_group,allow_manual_entry)
  select tid,p.id,s.code,s.name,s.name_en,s.account_type,s.normal_balance,s.is_group,s.allow_manual_entry
  from (values
    ('1000','1100','النقدية والبنوك','Cash and banks','asset','debit',true,false),
    ('1100','1110','الخزينة','Cash on hand','asset','debit',false,true),
    ('1100','1120','الحسابات البنكية','Bank accounts','asset','debit',false,true),
    ('1000','1200','العملاء وأوراق القبض','Accounts receivable','asset','debit',false,true),
    ('1000','1300','المخزون','Inventory','asset','debit',false,true),
    ('1000','1500','الأصول الثابتة','Fixed assets','asset','debit',false,true),
    ('2000','2100','الموردون','Accounts payable','liability','credit',false,true),
    ('2000','2200','ضريبة القيمة المضافة المستحقة','VAT payable','liability','credit',false,true),
    ('2000','2300','رواتب مستحقة','Payroll payable','liability','credit',false,true),
    ('3000','3100','رأس المال','Owner capital','equity','credit',false,true),
    ('3000','3200','الأرباح المحتجزة','Retained earnings','equity','credit',false,true),
    ('4000','4100','إيرادات المبيعات','Sales revenue','revenue','credit',false,true),
    ('4000','4200','إيرادات الخدمات','Service revenue','revenue','credit',false,true),
    ('4000','4300','إيرادات التوصيل','Delivery revenue','revenue','credit',false,true),
    ('4000','4900','مردودات وخصومات المبيعات','Sales returns and allowances','revenue','debit',false,true),
    ('5000','5100','تكلفة البضاعة المباعة','Cost of goods sold','expense','debit',false,true),
    ('6000','6100','الرواتب والأجور','Salaries and wages','expense','debit',false,true),
    ('6000','6200','الإيجارات','Rent','expense','debit',false,true),
    ('6000','6300','المرافق','Utilities','expense','debit',false,true),
    ('6000','6400','التسويق والإعلان','Marketing and advertising','expense','debit',false,true),
    ('6000','6500','مصروفات التوصيل','Delivery expenses','expense','debit',false,true),
    ('6000','6900','مصروفات أخرى','Other expenses','expense','debit',false,true)
  ) as s(parent_code,code,name,name_en,account_type,normal_balance,is_group,allow_manual_entry)
  join public.finance_accounts p on p.tenant_id=tid and p.code=s.parent_code
  on conflict(tenant_id,code) do nothing;
  get diagnostics n=row_count;
  return jsonb_build_object('ok',true,'accounts_added',n);
end $$;

create or replace function public.finance_create_account(
  p_code text,p_name text,p_name_en text,p_parent_id uuid,p_account_type text,p_normal_balance text
) returns uuid language plpgsql security definer set search_path=public as $$
declare tid uuid:=public.cx_my_tenant(); parent public.finance_accounts; new_id uuid;
begin
  if auth.uid() is null or tid is null or public.cx_my_role() not in ('cfo','accountant') then raise exception 'forbidden'; end if;
  if coalesce(trim(p_code),'') !~ '^[0-9A-Za-z.-]{2,20}$' or length(trim(coalesce(p_name,''))) not between 2 and 100 then raise exception 'bad_account';
  end if;
  if p_account_type not in ('asset','liability','equity','revenue','expense') or p_normal_balance not in ('debit','credit') then raise exception 'bad_account_type'; end if;
  select * into parent from public.finance_accounts where id=p_parent_id and tenant_id=tid and is_group and is_active;
  if not found or parent.account_type<>p_account_type then raise exception 'bad_parent'; end if;
  insert into public.finance_accounts(tenant_id,parent_id,code,name,name_en,account_type,normal_balance,is_group,allow_manual_entry)
  values(tid,p_parent_id,trim(p_code),trim(p_name),nullif(trim(p_name_en),''),p_account_type,p_normal_balance,false,true)
  returning id into new_id;
  return new_id;
end $$;

create or replace function public.finance_post_journal(
  p_entry_date date,p_description text,p_branch_id uuid,p_lines jsonb,p_idempotency_key text default null
) returns jsonb language plpgsql security definer set search_path=public as $$
declare
  tid uuid:=public.cx_my_tenant(); role_name text:=public.cx_my_role();
  line jsonb; acc uuid; d bigint; c bigint; total_d bigint:=0; total_c bigint:=0;
  seq bigint; jid uuid; existing public.finance_journals;
begin
  if auth.uid() is null or tid is null or role_name not in ('cfo','accountant') then raise exception 'forbidden'; end if;
  if p_entry_date is null or p_entry_date>current_date+interval '1 day' or length(trim(coalesce(p_description,''))) not between 2 and 500 then raise exception 'bad_entry';
  end if;
  if p_branch_id is not null and not exists(select 1 from public.branches where id=p_branch_id and tenant_id=tid and is_active and public.cx_can_branch(id)) then raise exception 'bad_branch'; end if;
  if jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)<2 or jsonb_array_length(p_lines)>100 then raise exception 'bad_lines'; end if;
  if p_idempotency_key is not null then
    perform pg_advisory_xact_lock(hashtext(tid::text||':'||p_idempotency_key));
    select * into existing from public.finance_journals where tenant_id=tid and idempotency_key=p_idempotency_key;
    if found then return jsonb_build_object('ok',true,'id',existing.id,'entry_no',existing.entry_no,'duplicate',true); end if;
  end if;
  for line in select * from jsonb_array_elements(p_lines) loop
    acc:=nullif(line->>'account_id','')::uuid;
    d:=coalesce(nullif(line->>'debit','')::bigint,0);
    c:=coalesce(nullif(line->>'credit','')::bigint,0);
    if acc is null or d<0 or c<0 or not ((d>0 and c=0) or (c>0 and d=0)) then raise exception 'bad_line'; end if;
    if not exists(select 1 from public.finance_accounts where id=acc and tenant_id=tid and is_active and not is_group and allow_manual_entry) then raise exception 'account_not_postable'; end if;
    total_d:=total_d+d; total_c:=total_c+c;
  end loop;
  if total_d<=0 or total_d<>total_c then raise exception 'journal_not_balanced'; end if;
  insert into public.tenant_counters(tenant_id,name,value) values(tid,'finance_journal',1)
    on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
  jid:=gen_random_uuid();
  insert into public.finance_journals(id,tenant_id,branch_id,entry_no,entry_date,description,source_type,idempotency_key,status,total_debit,total_credit,created_by,posted_by,posted_at)
  values(jid,tid,p_branch_id,'JE-'||lpad(seq::text,7,'0'),p_entry_date,trim(p_description),'manual',p_idempotency_key,'posted',total_d,total_c,auth.uid(),auth.uid(),now());
  for line in select * from jsonb_array_elements(p_lines) loop
    acc:=(line->>'account_id')::uuid; d:=coalesce(nullif(line->>'debit','')::bigint,0); c:=coalesce(nullif(line->>'credit','')::bigint,0);
    insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
    values(tid,jid,acc,d,c,left(nullif(trim(line->>'description'),''),200));
  end loop;
  return jsonb_build_object('ok',true,'id',jid,'entry_no','JE-'||lpad(seq::text,7,'0'),'duplicate',false);
end $$;

create or replace function public.finance_trial_balance(
  p_from date default null,p_to date default current_date,p_branch_id uuid default null
) returns table(
  account_id uuid,code text,name text,parent_id uuid,account_type text,normal_balance text,
  debit bigint,credit bigint,debit_balance bigint,credit_balance bigint
) language plpgsql stable security invoker set search_path=public as $$
declare tid uuid:=public.cx_my_tenant();
begin
  if auth.uid() is null or tid is null or public.cx_my_role() not in ('cfo','accountant','branch_manager') then raise exception 'forbidden'; end if;
  if p_to is null or (p_from is not null and p_from>p_to) then raise exception 'bad_period'; end if;
  if p_branch_id is not null and not public.cx_can_branch(p_branch_id) then raise exception 'bad_branch'; end if;
  return query
  select a.id,a.code,a.name,a.parent_id,a.account_type,a.normal_balance,
    coalesce(sum(case when j.id is not null then l.debit else 0 end),0)::bigint,
    coalesce(sum(case when j.id is not null then l.credit else 0 end),0)::bigint,
    greatest(coalesce(sum(case when j.id is not null then l.debit-l.credit else 0 end),0),0)::bigint,
    greatest(coalesce(sum(case when j.id is not null then l.credit-l.debit else 0 end),0),0)::bigint
  from public.finance_accounts a
  left join public.finance_journal_lines l on l.tenant_id=a.tenant_id and l.account_id=a.id
  left join public.finance_journals j on j.id=l.journal_id and j.tenant_id=l.tenant_id
    and j.status='posted' and (p_from is null or j.entry_date>=p_from) and j.entry_date<=p_to
    and (p_branch_id is null or j.branch_id=p_branch_id)
  where a.tenant_id=tid and not a.is_group and a.is_active
  group by a.id,a.code,a.name,a.parent_id,a.account_type,a.normal_balance
  order by a.code;
end $$;

revoke all on function public.finance_ensure_chart() from public,anon;
revoke all on function public.finance_create_account(text,text,text,uuid,text,text) from public,anon;
revoke all on function public.finance_post_journal(date,text,uuid,jsonb,text) from public,anon;
revoke all on function public.finance_trial_balance(date,date,uuid) from public,anon;
grant execute on function public.finance_ensure_chart() to authenticated;
grant execute on function public.finance_create_account(text,text,text,uuid,text,text) to authenticated;
grant execute on function public.finance_post_journal(date,text,uuid,jsonb,text) to authenticated;
grant execute on function public.finance_trial_balance(date,date,uuid) to authenticated;
