-- patch-50: ensure nested cash and bank accounts are seeded in parent-first order
create or replace function public.finance_ensure_chart()
returns jsonb language plpgsql security definer set search_path=public as $$
declare tid uuid:=public.cx_my_tenant(); n integer:=0; added integer:=0;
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
  get diagnostics n=row_count; added:=added+n;

  insert into public.finance_accounts(tenant_id,parent_id,code,name,name_en,account_type,normal_balance,is_group,allow_manual_entry)
  select tid,p.id,'1100','النقدية والبنوك','Cash and banks','asset','debit',true,false
  from public.finance_accounts p where p.tenant_id=tid and p.code='1000'
  on conflict(tenant_id,code) do nothing;
  get diagnostics n=row_count; added:=added+n;

  insert into public.finance_accounts(tenant_id,parent_id,code,name,name_en,account_type,normal_balance,is_group,allow_manual_entry)
  select tid,p.id,s.code,s.name,s.name_en,s.account_type,s.normal_balance,s.is_group,s.allow_manual_entry
  from (values
    ('1000','1200','العملاء وأوراق القبض','Accounts receivable','asset','debit',false,true),
    ('1000','1300','المخزون','Inventory','asset','debit',false,true),
    ('1000','1500','الأصول الثابتة','Fixed assets','asset','debit',false,true),
    ('1100','1110','الخزينة','Cash on hand','asset','debit',false,true),
    ('1100','1120','الحسابات البنكية','Bank accounts','asset','debit',false,true),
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
  get diagnostics n=row_count; added:=added+n;
  return jsonb_build_object('ok',true,'accounts_added',added);
end $$;
