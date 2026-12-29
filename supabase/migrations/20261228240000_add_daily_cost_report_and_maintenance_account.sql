-- Add a dedicated maintenance expense account to every tenant's chart.
create or replace function public.finance_seed_chart_for_tenant(p_tid uuid)
returns void language plpgsql security definer set search_path=public
as $function$
begin
 if p_tid is null or not exists(select 1 from public.tenants where id=p_tid) then raise exception 'bad_tenant'; end if;
 insert into public.finance_accounts(tenant_id,code,name,name_en,account_type,normal_balance,is_group,allow_manual_entry)
 values
  (p_tid,'1000','الأصول','Assets','asset','debit',true,false),(p_tid,'2000','الالتزامات','Liabilities','liability','credit',true,false),
  (p_tid,'3000','حقوق الملكية','Equity','equity','credit',true,false),(p_tid,'4000','الإيرادات','Revenue','revenue','credit',true,false),
  (p_tid,'5000','تكلفة المبيعات','Cost of Sales','expense','debit',true,false),(p_tid,'6000','المصروفات','Expenses','expense','debit',true,false)
 on conflict(tenant_id,code) do nothing;
 insert into public.finance_accounts(tenant_id,parent_id,code,name,name_en,account_type,normal_balance,is_group,allow_manual_entry)
 select p_tid,p.id,'1100','النقدية والبنوك','Cash and banks','asset','debit',true,false from public.finance_accounts p where p.tenant_id=p_tid and p.code='1000'
 on conflict(tenant_id,code) do nothing;
 insert into public.finance_accounts(tenant_id,parent_id,code,name,name_en,account_type,normal_balance,is_group,allow_manual_entry)
 select p_tid,p.id,s.code,s.name,s.name_en,s.account_type,s.normal_balance,s.is_group,s.allow_manual_entry
 from (values
  ('1000','1200','العملاء وأوراق القبض','Accounts receivable','asset','debit',false,true),('1000','1300','المخزون','Inventory','asset','debit',false,true),
  ('1000','1500','الأصول الثابتة','Fixed assets','asset','debit',false,true),('1100','1110','الخزينة','Cash on hand','asset','debit',false,true),
  ('1100','1120','الحسابات البنكية','Bank accounts','asset','debit',false,true),('2000','2100','الموردون','Accounts payable','liability','credit',false,true),
  ('2000','2200','ضريبة القيمة المضافة المستحقة','VAT payable','liability','credit',false,true),('2000','2300','رواتب مستحقة','Payroll payable','liability','credit',false,true),
  ('2000','2400','دفعات العملاء المقدمة','Customer advances','liability','credit',false,true),('3000','3100','رأس المال','Owner capital','equity','credit',false,true),
  ('3000','3200','الأرباح المحتجزة','Retained earnings','equity','credit',false,true),('4000','4100','إيرادات المبيعات','Sales revenue','revenue','credit',false,true),
  ('4000','4200','إيرادات الخدمات','Service revenue','revenue','credit',false,true),('4000','4300','إيرادات التوصيل','Delivery revenue','revenue','credit',false,true),
  ('4000','4900','مردودات وخصومات المبيعات','Sales returns and allowances','revenue','debit',false,true),('5000','5100','تكلفة البضاعة المباعة','Cost of goods sold','expense','debit',false,true),
  ('6000','6100','الرواتب والأجور','Salaries and wages','expense','debit',false,true),('6000','6200','الإيجارات','Rent','expense','debit',false,true),
  ('6000','6300','المرافق','Utilities','expense','debit',false,true),('6000','6400','التسويق والإعلان','Marketing and advertising','expense','debit',false,true),
  ('6000','6500','مصروفات التوصيل','Delivery expenses','expense','debit',false,true),('6000','6600','الصيانة والإصلاح','Maintenance and repairs','expense','debit',false,true),
  ('6000','6900','مصروفات أخرى','Other expenses','expense','debit',false,true)
 ) as s(parent_code,code,name,name_en,account_type,normal_balance,is_group,allow_manual_entry)
 join public.finance_accounts p on p.tenant_id=p_tid and p.code=s.parent_code
 on conflict(tenant_id,code) do nothing;
end $function$;
insert into public.finance_accounts(tenant_id,parent_id,code,name,name_en,account_type,normal_balance,is_group,allow_manual_entry)
select p.tenant_id,p.id,'6600','الصيانة والإصلاح','Maintenance and repairs','expense','debit',false,true
from public.finance_accounts p where p.code='6000' and p.is_group
on conflict(tenant_id,code) do nothing;

-- Daily costs keep inventory purchases and supplier payments separate from P&L costs.
create or replace function public.finance_daily_cost_report(p_from date,p_to date,p_branch_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path=public
as $function$
declare tid uuid:=public.cx_my_tenant(); r text:=public.cx_my_role(); result jsonb;
begin
 if auth.uid() is null or tid is null or r not in ('cfo','accountant') or not public.cx_has_screen('acc_profit_loss') then raise exception 'forbidden'; end if;
 if p_from is null or p_to is null or p_from>p_to or p_to-p_from>366 then raise exception 'bad_date_range'; end if;
 if p_branch_id is not null and not public.cx_can_branch(p_branch_id) then raise exception 'forbidden_branch'; end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'date',d.entry_day,'sales_revenue',d.sales_revenue,'cost_of_goods_sold',d.cogs,
  'maintenance_expenses',d.maintenance,'other_operating_expenses',d.other_expenses,
  'total_cost',d.cogs+d.maintenance+d.other_expenses,'inventory_purchases',d.purchases,'supplier_payments',d.supplier_payments
 ) order by d.entry_day),'[]'::jsonb) into result
 from (
  select j.entry_date entry_day,
   coalesce(sum(case when a.account_type='revenue' then l.credit-l.debit else 0 end),0)::bigint sales_revenue,
   coalesce(sum(case when a.code='5100' then l.debit-l.credit else 0 end),0)::bigint cogs,
   coalesce(sum(case when a.code='6600' then l.debit-l.credit else 0 end),0)::bigint maintenance,
   coalesce(sum(case when a.account_type='expense' and a.code not in ('5100','6600') then l.debit-l.credit else 0 end),0)::bigint other_expenses,
   coalesce((select sum(jp.total_debit) from public.finance_journals jp where jp.tenant_id=tid and jp.status='posted' and jp.source_type='purchase' and jp.entry_date=j.entry_date and ((p_branch_id is not null and jp.branch_id=p_branch_id) or (p_branch_id is null and (public.cx_can_report_all() or (jp.branch_id is not null and public.cx_can_branch(jp.branch_id)))))),0)::bigint purchases,
   coalesce((select sum(jp.total_debit) from public.finance_journals jp join public.party_ledger pl on pl.id=jp.source_id and pl.tenant_id=jp.tenant_id where jp.tenant_id=tid and jp.status='posted' and jp.source_type='party_ledger' and pl.party_kind='supplier' and pl.kind='payment' and jp.entry_date=j.entry_date and ((p_branch_id is not null and jp.branch_id=p_branch_id) or (p_branch_id is null and (public.cx_can_report_all() or (jp.branch_id is not null and public.cx_can_branch(jp.branch_id)))))),0)::bigint supplier_payments
  from public.finance_journals j
  join public.finance_journal_lines l on l.journal_id=j.id and l.tenant_id=j.tenant_id
  join public.finance_accounts a on a.id=l.account_id and a.tenant_id=l.tenant_id
  where j.tenant_id=tid and j.status='posted' and j.entry_date between p_from and p_to
   and ((p_branch_id is not null and j.branch_id=p_branch_id) or (p_branch_id is null and (public.cx_can_report_all() or (j.branch_id is not null and public.cx_can_branch(j.branch_id)))))
  group by j.entry_date
 ) d;
 return result;
end $function$;
revoke all on function public.finance_daily_cost_report(date,date,uuid) from public,anon;
grant execute on function public.finance_daily_cost_report(date,date,uuid) to authenticated;
