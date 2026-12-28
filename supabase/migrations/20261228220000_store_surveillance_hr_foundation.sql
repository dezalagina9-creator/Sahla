create table if not exists public.store_composers(id uuid primary key default gen_random_uuid(),tenant_id uuid not null references public.tenants(id) on delete cascade,branch_id uuid not null references public.branches(id) on delete cascade,name text not null,activity_type text not null check(activity_type in('bakery','flowers','fashion','restaurant','custom')),preview_model_url text,config jsonb not null default '{}'::jsonb,is_active boolean not null default true,created_at timestamptz not null default now());
create table if not exists public.store_composer_parts(id uuid primary key default gen_random_uuid(),tenant_id uuid not null references public.tenants(id) on delete cascade,branch_id uuid not null references public.branches(id) on delete cascade,composer_id uuid not null references public.store_composers(id) on delete cascade,product_id uuid not null references public.products(id) on delete restrict,group_key text not null,display_name text not null,image_url text,unit_price bigint not null default 0 check(unit_price>=0),max_quantity int not null default 1 check(max_quantity>0),sort_order int not null default 0,is_available boolean not null default true);
create index if not exists store_composers_branch_idx on public.store_composers(tenant_id,branch_id,is_active); create index if not exists store_composer_parts_parent_idx on public.store_composer_parts(tenant_id,composer_id,group_key,sort_order);
create table if not exists public.surveillance_cameras(id uuid primary key default gen_random_uuid(),tenant_id uuid not null references public.tenants(id) on delete cascade,branch_id uuid not null references public.branches(id) on delete cascade,name text not null,protocol text not null default 'onvif' check(protocol in('onvif','rtsp','dvr_channel','other')),host text not null,port int not null default 554 check(port between 1 and 65535),channel_no int,secret_ref text,location_label text,enabled_rules text[] not null default '{}',is_enabled boolean not null default true,connection_state text not null default 'pending_gateway' check(connection_state in('not_configured','pending_gateway','online','offline','error')),last_seen_at timestamptz,created_at timestamptz not null default now());
create index if not exists surveillance_cameras_branch_idx on public.surveillance_cameras(tenant_id,branch_id,is_enabled);
create table if not exists public.surveillance_events(id uuid primary key default gen_random_uuid(),tenant_id uuid not null references public.tenants(id) on delete cascade,branch_id uuid not null references public.branches(id) on delete cascade,camera_id uuid not null references public.surveillance_cameras(id) on delete cascade,event_type text not null,severity text not null default 'medium' check(severity in('low','medium','high','critical')),confidence numeric(5,4) check(confidence between 0 and 1),occurred_at timestamptz not null default now(),status text not null default 'open' check(status in('open','acknowledged','resolved','false_positive')),evidence_ref text,summary text not null,reviewed_by uuid,reviewed_at timestamptz,created_at timestamptz not null default now());
create index if not exists surveillance_events_branch_time_idx on public.surveillance_events(tenant_id,branch_id,occurred_at desc);
create table if not exists public.hr_financial_items(id uuid primary key default gen_random_uuid(),tenant_id uuid not null references public.tenants(id) on delete cascade,branch_id uuid not null references public.branches(id) on delete cascade,employee_id uuid not null references public.employees(id) on delete cascade,item_type text not null check(item_type in('advance','loan','bonus','penalty','absence_deduction','late_deduction','other_deduction')),amount bigint not null check(amount>0),effective_date date not null default current_date,installments int not null default 1 check(installments>0),remaining_amount bigint not null check(remaining_amount>=0),notes text,status text not null default 'active' check(status in('active','settled','cancelled')),created_by uuid,created_at timestamptz not null default now());
create index if not exists hr_financial_items_emp_idx on public.hr_financial_items(tenant_id,branch_id,employee_id,effective_date desc);
create table if not exists public.hr_leave_requests(id uuid primary key default gen_random_uuid(),tenant_id uuid not null references public.tenants(id) on delete cascade,branch_id uuid not null references public.branches(id) on delete cascade,employee_id uuid not null references public.employees(id) on delete cascade,leave_type text not null default 'annual',start_date date not null,end_date date not null,days numeric(6,2) not null check(days>0),reason text,status text not null default 'pending' check(status in('pending','approved','rejected','cancelled')),decided_by uuid,decided_at timestamptz,created_at timestamptz not null default now(),check(end_date>=start_date));
create index if not exists hr_leave_branch_dates_idx on public.hr_leave_requests(tenant_id,branch_id,start_date,end_date);
do $$ declare t text; begin
 foreach t in array array['store_composers','store_composer_parts','surveillance_cameras','surveillance_events','hr_financial_items','hr_leave_requests'] loop
  execute format('alter table public.%I enable row level security',t);
 end loop;
end $$;

-- Store composition is branch-scoped and requires an assigned store-management screen.
create policy store_composers_read on public.store_composers for select to authenticated
using (tenant_id=cx_my_tenant() and (cx_my_role()='cfo' or cx_is_super() or cx_can_branch(branch_id)) and (cx_my_role()='cfo' or cx_is_super() or cx_has_screen('store_builder')));
create policy store_composers_write on public.store_composers for all to authenticated
using (tenant_id=cx_my_tenant() and (cx_my_role()='cfo' or cx_is_super() or cx_can_branch(branch_id)) and (cx_my_role()='cfo' or cx_is_super() or cx_has_screen('store_builder')))
with check (tenant_id=cx_my_tenant() and (cx_my_role()='cfo' or cx_is_super() or cx_can_branch(branch_id)) and (cx_my_role()='cfo' or cx_is_super() or cx_has_screen('store_builder')));
create policy store_composer_parts_read on public.store_composer_parts for select to authenticated
using (tenant_id=cx_my_tenant() and (cx_my_role()='cfo' or cx_is_super() or cx_can_branch(branch_id)) and (cx_my_role()='cfo' or cx_is_super() or cx_has_screen('store_builder')));
create policy store_composer_parts_write on public.store_composer_parts for all to authenticated
using (tenant_id=cx_my_tenant() and (cx_my_role()='cfo' or cx_is_super() or cx_can_branch(branch_id)) and (cx_my_role()='cfo' or cx_is_super() or cx_has_screen('store_builder')))
with check (tenant_id=cx_my_tenant() and (cx_my_role()='cfo' or cx_is_super() or cx_can_branch(branch_id)) and (cx_my_role()='cfo' or cx_is_super() or cx_has_screen('store_builder')));

-- Camera administration is branch-scoped and requires explicit surveillance permission.
create policy surveillance_cameras_read on public.surveillance_cameras for select to authenticated
using (tenant_id=cx_my_tenant() and (cx_my_role()='cfo' or cx_is_super() or cx_can_branch(branch_id)) and (cx_my_role()='cfo' or cx_is_super() or cx_has_screen('surveillance')));
create policy surveillance_cameras_write on public.surveillance_cameras for all to authenticated
using (tenant_id=cx_my_tenant() and (cx_my_role()='cfo' or cx_is_super() or cx_can_branch(branch_id)) and (cx_my_role()='cfo' or cx_is_super() or cx_has_screen('surveillance')))
with check (tenant_id=cx_my_tenant() and (cx_my_role()='cfo' or cx_is_super() or cx_can_branch(branch_id)) and (cx_my_role()='cfo' or cx_is_super() or cx_has_screen('surveillance')));

-- HR financial and leave records require the payroll/HR screen and branch authorization.
create policy hr_financial_items_read on public.hr_financial_items for select to authenticated
using (tenant_id=cx_my_tenant() and (cx_my_role()='cfo' or cx_is_super() or cx_can_branch(branch_id)) and (cx_my_role()='cfo' or cx_is_super() or cx_has_screen('hr_payroll')));
create policy hr_financial_items_write on public.hr_financial_items for all to authenticated
using (tenant_id=cx_my_tenant() and (cx_my_role()='cfo' or cx_is_super() or cx_can_branch(branch_id)) and (cx_my_role()='cfo' or cx_is_super() or cx_has_screen('hr_payroll')))
with check (tenant_id=cx_my_tenant() and (cx_my_role()='cfo' or cx_is_super() or cx_can_branch(branch_id)) and (cx_my_role()='cfo' or cx_is_super() or cx_has_screen('hr_payroll')));
create policy hr_leave_requests_read on public.hr_leave_requests for select to authenticated
using (tenant_id=cx_my_tenant() and (cx_my_role()='cfo' or cx_is_super() or cx_can_branch(branch_id)) and (cx_my_role()='cfo' or cx_is_super() or cx_has_screen('hr_payroll')));
create policy hr_leave_requests_write on public.hr_leave_requests for all to authenticated
using (tenant_id=cx_my_tenant() and (cx_my_role()='cfo' or cx_is_super() or cx_can_branch(branch_id)) and (cx_my_role()='cfo' or cx_is_super() or cx_has_screen('hr_payroll')))
with check (tenant_id=cx_my_tenant() and (cx_my_role()='cfo' or cx_is_super() or cx_can_branch(branch_id)) and (cx_my_role()='cfo' or cx_is_super() or cx_has_screen('hr_payroll')));

revoke all on public.store_composers,public.store_composer_parts,public.surveillance_cameras,public.surveillance_events,public.hr_financial_items,public.hr_leave_requests from anon,authenticated;
grant select,insert,update,delete on public.store_composers,public.store_composer_parts,public.surveillance_cameras to authenticated;
grant select,insert,update on public.hr_financial_items,public.hr_leave_requests to authenticated;
grant select on public.surveillance_events to authenticated;
grant update(status,reviewed_by,reviewed_at) on public.surveillance_events to authenticated;

-- Enforce tenant/branch and parent-child consistency at the database boundary.
create or replace function public.sahla_validate_branch_record()
returns trigger language plpgsql set search_path=public as $$
declare branch_tenant uuid;
begin
 select tenant_id into branch_tenant from public.branches where id=new.branch_id;
 if branch_tenant is null or branch_tenant<>new.tenant_id then
   raise exception 'Branch does not belong to tenant' using errcode='23514';
 end if;
 if tg_table_name in ('hr_financial_items','hr_leave_requests') and not exists(
   select 1 from public.employees e where e.id=(to_jsonb(new)->>'employee_id')::uuid and e.tenant_id=new.tenant_id and e.branch_id=new.branch_id
 ) then raise exception 'Employee does not belong to this tenant and branch' using errcode='23514'; end if;
 if tg_table_name='store_composer_parts' and not exists(
   select 1 from public.store_composers c where c.id=(to_jsonb(new)->>'composer_id')::uuid and c.tenant_id=new.tenant_id and c.branch_id=new.branch_id
 ) then raise exception 'Composer does not belong to this tenant and branch' using errcode='23514'; end if;
 if tg_table_name='store_composer_parts' and not exists(
   select 1 from public.products p join public.store_branch_products sbp on sbp.product_id=p.id and sbp.tenant_id=p.tenant_id and sbp.branch_id=new.branch_id and sbp.is_available=true where p.id=(to_jsonb(new)->>'product_id')::uuid and p.tenant_id=new.tenant_id and p.is_active=true
 ) then raise exception 'Product is not enabled for this branch store' using errcode='23514'; end if;
 if tg_table_name='surveillance_events' and not exists(
   select 1 from public.surveillance_cameras c where c.id=(to_jsonb(new)->>'camera_id')::uuid and c.tenant_id=new.tenant_id and c.branch_id=new.branch_id
 ) then raise exception 'Camera does not belong to this tenant and branch' using errcode='23514'; end if;
 return new;
end $$;
drop trigger if exists sahla_validate_branch_record on public.store_composers;
create trigger sahla_validate_branch_record before insert or update of tenant_id,branch_id on public.store_composers for each row execute function public.sahla_validate_branch_record();
drop trigger if exists sahla_validate_branch_record on public.store_composer_parts;
create trigger sahla_validate_branch_record before insert or update of tenant_id,branch_id,composer_id,product_id on public.store_composer_parts for each row execute function public.sahla_validate_branch_record();
drop trigger if exists sahla_validate_branch_record on public.surveillance_cameras;
create trigger sahla_validate_branch_record before insert or update of tenant_id,branch_id on public.surveillance_cameras for each row execute function public.sahla_validate_branch_record();
drop trigger if exists sahla_validate_branch_record on public.surveillance_events;
create trigger sahla_validate_branch_record before insert or update of tenant_id,branch_id,camera_id on public.surveillance_events for each row execute function public.sahla_validate_branch_record();
drop trigger if exists sahla_validate_branch_record on public.hr_financial_items;
create trigger sahla_validate_branch_record before insert or update of tenant_id,branch_id,employee_id on public.hr_financial_items for each row execute function public.sahla_validate_branch_record();
drop trigger if exists sahla_validate_branch_record on public.hr_leave_requests;
create trigger sahla_validate_branch_record before insert or update of tenant_id,branch_id,employee_id on public.hr_leave_requests for each row execute function public.sahla_validate_branch_record();

-- surveillance_events has SELECT and column-limited UPDATE only; trusted gateway/service owns INSERT.
