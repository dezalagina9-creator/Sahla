-- Maintenance assets, work orders, spare-part movements and accounting posting.
create table if not exists public.maintenance_assets (
 id uuid primary key default gen_random_uuid(), tenant_id uuid not null references public.tenants(id) on delete cascade,
 branch_id uuid references public.branches(id), asset_tag text not null, name text not null, category text, serial_number text, model text, location text,
 purchase_date date, warranty_until date, status text not null default 'active' check(status in ('active','inactive','retired')), notes text,
 created_by uuid references auth.users(id), created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 unique(tenant_id,asset_tag), check(length(trim(asset_tag)) between 2 and 80), check(length(trim(name)) between 2 and 160)
);
create index if not exists maintenance_assets_branch_idx on public.maintenance_assets(tenant_id,branch_id,status,name);
create table if not exists public.maintenance_orders (
 id uuid primary key default gen_random_uuid(), tenant_id uuid not null references public.tenants(id) on delete cascade,
 branch_id uuid references public.branches(id), asset_id uuid not null references public.maintenance_assets(id), order_no text not null,
 maintenance_type text not null check(maintenance_type in ('preventive','corrective')), priority text not null default 'normal' check(priority in ('low','normal','high','urgent')),
 status text not null default 'draft' check(status in ('draft','approved','in_progress','completed','cancelled')), description text not null,
 assigned_employee_id uuid references public.employees(id), warehouse_id uuid not null references public.warehouses(id), planned_at timestamptz, due_at timestamptz,
 parts_cost bigint not null default 0 check(parts_cost>=0), labor_cost bigint not null default 0 check(labor_cost>=0), other_cost bigint not null default 0 check(other_cost>=0),
 total_cost bigint not null default 0 check(total_cost>=0), journal_id uuid references public.finance_journals(id), created_by uuid references auth.users(id),
 approved_by uuid references auth.users(id), started_by uuid references auth.users(id), completed_by uuid references auth.users(id),
 created_at timestamptz not null default now(), approved_at timestamptz, started_at timestamptz, completed_at timestamptz, unique(tenant_id,order_no)
);
create index if not exists maintenance_orders_tenant_status_idx on public.maintenance_orders(tenant_id,status,created_at desc);
create index if not exists maintenance_orders_asset_idx on public.maintenance_orders(tenant_id,asset_id,created_at desc);
create table if not exists public.maintenance_order_items (
 id uuid primary key default gen_random_uuid(), tenant_id uuid not null references public.tenants(id) on delete cascade,
 order_id uuid not null references public.maintenance_orders(id) on delete cascade, product_id uuid not null references public.products(id),
 qty_planned numeric(18,4) not null check(qty_planned>0), qty_issued numeric(18,4) not null default 0 check(qty_issued>=0),
 qty_used numeric(18,4) not null default 0 check(qty_used>=0), qty_returned numeric(18,4) not null default 0 check(qty_returned>=0),
 unit_cost bigint not null default 0 check(unit_cost>=0), line_cost bigint not null default 0 check(line_cost>=0), unique(order_id,product_id)
);
create index if not exists maintenance_order_items_order_idx on public.maintenance_order_items(tenant_id,order_id);
create table if not exists public.maintenance_order_events (
 id uuid primary key default gen_random_uuid(), tenant_id uuid not null references public.tenants(id) on delete cascade,
 order_id uuid not null references public.maintenance_orders(id) on delete cascade, from_status text, to_status text not null,
 note text, actor_id uuid references auth.users(id), created_at timestamptz not null default now()
);
create index if not exists maintenance_order_events_order_idx on public.maintenance_order_events(tenant_id,order_id,created_at);
alter table public.maintenance_assets enable row level security;
alter table public.maintenance_orders enable row level security;
alter table public.maintenance_order_items enable row level security;
alter table public.maintenance_order_events enable row level security;
revoke all on public.maintenance_assets,public.maintenance_orders,public.maintenance_order_items,public.maintenance_order_events from public,anon,authenticated;

alter table public.stock_movements drop constraint if exists stock_movements_kind_check;
alter table public.stock_movements add constraint stock_movements_kind_check
check (kind = any (array['purchase','sale','return','adjust','transfer_out','transfer_in','damage','opening','count','destroy','production_issue','production_output','production_return','maintenance_issue','maintenance_return']::text[]));

create or replace function public.mtn_guard(p_screen text) returns uuid language plpgsql stable security definer set search_path=public as $$
declare tid uuid:=public.cx_my_tenant(); r text:=public.cx_my_role(); enabled boolean;
begin
 if auth.uid() is null or tid is null or r not in ('cfo','branch_manager') or p_screen not in ('maintenance_assets','maintenance_orders') or not public.cx_has_screen(p_screen) then raise exception 'forbidden'; end if;
 select (t.is_active and t.sub_status<>'expired' and (t.modules is null or 'maintenance'=any(t.modules))) into enabled from public.tenants t where t.id=tid;
 if not coalesce(enabled,false) then raise exception 'maintenance_module_not_enabled'; end if; return tid;
end $$;

create or replace function public.mtn_list_assets() returns jsonb language plpgsql stable security definer set search_path=public as $$
declare tid uuid:=public.mtn_guard('maintenance_assets'); r text:=public.cx_my_role();
begin
 return (select coalesce(jsonb_agg(jsonb_build_object('id',a.id,'branch_id',a.branch_id,'branch_name',b.name,'asset_tag',a.asset_tag,'name',a.name,'category',a.category,'serial_number',a.serial_number,'model',a.model,'location',a.location,'purchase_date',a.purchase_date,'warranty_until',a.warranty_until,'status',a.status,'notes',a.notes,'created_at',a.created_at,'open_orders',(select count(*) from public.maintenance_orders o where o.tenant_id=tid and o.asset_id=a.id and o.status in ('draft','approved','in_progress'))) order by a.name),'[]'::jsonb) from public.maintenance_assets a left join public.branches b on b.id=a.branch_id where a.tenant_id=tid and (r='cfo' or public.cx_can_branch(a.branch_id)));
end $$;

create or replace function public.mtn_save_asset(p_asset_id uuid,p_branch_id uuid,p_asset_tag text,p_name text,p_category text default null,p_serial_number text default null,p_model text default null,p_location text default null,p_purchase_date date default null,p_warranty_until date default null,p_notes text default null)
returns jsonb language plpgsql security definer set search_path=public as $$
declare tid uuid:=public.mtn_guard('maintenance_assets'); r text:=public.cx_my_role(); hasb boolean; v public.maintenance_assets;
begin
 if length(trim(coalesce(p_asset_tag,''))) not between 2 and 80 or length(trim(coalesce(p_name,''))) not between 2 and 160 then raise exception 'asset_tag_and_name_required'; end if;
 select has_branches into hasb from public.tenants where id=tid;
 if hasb and p_branch_id is null then raise exception 'branch_required'; end if;
 if p_branch_id is not null and (not exists(select 1 from public.branches where id=p_branch_id and tenant_id=tid and is_active) or (r<>'cfo' and not public.cx_can_branch(p_branch_id))) then raise exception 'forbidden_branch'; end if;
 if p_asset_id is null then
  insert into public.maintenance_assets(tenant_id,branch_id,asset_tag,name,category,serial_number,model,location,purchase_date,warranty_until,notes,created_by)
  values(tid,p_branch_id,trim(p_asset_tag),trim(p_name),nullif(trim(coalesce(p_category,'')),''),nullif(trim(coalesce(p_serial_number,'')),''),nullif(trim(coalesce(p_model,'')),''),nullif(trim(coalesce(p_location,'')),''),p_purchase_date,p_warranty_until,nullif(trim(coalesce(p_notes,'')),''),auth.uid()) returning * into v;
 else
  update public.maintenance_assets set branch_id=p_branch_id,asset_tag=trim(p_asset_tag),name=trim(p_name),category=nullif(trim(coalesce(p_category,'')),''),serial_number=nullif(trim(coalesce(p_serial_number,'')),''),model=nullif(trim(coalesce(p_model,'')),''),location=nullif(trim(coalesce(p_location,'')),''),purchase_date=p_purchase_date,warranty_until=p_warranty_until,notes=nullif(trim(coalesce(p_notes,'')),''),updated_at=now()
  where id=p_asset_id and tenant_id=tid and (r='cfo' or public.cx_can_branch(branch_id)) returning * into v;
  if not found then raise exception 'asset_not_found'; end if;
 end if;
 return jsonb_build_object('id',v.id,'asset_tag',v.asset_tag,'name',v.name);
end $$;

create or replace function public.mtn_set_asset_status(p_asset_id uuid,p_status text) returns jsonb language plpgsql security definer set search_path=public as $$
declare tid uuid:=public.mtn_guard('maintenance_assets'); r text:=public.cx_my_role(); v public.maintenance_assets;
begin
 if p_status not in ('active','inactive','retired') then raise exception 'bad_asset_status'; end if;
 update public.maintenance_assets set status=p_status,updated_at=now() where id=p_asset_id and tenant_id=tid and (r='cfo' or public.cx_can_branch(branch_id)) returning * into v;
 if not found then raise exception 'asset_not_found'; end if;
 if p_status='retired' and exists(select 1 from public.maintenance_orders o where o.tenant_id=tid and o.asset_id=v.id and o.status in ('draft','approved','in_progress')) then raise exception 'asset_has_open_orders'; end if;
 return jsonb_build_object('id',v.id,'status',v.status);
end $$;

create or replace function public.mtn_list_orders(p_limit integer default 100) returns jsonb language plpgsql stable security definer set search_path=public as $$
declare tid uuid:=public.mtn_guard('maintenance_orders'); r text:=public.cx_my_role();
begin
 return (select coalesce(jsonb_agg(x.payload order by x.created_at desc),'[]'::jsonb) from (
  select o.created_at,jsonb_build_object('id',o.id,'order_no',o.order_no,'branch_id',o.branch_id,'asset_id',o.asset_id,'asset_tag',a.asset_tag,'asset_name',a.name,'maintenance_type',o.maintenance_type,'priority',o.priority,'status',o.status,'description',o.description,'assigned_employee_id',o.assigned_employee_id,'assigned_employee_name',e.name,'warehouse_id',o.warehouse_id,'warehouse_name',w.name,'planned_at',o.planned_at,'due_at',o.due_at,'parts_cost',o.parts_cost,'labor_cost',o.labor_cost,'other_cost',o.other_cost,'total_cost',o.total_cost,'journal_id',o.journal_id,'entry_no',j.entry_no,'created_at',o.created_at,
   'items',(select coalesce(jsonb_agg(jsonb_build_object('product_id',i.product_id,'product_name',p.name,'sku',p.sku,'unit',p.unit,'qty_planned',i.qty_planned,'qty_issued',i.qty_issued,'qty_used',i.qty_used,'qty_returned',i.qty_returned,'unit_cost',i.unit_cost,'line_cost',i.line_cost) order by p.name),'[]'::jsonb) from public.maintenance_order_items i join public.products p on p.id=i.product_id where i.tenant_id=tid and i.order_id=o.id)
  ) payload
  from public.maintenance_orders o join public.maintenance_assets a on a.id=o.asset_id join public.warehouses w on w.id=o.warehouse_id left join public.employees e on e.id=o.assigned_employee_id left join public.finance_journals j on j.id=o.journal_id
  where o.tenant_id=tid and (r='cfo' or public.cx_can_branch(o.branch_id)) order by o.created_at desc limit greatest(1,least(coalesce(p_limit,100),300))
 ) x);
end $$;

create or replace function public.mtn_list_payment_accounts() returns jsonb language plpgsql stable security definer set search_path=public as $$
declare tid uuid:=public.mtn_guard('maintenance_orders');
begin
 perform public.finance_ensure_chart();
 return (select coalesce(jsonb_agg(jsonb_build_object('id',id,'code',code,'name',name) order by code),'[]'::jsonb) from public.finance_accounts where tenant_id=tid and code in ('1110','1120') and is_active and not is_group and allow_manual_entry);
end $$;

create or replace function public.mtn_create_order(p_asset_id uuid,p_maintenance_type text,p_priority text,p_description text,p_assigned_employee_id uuid,p_warehouse_id uuid,p_planned_at timestamptz,p_due_at timestamptz,p_parts jsonb)
returns jsonb language plpgsql security definer set search_path=public as $$
declare tid uuid:=public.mtn_guard('maintenance_orders'); r text:=public.cx_my_role(); a public.maintenance_assets; w public.warehouses; v public.maintenance_orders; x jsonb; pid uuid;
begin
 if p_maintenance_type not in ('preventive','corrective') or p_priority not in ('low','normal','high','urgent') then raise exception 'bad_maintenance_type_or_priority'; end if;
 if length(trim(coalesce(p_description,'')))<3 then raise exception 'description_required'; end if;
 if p_parts is null then p_parts:='[]'::jsonb; end if;
 if jsonb_typeof(p_parts) is distinct from 'array' or jsonb_array_length(p_parts)>100 then raise exception 'bad_parts_list'; end if;
 select * into a from public.maintenance_assets where id=p_asset_id and tenant_id=tid and status='active' for share;
 if not found then raise exception 'asset_not_found_or_inactive'; end if;
 if a.branch_id is not null and r<>'cfo' and not public.cx_can_branch(a.branch_id) then raise exception 'forbidden_branch'; end if;
 select * into w from public.warehouses where id=p_warehouse_id and tenant_id=tid and kind not in ('damaged','transit','returns') and (branch_id is not distinct from a.branch_id or (branch_id is null and a.branch_id is not null and r='cfo'));
 if not found then raise exception 'invalid_maintenance_warehouse'; end if;
 if p_assigned_employee_id is not null and not exists(select 1 from public.employees e where e.id=p_assigned_employee_id and e.tenant_id=tid and e.is_active and (e.branch_id is not distinct from a.branch_id or (e.branch_id is null and a.branch_id is not null and r='cfo'))) then raise exception 'invalid_technician'; end if;
 if exists(select 1 from jsonb_array_elements(p_parts) x where coalesce(x->>'product_id','')='' or coalesce((x->>'qty_planned')::numeric,0)<=0) then raise exception 'invalid_part_quantity'; end if;
 if exists(select 1 from jsonb_array_elements(p_parts) x group by x->>'product_id' having count(*)>1) then raise exception 'duplicate_part'; end if;
 if exists(select 1 from jsonb_array_elements(p_parts) x left join public.products p on p.id=(x->>'product_id')::uuid and p.tenant_id=tid and p.is_active where p.id is null) then raise exception 'part_product_not_found'; end if;
 insert into public.maintenance_orders(tenant_id,branch_id,asset_id,order_no,maintenance_type,priority,description,assigned_employee_id,warehouse_id,planned_at,due_at,created_by)
 values(tid,a.branch_id,a.id,'MTN-'||to_char(now(),'YYMMDD')||'-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,6)),p_maintenance_type,p_priority,trim(p_description),p_assigned_employee_id,w.id,p_planned_at,p_due_at,auth.uid()) returning * into v;
 for x in select value from jsonb_array_elements(p_parts) loop
  pid:=(x->>'product_id')::uuid;
  insert into public.maintenance_order_items(tenant_id,order_id,product_id,qty_planned,unit_cost) select tid,v.id,p.id,(x->>'qty_planned')::numeric,coalesce(p.cost,0) from public.products p where p.id=pid and p.tenant_id=tid;
 end loop;
 insert into public.maintenance_order_events(tenant_id,order_id,from_status,to_status,note,actor_id) values(tid,v.id,null,'draft','إنشاء أمر صيانة',auth.uid());
 return jsonb_build_object('id',v.id,'order_no',v.order_no,'status',v.status);
end $$;

create or replace function public.mtn_approve_order(p_order_id uuid) returns jsonb language plpgsql security definer set search_path=public as $$
declare tid uuid:=public.mtn_guard('maintenance_orders'); r text:=public.cx_my_role(); v public.maintenance_orders;
begin
 select * into v from public.maintenance_orders where id=p_order_id and tenant_id=tid for update;
 if not found then raise exception 'maintenance_order_not_found'; end if;
 if v.branch_id is not null and r<>'cfo' and not public.cx_can_branch(v.branch_id) then raise exception 'forbidden_branch'; end if;
 if v.status<>'draft' then raise exception 'invalid_order_status'; end if;
 update public.maintenance_orders set status='approved',approved_by=auth.uid(),approved_at=now() where id=v.id returning * into v;
 insert into public.maintenance_order_events(tenant_id,order_id,from_status,to_status,note,actor_id) values(tid,v.id,'draft','approved','اعتماد أمر الصيانة',auth.uid());
 return jsonb_build_object('id',v.id,'status',v.status);
end $$;

create or replace function public.mtn_start_order(p_order_id uuid) returns jsonb language plpgsql security definer set search_path=public as $$
declare tid uuid:=public.mtn_guard('maintenance_orders'); r text:=public.cx_my_role(); v public.maintenance_orders; i record; avail numeric; reserved numeric; pname text;
begin
 select * into v from public.maintenance_orders where id=p_order_id and tenant_id=tid for update;
 if not found then raise exception 'maintenance_order_not_found'; end if;
 if v.branch_id is not null and r<>'cfo' and not public.cx_can_branch(v.branch_id) then raise exception 'forbidden_branch'; end if;
 if v.status<>'approved' then raise exception 'invalid_order_status'; end if;
 perform 1 from public.warehouses where id=v.warehouse_id and tenant_id=tid for update;
 for i in select * from public.maintenance_order_items where tenant_id=tid and order_id=v.id order by product_id loop
  perform pg_advisory_xact_lock(hashtextextended(v.warehouse_id::text||':'||i.product_id::text,0));
  perform 1 from public.products where id=i.product_id and tenant_id=tid for update;
  select coalesce(sum(qty),0) into avail from public.stock_movements where tenant_id=tid and warehouse_id=v.warehouse_id and product_id=i.product_id;
  select coalesce(sum(qty),0) into reserved from public.store_stock_reservations where tenant_id=tid and warehouse_id=v.warehouse_id and product_id=i.product_id and status='reserved';
  avail:=avail-reserved;
  if avail<i.qty_planned then select name into pname from public.products where id=i.product_id; raise exception 'insufficient_spare_part:% available=% required=%',pname,avail,i.qty_planned; end if;
  insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by) values(gen_random_uuid(),tid,v.warehouse_id,i.product_id,-i.qty_planned,'maintenance_issue','صرف قطع غيار لأمر صيانة '||v.order_no,v.id,auth.uid());
  update public.maintenance_order_items set qty_issued=qty_planned where id=i.id;
 end loop;
 update public.maintenance_orders set status='in_progress',started_by=auth.uid(),started_at=now() where id=v.id returning * into v;
 insert into public.maintenance_order_events(tenant_id,order_id,from_status,to_status,note,actor_id) values(tid,v.id,'approved','in_progress','بدء تنفيذ الصيانة وصرف قطع الغيار',auth.uid());
 return jsonb_build_object('id',v.id,'status',v.status);
end $$;

create or replace function public.mtn_complete_order(p_order_id uuid,p_parts_actual jsonb,p_labor_cost bigint default 0,p_other_cost bigint default 0,p_other_payment_account_id uuid default null)
returns jsonb language plpgsql security definer set search_path=public as $$
declare tid uuid:=public.mtn_guard('maintenance_orders'); r text:=public.cx_my_role(); v public.maintenance_orders; i record; item jsonb;
 used_qty numeric; delta numeric; avail numeric; reserved numeric; pname text; parts_total bigint:=0; total bigint;
 expense_acc uuid; inventory_acc uuid; wages_acc uuid; seq bigint; jid uuid; other_acc uuid;
begin
 select * into v from public.maintenance_orders where id=p_order_id and tenant_id=tid for update;
 if not found then raise exception 'maintenance_order_not_found'; end if;
 if v.branch_id is not null and r<>'cfo' and not public.cx_can_branch(v.branch_id) then raise exception 'forbidden_branch'; end if;
 if v.status='completed' then return jsonb_build_object('id',v.id,'status',v.status,'total_cost',v.total_cost,'journal_id',v.journal_id,'duplicate',true); end if;
 if v.status<>'in_progress' then raise exception 'invalid_order_status'; end if;
 if p_parts_actual is null or jsonb_typeof(p_parts_actual) is distinct from 'array' then raise exception 'actual_parts_required'; end if;
 if coalesce(p_labor_cost,0)<0 or coalesce(p_other_cost,0)<0 then raise exception 'invalid_cost'; end if;
 if exists(select 1 from jsonb_array_elements(p_parts_actual) x group by x->>'product_id' having count(*)>1) then raise exception 'duplicate_actual_part'; end if;
 if exists(select 1 from jsonb_array_elements(p_parts_actual) x left join public.maintenance_order_items i on i.order_id=v.id and i.product_id=(x->>'product_id')::uuid where i.id is null or coalesce((x->>'qty_used')::numeric,0)<0) then raise exception 'invalid_actual_part'; end if;
 for i in select * from public.maintenance_order_items where tenant_id=tid and order_id=v.id order by product_id for update loop
  select value into item from jsonb_array_elements(p_parts_actual) where value->>'product_id'=i.product_id::text;
  used_qty:=coalesce((item->>'qty_used')::numeric,0); if used_qty>100000000 then raise exception 'actual_part_quantity_too_large'; end if;
  delta:=used_qty-i.qty_issued;
  if delta>0 then
   perform pg_advisory_xact_lock(hashtextextended(v.warehouse_id::text||':'||i.product_id::text,0));
   select coalesce(sum(qty),0) into avail from public.stock_movements where tenant_id=tid and warehouse_id=v.warehouse_id and product_id=i.product_id;
   select coalesce(sum(qty),0) into reserved from public.store_stock_reservations where tenant_id=tid and warehouse_id=v.warehouse_id and product_id=i.product_id and status='reserved';
   avail:=avail-reserved; if avail<delta then select name into pname from public.products where id=i.product_id; raise exception 'insufficient_extra_part:% available=% required=%',pname,avail,delta; end if;
   insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by) values(gen_random_uuid(),tid,v.warehouse_id,i.product_id,-delta,'maintenance_issue','صرف إضافي لأمر صيانة '||v.order_no,v.id,auth.uid());
  elsif delta<0 then
   insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by) values(gen_random_uuid(),tid,v.warehouse_id,i.product_id,-delta,'maintenance_return','إرجاع قطع غيار غير مستخدمة لأمر صيانة '||v.order_no,v.id,auth.uid());
  end if;
  update public.maintenance_order_items set qty_used=used_qty,qty_returned=greatest(0,i.qty_issued-used_qty),line_cost=round(used_qty*i.unit_cost)::bigint where id=i.id;
  parts_total:=parts_total+round(used_qty*i.unit_cost)::bigint;
 end loop;
 total:=parts_total+coalesce(p_labor_cost,0)+coalesce(p_other_cost,0); jid:=null;
 if total>0 then
  perform public.finance_ensure_chart();
  select id into expense_acc from public.finance_accounts where tenant_id=tid and code='6600' and is_active and not is_group and allow_manual_entry;
  select id into inventory_acc from public.finance_accounts where tenant_id=tid and code='1300' and is_active and not is_group and allow_manual_entry;
  select id into wages_acc from public.finance_accounts where tenant_id=tid and code='2300' and is_active and not is_group and allow_manual_entry;
  if coalesce(p_other_cost,0)>0 then
   select id into other_acc from public.finance_accounts where tenant_id=tid and id=coalesce(p_other_payment_account_id,(select id from public.finance_accounts where tenant_id=tid and code='1110')) and code in ('1110','1120') and is_active and not is_group and allow_manual_entry;
   if other_acc is null then raise exception 'invalid_other_payment_account'; end if;
  end if;
  if expense_acc is null or (parts_total>0 and inventory_acc is null) or (coalesce(p_labor_cost,0)>0 and wages_acc is null) then raise exception 'maintenance_chart_accounts_missing'; end if;
  insert into public.tenant_counters(tenant_id,name,value) values(tid,'finance_journal',1) on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
  jid:=gen_random_uuid();
  insert into public.finance_journals(id,tenant_id,branch_id,entry_no,entry_date,description,source_type,source_id,idempotency_key,status,total_debit,total_credit,created_by,posted_by,posted_at)
  values(jid,tid,v.branch_id,'JE-'||lpad(seq::text,7,'0'),current_date,'تكلفة أمر صيانة '||v.order_no,'maintenance',v.id,'maintenance:'||v.id::text,'posted',total,total,auth.uid(),auth.uid(),now());
  insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description) values(tid,jid,expense_acc,total,0,'مصروفات صيانة وإصلاح');
  if parts_total>0 then insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description) values(tid,jid,inventory_acc,0,parts_total,'استهلاك قطع غيار من المخزون'); end if;
  if coalesce(p_labor_cost,0)>0 then insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description) values(tid,jid,wages_acc,0,p_labor_cost,'أجور فنيين الصيانة'); end if;
  if coalesce(p_other_cost,0)>0 then insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description) values(tid,jid,other_acc,0,p_other_cost,'مصروفات تشغيل أخرى'); end if;
 end if;
 update public.maintenance_orders set status='completed',parts_cost=parts_total,labor_cost=coalesce(p_labor_cost,0),other_cost=coalesce(p_other_cost,0),total_cost=total,journal_id=jid,completed_by=auth.uid(),completed_at=now() where id=v.id returning * into v;
 insert into public.maintenance_order_events(tenant_id,order_id,from_status,to_status,note,actor_id) values(tid,v.id,'in_progress','completed','إتمام الصيانة وترحيل التكلفة إلى الحسابات',auth.uid());
 return jsonb_build_object('id',v.id,'status',v.status,'parts_cost',parts_total,'labor_cost',v.labor_cost,'other_cost',v.other_cost,'total_cost',total,'journal_id',jid);
end $$;

create or replace function public.mtn_cancel_order(p_order_id uuid,p_reason text default null) returns jsonb language plpgsql security definer set search_path=public as $$
declare tid uuid:=public.mtn_guard('maintenance_orders'); r text:=public.cx_my_role(); v public.maintenance_orders; old_status text;
begin
 select * into v from public.maintenance_orders where id=p_order_id and tenant_id=tid for update;
 if not found then raise exception 'maintenance_order_not_found'; end if;
 if v.branch_id is not null and r<>'cfo' and not public.cx_can_branch(v.branch_id) then raise exception 'forbidden_branch'; end if;
 if v.status not in ('draft','approved') then raise exception 'cannot_cancel_after_work_started'; end if;
 old_status:=v.status; update public.maintenance_orders set status='cancelled' where id=v.id returning * into v;
 insert into public.maintenance_order_events(tenant_id,order_id,from_status,to_status,note,actor_id) values(tid,v.id,old_status,'cancelled',nullif(left(trim(coalesce(p_reason,'')),300),''),auth.uid());
 return jsonb_build_object('id',v.id,'status',v.status);
end $$;

create or replace function public.nv_set_modules(p_modules text[]) returns void language plpgsql security definer set search_path=public as $$
begin
 if auth.uid() is null or public.cx_my_role()<>'cfo' or not public.cx_has_screen('owner_settings') then raise exception 'forbidden'; end if;
 update public.tenants set modules=(select coalesce(array_agg(distinct m),'{}') from unnest(coalesce(p_modules,'{}'::text[])) m where m in ('inventory','purchasing','hr','finance','reports','sales','services','restaurant','contracting','manufacturing','maintenance')) where id=public.cx_my_tenant();
end $$;

revoke all on function public.mtn_guard(text) from public,anon;
revoke all on function public.mtn_list_assets() from public,anon;
revoke all on function public.mtn_save_asset(uuid,uuid,text,text,text,text,text,text,date,date,text) from public,anon;
revoke all on function public.mtn_set_asset_status(uuid,text) from public,anon;
revoke all on function public.mtn_list_orders(integer) from public,anon;
revoke all on function public.mtn_list_payment_accounts() from public,anon;
revoke all on function public.mtn_create_order(uuid,text,text,text,uuid,uuid,timestamptz,timestamptz,jsonb) from public,anon;
revoke all on function public.mtn_approve_order(uuid) from public,anon;
revoke all on function public.mtn_start_order(uuid) from public,anon;
revoke all on function public.mtn_complete_order(uuid,jsonb,bigint,bigint,uuid) from public,anon;
revoke all on function public.mtn_cancel_order(uuid,text) from public,anon;
grant execute on function public.mtn_guard(text) to authenticated;
grant execute on function public.mtn_list_assets() to authenticated;
grant execute on function public.mtn_save_asset(uuid,uuid,text,text,text,text,text,text,date,date,text) to authenticated;
grant execute on function public.mtn_set_asset_status(uuid,text) to authenticated;
grant execute on function public.mtn_list_orders(integer) to authenticated;
grant execute on function public.mtn_list_payment_accounts() to authenticated;
grant execute on function public.mtn_create_order(uuid,text,text,text,uuid,uuid,timestamptz,timestamptz,jsonb) to authenticated;
grant execute on function public.mtn_approve_order(uuid) to authenticated;
grant execute on function public.mtn_start_order(uuid) to authenticated;
grant execute on function public.mtn_complete_order(uuid,jsonb,bigint,bigint,uuid) to authenticated;
grant execute on function public.mtn_cancel_order(uuid,text) to authenticated;
