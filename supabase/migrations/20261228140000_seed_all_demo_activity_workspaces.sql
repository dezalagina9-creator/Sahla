-- Idempotent operational sample data for isolated Sahla demo tenants only.
-- Never touches the live tenant, activates stores, or creates sales/payments/debts.

-- 1) Complete barcode, opening-stock and shelf-location coverage for demo products.
with missing_products as (
  select p.id product_id, p.tenant_id, t.code,
         w.id warehouse_id,
         wl.id location_id
  from public.products p
  join public.tenants t on t.id=p.tenant_id
  join lateral (
    select id from public.warehouses
    where tenant_id=p.tenant_id and kind='branch'
    order by id limit 1
  ) w on true
  join lateral (
    select id from public.warehouse_locations
    where tenant_id=p.tenant_id and warehouse_id=w.id
    order by code limit 1
  ) wl on true
  where t.code like 'demo-%'
    and t.is_active=false
    and t.sub_status='trial'
)
insert into public.product_barcodes(tenant_id,product_id,barcode,unit_name,unit_factor)
select m.tenant_id,m.product_id,
       'SD'||upper(substr(md5(m.product_id::text),1,14)),
       p.unit,1
from missing_products m
join public.products p on p.id=m.product_id and p.tenant_id=m.tenant_id
where not exists (
  select 1 from public.product_barcodes b
  where b.tenant_id=m.tenant_id and b.product_id=m.product_id
)
on conflict (tenant_id,barcode) do nothing;

with missing_products as (
  select p.id product_id,p.tenant_id,t.code,w.id warehouse_id
  from public.products p
  join public.tenants t on t.id=p.tenant_id
  join lateral (
    select id from public.warehouses
    where tenant_id=p.tenant_id and kind='branch'
    order by id limit 1
  ) w on true
  where t.code like 'demo-%'
    and t.is_active=false
    and t.sub_status='trial'
)
insert into public.stock_movements(
  id,tenant_id,warehouse_id,product_id,qty,kind,reason
)
select gen_random_uuid(),m.tenant_id,m.warehouse_id,m.product_id,10,'opening',
       'DEMO opening stock — بيانات اختبارية فقط وغير قابلة للبيع'
from missing_products m
where not exists (
  select 1 from public.stock_movements sm
  where sm.tenant_id=m.tenant_id and sm.product_id=m.product_id
);

with missing_products as (
  select p.id product_id,p.tenant_id,w.id warehouse_id,wl.id location_id
  from public.products p
  join public.tenants t on t.id=p.tenant_id
  join lateral (
    select id from public.warehouses
    where tenant_id=p.tenant_id and kind='branch'
    order by id limit 1
  ) w on true
  join lateral (
    select id from public.warehouse_locations
    where tenant_id=p.tenant_id and warehouse_id=w.id
    order by code limit 1
  ) wl on true
  where t.code like 'demo-%'
    and t.is_active=false
    and t.sub_status='trial'
)
insert into public.product_locations(tenant_id,warehouse_id,product_id,location_id)
select m.tenant_id,m.warehouse_id,m.product_id,m.location_id
from missing_products m
where not exists (
  select 1 from public.product_locations pl
  where pl.tenant_id=m.tenant_id
    and pl.warehouse_id=m.warehouse_id
    and pl.product_id=m.product_id
);

-- 2) Employee directory sample records for every demo store.
insert into public.employees(
  tenant_id,branch_id,code,name,job_title,phone,salary,hire_date,is_active
)
select t.id,b.id,v.code,v.name,v.job_title,null,0,current_date-180,true
from public.tenants t
left join lateral (
  select id from public.branches
  where tenant_id=t.id order by id limit 1
) b on true
cross join (values
  ('DEMO-STAFF-01','موظف تجريبي 01','مسؤول تشغيل'),
  ('DEMO-STAFF-02','موظف تجريبي 02','خدمة عملاء')
) v(code,name,job_title)
where t.code like 'demo-%'
  and t.is_active=false
  and t.sub_status='trial'
  and not exists (
    select 1 from public.employees e
    where e.tenant_id=t.id and e.code=v.code
  );

-- 3) Customer directory: no phone, balance, credit, or payment data.
insert into public.customers(
  tenant_id,name,phone,points,address,notes,opening_balance,credit_limit
)
select t.id,v.name,null,0,null,
       'DEMO seed 2026 — سجل عميل تجريبي دون بيانات اتصال أو أرصدة',
       0,0
from public.tenants t
cross join (values
  ('عميل تجريبي 01'),
  ('عميل تجريبي 02'),
  ('عميل تجريبي 03')
) v(name)
where t.code like 'demo-%'
  and t.is_active=false
  and t.sub_status='trial'
  and not exists (
    select 1 from public.customers c
    where c.tenant_id=t.id and c.name=v.name
      and c.notes like 'DEMO seed 2026%'
  );

-- 4) Supplier directory only for stores that actually carry products.
insert into public.suppliers(tenant_id,name,phone,address,notes,opening_balance)
select t.id,v.name,null,null,
       'DEMO seed 2026 — مورد تجريبي دون أرصدة أو مشتريات',
       0
from public.tenants t
cross join (values
  ('مورد تجريبي 01'),
  ('مورد تجريبي 02')
) v(name)
where t.code like 'demo-%'
  and t.is_active=false
  and t.sub_status='trial'
  and exists(select 1 from public.products p where p.tenant_id=t.id)
  and not exists (
    select 1 from public.suppliers s
    where s.tenant_id=t.id and s.name=v.name
      and s.notes like 'DEMO seed 2026%'
  );

-- 5) Service clients and non-financial demo appointments for service businesses.
insert into public.svc_clients(tenant_id,name,phone,notes)
select t.id,v.name,null,
       'DEMO seed 2026 — عميل خدمة تجريبي دون بيانات اتصال'
from public.tenants t
cross join (values
  ('عميل خدمات تجريبي 01'),
  ('عميل خدمات تجريبي 02'),
  ('عميل خدمات تجريبي 03')
) v(name)
where t.code like 'demo-%'
  and t.is_active=false
  and t.sub_status='trial'
  and exists(select 1 from public.svc_services s where s.tenant_id=t.id)
  and not exists (
    select 1 from public.svc_clients c
    where c.tenant_id=t.id and c.name=v.name
      and c.notes like 'DEMO seed 2026%'
  );

with service_rows as (
  select s.tenant_id,s.id service_id,s.name,s.duration_min,
         row_number() over(partition by s.tenant_id order by s.created_at,s.name,s.id) rn
  from public.svc_services s
  join public.tenants t on t.id=s.tenant_id
  where t.code like 'demo-%'
    and t.is_active=false
    and t.sub_status='trial'
), client_rows as (
  select c.tenant_id,c.id client_id,
         row_number() over(partition by c.tenant_id order by c.name,c.id) rn
  from public.svc_clients c
  join public.tenants t on t.id=c.tenant_id
  where t.code like 'demo-%'
    and c.notes like 'DEMO seed 2026%'
)
insert into public.svc_bookings(
  tenant_id,client_id,service_id,title,starts_at,duration_min,
  price,paid,status,notes,request_phone,details,amount_due,pay_status
)
select s.tenant_id,c.client_id,s.service_id,
       'موعد تجريبي — '||s.name,
       now() + (s.rn::text||' days')::interval + interval '10 hours',
       greatest(15,coalesce(s.duration_min,30)),
       0,0,'booked',
       'DEMO seed 2026 — موعد توضيحي فقط، لا يوجد تحصيل أو مستحقات',
       null,
       jsonb_build_object('demo',true,'seed','sahla-demo-seed-2026'),
       0,'none'
from service_rows s
join client_rows c on c.tenant_id=s.tenant_id and c.rn=((s.rn-1)%3)+1
where s.rn<=2
  and not exists (
    select 1 from public.svc_bookings b
    where b.tenant_id=s.tenant_id
      and b.details->>'seed'='sahla-demo-seed-2026'
      and b.service_id=s.service_id
  );

-- 6) Project records for project-oriented activities; budgets remain zero.
insert into public.projects(
  tenant_id,branch_id,name,client,budget,status,start_date,end_date
)
select t.id,b.id,v.name,'عميل مشروع تجريبي',0,'active',
       current_date-14,current_date+76
from public.tenants t
left join lateral (
  select id from public.branches
  where tenant_id=t.id order by id limit 1
) b on true
cross join (values
  ('مشروع تجريبي 01 — مرحلة التخطيط'),
  ('مشروع تجريبي 02 — متابعة التنفيذ')
) v(name)
where t.code like 'demo-%'
  and t.is_active=false
  and t.sub_status='trial'
  and t.activities && array[
    'contracting','engineering_office','real_estate','software',
    'advertising','import_export','shipping'
  ]::text[]
  and not exists (
    select 1 from public.projects p
    where p.tenant_id=t.id and p.name=v.name
  );
