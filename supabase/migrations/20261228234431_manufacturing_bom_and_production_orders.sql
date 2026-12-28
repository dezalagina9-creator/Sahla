-- Manufacturing BOMs, production orders, stock issue/output and costing.
create table if not exists public.production_boms (
 id uuid primary key default gen_random_uuid(), tenant_id uuid not null references public.tenants(id) on delete cascade,
 finished_product_id uuid not null references public.products(id), name text not null, version integer not null default 1 check(version>0),
 notes text, is_active boolean not null default true, created_by uuid references auth.users(id), created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(), unique(tenant_id,finished_product_id,version), check(length(trim(name)) between 2 and 140)
);
create index if not exists production_boms_tenant_active_idx on public.production_boms(tenant_id,is_active,updated_at desc);
create table if not exists public.production_bom_items (
 id uuid primary key default gen_random_uuid(), tenant_id uuid not null references public.tenants(id) on delete cascade,
 bom_id uuid not null references public.production_boms(id) on delete cascade, component_product_id uuid not null references public.products(id),
 qty_per_unit numeric(18,4) not null check(qty_per_unit>0), scrap_pct numeric(7,3) not null default 0 check(scrap_pct between 0 and 100),
 created_at timestamptz not null default now(), unique(bom_id,component_product_id)
);
create index if not exists production_bom_items_bom_idx on public.production_bom_items(tenant_id,bom_id);
create table if not exists public.production_orders (
 id uuid primary key default gen_random_uuid(), tenant_id uuid not null references public.tenants(id) on delete cascade,
 branch_id uuid references public.branches(id), bom_id uuid not null references public.production_boms(id),
 finished_product_id uuid not null references public.products(id), order_no text not null,
 raw_warehouse_id uuid not null references public.warehouses(id), finished_warehouse_id uuid not null references public.warehouses(id),
 planned_qty numeric(18,4) not null check(planned_qty>0), produced_qty numeric(18,4) not null default 0 check(produced_qty>=0),
 status text not null default 'draft' check(status in ('draft','approved','in_progress','completed','cancelled')), due_at timestamptz,
 material_cost bigint not null default 0 check(material_cost>=0), labor_cost bigint not null default 0 check(labor_cost>=0),
 other_cost bigint not null default 0 check(other_cost>=0), total_cost bigint not null default 0 check(total_cost>=0),
 unit_cost bigint not null default 0 check(unit_cost>=0), notes text, created_by uuid references auth.users(id),
 approved_by uuid references auth.users(id), started_by uuid references auth.users(id), completed_by uuid references auth.users(id),
 created_at timestamptz not null default now(), approved_at timestamptz, started_at timestamptz, completed_at timestamptz,
 unique(tenant_id,order_no)
);
create index if not exists production_orders_tenant_status_idx on public.production_orders(tenant_id,status,created_at desc);
create index if not exists production_orders_branch_idx on public.production_orders(tenant_id,branch_id,created_at desc);
create table if not exists public.production_order_items (
 id uuid primary key default gen_random_uuid(), tenant_id uuid not null references public.tenants(id) on delete cascade,
 order_id uuid not null references public.production_orders(id) on delete cascade, component_product_id uuid not null references public.products(id),
 qty_required numeric(18,4) not null check(qty_required>0), qty_issued numeric(18,4) not null default 0 check(qty_issued>=0),
 unit_cost bigint not null default 0 check(unit_cost>=0), line_cost bigint not null default 0 check(line_cost>=0), unique(order_id,component_product_id)
);
create index if not exists production_order_items_order_idx on public.production_order_items(tenant_id,order_id);
create table if not exists public.production_order_events (
 id uuid primary key default gen_random_uuid(), tenant_id uuid not null references public.tenants(id) on delete cascade,
 order_id uuid not null references public.production_orders(id) on delete cascade, from_status text, to_status text not null,
 note text, actor_id uuid references auth.users(id), created_at timestamptz not null default now()
);
create index if not exists production_order_events_order_idx on public.production_order_events(tenant_id,order_id,created_at);
alter table public.production_boms enable row level security;
alter table public.production_bom_items enable row level security;
alter table public.production_orders enable row level security;
alter table public.production_order_items enable row level security;
alter table public.production_order_events enable row level security;
revoke all on public.production_boms,public.production_bom_items,public.production_orders,public.production_order_items,public.production_order_events from public,anon,authenticated;

create or replace function public.mfg_guard(p_screen text) returns uuid language plpgsql stable security definer set search_path=public as $$
declare tid uuid:=public.cx_my_tenant(); r text:=public.cx_my_role(); ok boolean;
begin
 if auth.uid() is null or tid is null or r not in ('cfo','branch_manager') or p_screen not in ('manufacturing','manufacturing_bom') or not public.cx_has_screen(p_screen) then raise exception 'forbidden'; end if;
 select exists(select 1 from public.tenants t where t.id=tid and t.is_active and t.sub_status<>'expired' and t.business_type in ('small_factory','factory','manufacturing') and (t.engines is null or 'manufacturing'=any(t.engines)) and (t.modules is null or 'manufacturing'=any(t.modules))) into ok;
 if not ok then raise exception 'manufacturing_not_enabled'; end if; return tid;
end $$;

create or replace function public.mfg_list_boms() returns jsonb language plpgsql stable security definer set search_path=public as $$
declare tid uuid:=public.mfg_guard('manufacturing_bom');
begin
 return (select coalesce(jsonb_agg(jsonb_build_object('id',b.id,'name',b.name,'finished_product_id',b.finished_product_id,'finished_product_name',p.name,'finished_product_sku',p.sku,'finished_unit',p.unit,'version',b.version,'notes',b.notes,'is_active',b.is_active,'updated_at',b.updated_at,
 'items',(select coalesce(jsonb_agg(jsonb_build_object('product_id',i.component_product_id,'product_name',cp.name,'sku',cp.sku,'unit',cp.unit,'qty_per_unit',i.qty_per_unit,'scrap_pct',i.scrap_pct) order by cp.name),'[]'::jsonb) from public.production_bom_items i join public.products cp on cp.id=i.component_product_id where i.tenant_id=tid and i.bom_id=b.id)) order by b.updated_at desc),'[]'::jsonb) from public.production_boms b join public.products p on p.id=b.finished_product_id where b.tenant_id=tid);
end $$;

create or replace function public.mfg_save_bom(p_bom_id uuid,p_name text,p_finished_product_id uuid,p_items jsonb,p_notes text default null,p_is_active boolean default true)
returns jsonb language plpgsql security definer set search_path=public as $$
declare tid uuid:=public.mfg_guard('manufacturing_bom'); v_bom public.production_boms; v_item jsonb; v_pid uuid; v_count integer:=0;
begin
 if length(trim(coalesce(p_name,''))) not between 2 and 140 then raise exception 'invalid_bom_name'; end if;
 if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)<1 or jsonb_array_length(p_items)>100 then raise exception 'invalid_bom_items'; end if;
 if not exists(select 1 from public.products p where p.id=p_finished_product_id and p.tenant_id=tid and p.is_active) then raise exception 'finished_product_not_found'; end if;
 if exists(select 1 from jsonb_array_elements(p_items) x where coalesce(x->>'product_id','')='' or coalesce((x->>'qty_per_unit')::numeric,0)<=0 or coalesce((x->>'scrap_pct')::numeric,0)<0 or coalesce((x->>'scrap_pct')::numeric,0)>100) then raise exception 'invalid_bom_item'; end if;
 if exists(select 1 from jsonb_array_elements(p_items) x group by x->>'product_id' having count(*)>1) then raise exception 'duplicate_bom_component'; end if;
 if exists(select 1 from jsonb_array_elements(p_items) x left join public.products p on p.id=(x->>'product_id')::uuid and p.tenant_id=tid and p.is_active where p.id is null or p.id=p_finished_product_id) then raise exception 'invalid_component_product'; end if;
 if p_bom_id is null then
  insert into public.production_boms(tenant_id,finished_product_id,name,notes,is_active,created_by) values(tid,p_finished_product_id,trim(p_name),nullif(trim(coalesce(p_notes,'')),''),coalesce(p_is_active,true),auth.uid()) returning * into v_bom;
 else
  update public.production_boms set finished_product_id=p_finished_product_id,name=trim(p_name),notes=nullif(trim(coalesce(p_notes,'')),''),is_active=coalesce(p_is_active,true),version=version+1,updated_at=now() where id=p_bom_id and tenant_id=tid returning * into v_bom;
  if not found then raise exception 'bom_not_found'; end if;
 end if;
 delete from public.production_bom_items where tenant_id=tid and bom_id=v_bom.id;
 for v_item in select value from jsonb_array_elements(p_items) loop
  v_pid:=(v_item->>'product_id')::uuid;
  insert into public.production_bom_items(tenant_id,bom_id,component_product_id,qty_per_unit,scrap_pct) values(tid,v_bom.id,v_pid,(v_item->>'qty_per_unit')::numeric,coalesce((v_item->>'scrap_pct')::numeric,0));
  v_count:=v_count+1;
 end loop;
 return jsonb_build_object('id',v_bom.id,'version',v_bom.version,'items_count',v_count);
end $$;

create or replace function public.mfg_list_orders(p_limit integer default 100) returns jsonb language plpgsql stable security definer set search_path=public as $$
declare tid uuid:=public.mfg_guard('manufacturing'); r text:=public.cx_my_role();
begin
 return (select coalesce(jsonb_agg(x.payload order by x.created_at desc),'[]'::jsonb) from (
  select o.created_at,jsonb_build_object('id',o.id,'order_no',o.order_no,'branch_id',o.branch_id,'branch_name',br.name,'bom_id',o.bom_id,'bom_name',b.name,'finished_product_id',o.finished_product_id,'finished_product_name',fp.name,'finished_unit',fp.unit,'raw_warehouse_id',o.raw_warehouse_id,'raw_warehouse_name',rw.name,'finished_warehouse_id',o.finished_warehouse_id,'finished_warehouse_name',fw.name,'planned_qty',o.planned_qty,'produced_qty',o.produced_qty,'status',o.status,'due_at',o.due_at,'material_cost',o.material_cost,'labor_cost',o.labor_cost,'other_cost',o.other_cost,'total_cost',o.total_cost,'unit_cost',o.unit_cost,'notes',o.notes,'created_at',o.created_at,
   'items',(select coalesce(jsonb_agg(jsonb_build_object('product_id',i.component_product_id,'product_name',cp.name,'sku',cp.sku,'unit',cp.unit,'qty_required',i.qty_required,'qty_issued',i.qty_issued,'unit_cost',i.unit_cost,'line_cost',i.line_cost) order by cp.name),'[]'::jsonb) from public.production_order_items i join public.products cp on cp.id=i.component_product_id where i.tenant_id=tid and i.order_id=o.id)) payload
  from public.production_orders o join public.production_boms b on b.id=o.bom_id join public.products fp on fp.id=o.finished_product_id join public.warehouses rw on rw.id=o.raw_warehouse_id join public.warehouses fw on fw.id=o.finished_warehouse_id left join public.branches br on br.id=o.branch_id
  where o.tenant_id=tid and (r='cfo' or public.cx_can_branch(o.branch_id)) order by o.created_at desc limit greatest(1,least(coalesce(p_limit,100),300))
 ) x);
end $$;

create or replace function public.mfg_create_order(p_bom_id uuid,p_branch_id uuid,p_raw_warehouse_id uuid,p_finished_warehouse_id uuid,p_planned_qty numeric,p_due_at timestamptz default null,p_notes text default null)
returns jsonb language plpgsql security definer set search_path=public as $$
declare tid uuid:=public.mfg_guard('manufacturing'); r text:=public.cx_my_role(); v_bom public.production_boms; v_raw public.warehouses; v_finished public.warehouses; v_order public.production_orders; v_has_branches boolean;
begin
 if p_planned_qty is null or p_planned_qty<=0 or p_planned_qty>100000000 then raise exception 'invalid_planned_quantity'; end if;
 select has_branches into v_has_branches from public.tenants where id=tid;
 if v_has_branches and p_branch_id is null then raise exception 'branch_required'; end if;
 if p_branch_id is not null and (not exists(select 1 from public.branches b where b.id=p_branch_id and b.tenant_id=tid and b.is_active) or (r<>'cfo' and not public.cx_can_branch(p_branch_id))) then raise exception 'forbidden_branch'; end if;
 select * into v_bom from public.production_boms where id=p_bom_id and tenant_id=tid and is_active for share;
 if not found then raise exception 'bom_not_found_or_inactive'; end if;
 select * into v_raw from public.warehouses w where w.id=p_raw_warehouse_id and w.tenant_id=tid and w.kind not in ('damaged','transit','returns') and (w.branch_id is not distinct from p_branch_id or (w.branch_id is null and p_branch_id is not null and r='cfo'));
 if not found then raise exception 'invalid_raw_warehouse'; end if;
 select * into v_finished from public.warehouses w where w.id=p_finished_warehouse_id and w.tenant_id=tid and w.kind not in ('damaged','transit','returns') and (w.branch_id is not distinct from p_branch_id or (w.branch_id is null and p_branch_id is not null and r='cfo'));
 if not found then raise exception 'invalid_finished_warehouse'; end if;
 insert into public.production_orders(tenant_id,branch_id,bom_id,finished_product_id,order_no,raw_warehouse_id,finished_warehouse_id,planned_qty,due_at,notes,created_by)
 values(tid,p_branch_id,v_bom.id,v_bom.finished_product_id,'MFG-'||to_char(now(),'YYMMDD')||'-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,6)),v_raw.id,v_finished.id,p_planned_qty,p_due_at,nullif(trim(coalesce(p_notes,'')),''),auth.uid()) returning * into v_order;
 insert into public.production_order_items(tenant_id,order_id,component_product_id,qty_required,unit_cost,line_cost)
 select tid,v_order.id,i.component_product_id,round(p_planned_qty*i.qty_per_unit*(1+i.scrap_pct/100),4),coalesce(p.cost,0),greatest(0,round(p_planned_qty*i.qty_per_unit*(1+i.scrap_pct/100)*coalesce(p.cost,0)))::bigint
 from public.production_bom_items i join public.products p on p.id=i.component_product_id where i.tenant_id=tid and i.bom_id=v_bom.id;
 update public.production_orders o set material_cost=(select coalesce(sum(i.line_cost),0) from public.production_order_items i where i.order_id=v_order.id) where o.id=v_order.id returning * into v_order;
 insert into public.production_order_events(tenant_id,order_id,from_status,to_status,note,actor_id) values(tid,v_order.id,null,'draft','إنشاء أمر الإنتاج',auth.uid());
 return jsonb_build_object('id',v_order.id,'order_no',v_order.order_no,'status',v_order.status,'material_cost',v_order.material_cost);
end $$;

create or replace function public.mfg_approve_order(p_order_id uuid) returns jsonb language plpgsql security definer set search_path=public as $$
declare tid uuid:=public.mfg_guard('manufacturing'); r text:=public.cx_my_role(); v_order public.production_orders;
begin
 select * into v_order from public.production_orders where id=p_order_id and tenant_id=tid for update;
 if not found then raise exception 'production_order_not_found'; end if;
 if v_order.branch_id is not null and r<>'cfo' and not public.cx_can_branch(v_order.branch_id) then raise exception 'forbidden_branch'; end if;
 if v_order.status<>'draft' then raise exception 'invalid_order_status'; end if;
 update public.production_orders set status='approved',approved_by=auth.uid(),approved_at=now() where id=v_order.id returning * into v_order;
 insert into public.production_order_events(tenant_id,order_id,from_status,to_status,note,actor_id) values(tid,v_order.id,'draft','approved','اعتماد أمر الإنتاج',auth.uid());
 return jsonb_build_object('id',v_order.id,'status',v_order.status);
end $$;

create or replace function public.mfg_start_order(p_order_id uuid) returns jsonb language plpgsql security definer set search_path=public as $$
declare tid uuid:=public.mfg_guard('manufacturing'); r text:=public.cx_my_role(); v_order public.production_orders; i record; v_available numeric; v_name text;
begin
 select * into v_order from public.production_orders where id=p_order_id and tenant_id=tid for update;
 if not found then raise exception 'production_order_not_found'; end if;
 if v_order.branch_id is not null and r<>'cfo' and not public.cx_can_branch(v_order.branch_id) then raise exception 'forbidden_branch'; end if;
 if v_order.status<>'approved' then raise exception 'invalid_order_status'; end if;
 perform 1 from public.warehouses where id=v_order.raw_warehouse_id and tenant_id=tid for update;
 for i in select * from public.production_order_items where tenant_id=tid and order_id=v_order.id order by component_product_id loop
  perform pg_advisory_xact_lock(hashtextextended(v_order.raw_warehouse_id::text||':'||i.component_product_id::text,0));
  perform 1 from public.products where id=i.component_product_id and tenant_id=tid for update;
  select coalesce(sum(m.qty),0) into v_available from public.stock_movements m where m.tenant_id=tid and m.warehouse_id=v_order.raw_warehouse_id and m.product_id=i.component_product_id;
  if v_available<i.qty_required then select name into v_name from public.products where id=i.component_product_id and tenant_id=tid; raise exception 'insufficient_material:% available=% required=%',v_name,v_available,i.qty_required; end if;
  insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by) values(gen_random_uuid(),tid,v_order.raw_warehouse_id,i.component_product_id,-i.qty_required,'production_issue','صرف خامات لأمر إنتاج '||v_order.order_no,v_order.id,auth.uid());
  update public.production_order_items set qty_issued=qty_required where id=i.id;
 end loop;
 update public.production_orders set status='in_progress',started_by=auth.uid(),started_at=now() where id=v_order.id returning * into v_order;
 insert into public.production_order_events(tenant_id,order_id,from_status,to_status,note,actor_id) values(tid,v_order.id,'approved','in_progress','بدء صرف الخامات والإنتاج',auth.uid());
 return jsonb_build_object('id',v_order.id,'status',v_order.status);
end $$;

create or replace function public.mfg_complete_order(p_order_id uuid,p_produced_qty numeric,p_labor_cost bigint default 0,p_other_cost bigint default 0)
returns jsonb language plpgsql security definer set search_path=public as $$
declare tid uuid:=public.mfg_guard('manufacturing'); r text:=public.cx_my_role(); v_order public.production_orders; v_material bigint; v_total bigint; v_unit bigint; v_existing_qty numeric; v_old_cost bigint; v_new_cost bigint;
begin
 select * into v_order from public.production_orders where id=p_order_id and tenant_id=tid for update;
 if not found then raise exception 'production_order_not_found'; end if;
 if v_order.branch_id is not null and r<>'cfo' and not public.cx_can_branch(v_order.branch_id) then raise exception 'forbidden_branch'; end if;
 if v_order.status<>'in_progress' then raise exception 'invalid_order_status'; end if;
 if p_produced_qty is null or p_produced_qty<=0 or p_produced_qty>v_order.planned_qty then raise exception 'invalid_produced_quantity'; end if;
 if coalesce(p_labor_cost,0)<0 or coalesce(p_other_cost,0)<0 then raise exception 'invalid_production_cost'; end if;
 select coalesce(sum(line_cost),0) into v_material from public.production_order_items where tenant_id=tid and order_id=v_order.id;
 v_total:=v_material+coalesce(p_labor_cost,0)+coalesce(p_other_cost,0); v_unit:=round(v_total/p_produced_qty)::bigint;
 perform pg_advisory_xact_lock(hashtextextended(v_order.finished_warehouse_id::text||':'||v_order.finished_product_id::text,0));
 select coalesce(sum(qty),0) into v_existing_qty from public.warehouse_stock where tenant_id=tid and product_id=v_order.finished_product_id;
 select cost into v_old_cost from public.products where id=v_order.finished_product_id and tenant_id=tid for update;
 insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by) values(gen_random_uuid(),tid,v_order.finished_warehouse_id,v_order.finished_product_id,p_produced_qty,'production_output','إضافة منتج تام من أمر إنتاج '||v_order.order_no,v_order.id,auth.uid());
 if v_existing_qty>0 and coalesce(v_old_cost,0)>0 then v_new_cost:=round(((v_existing_qty*v_old_cost)+(p_produced_qty*v_unit))/(v_existing_qty+p_produced_qty))::bigint; else v_new_cost:=v_unit; end if;
 update public.products set cost=v_new_cost,updated_at=now() where id=v_order.finished_product_id and tenant_id=tid;
 update public.production_orders set status='completed',produced_qty=p_produced_qty,material_cost=v_material,labor_cost=coalesce(p_labor_cost,0),other_cost=coalesce(p_other_cost,0),total_cost=v_total,unit_cost=v_unit,completed_by=auth.uid(),completed_at=now() where id=v_order.id returning * into v_order;
 insert into public.production_order_events(tenant_id,order_id,from_status,to_status,note,actor_id) values(tid,v_order.id,'in_progress','completed','إتمام الإنتاج وإضافة المنتج التام للمخزون',auth.uid());
 return jsonb_build_object('id',v_order.id,'status',v_order.status,'produced_qty',v_order.produced_qty,'material_cost',v_material,'labor_cost',v_order.labor_cost,'other_cost',v_order.other_cost,'total_cost',v_total,'unit_cost',v_unit,'updated_product_cost',v_new_cost);
end $$;

create or replace function public.mfg_cancel_order(p_order_id uuid,p_reason text default null) returns jsonb language plpgsql security definer set search_path=public as $$
declare tid uuid:=public.mfg_guard('manufacturing'); r text:=public.cx_my_role(); v_order public.production_orders; v_from text;
begin
 select * into v_order from public.production_orders where id=p_order_id and tenant_id=tid for update;
 if not found then raise exception 'production_order_not_found'; end if;
 if v_order.branch_id is not null and r<>'cfo' and not public.cx_can_branch(v_order.branch_id) then raise exception 'forbidden_branch'; end if;
 if v_order.status not in ('draft','approved') then raise exception 'cannot_cancel_after_production_started'; end if;
 v_from:=v_order.status;
 update public.production_orders set status='cancelled' where id=v_order.id returning * into v_order;
 insert into public.production_order_events(tenant_id,order_id,from_status,to_status,note,actor_id) values(tid,v_order.id,v_from,'cancelled',nullif(left(trim(coalesce(p_reason,'')),300),''),auth.uid());
 return jsonb_build_object('id',v_order.id,'status',v_order.status);
end $$;

revoke all on function public.mfg_guard(text) from public,anon;
revoke all on function public.mfg_list_boms() from public,anon;
revoke all on function public.mfg_save_bom(uuid,text,uuid,jsonb,text,boolean) from public,anon;
revoke all on function public.mfg_list_orders(integer) from public,anon;
revoke all on function public.mfg_create_order(uuid,uuid,uuid,uuid,numeric,timestamptz,text) from public,anon;
revoke all on function public.mfg_approve_order(uuid) from public,anon;
revoke all on function public.mfg_start_order(uuid) from public,anon;
revoke all on function public.mfg_complete_order(uuid,numeric,bigint,bigint) from public,anon;
revoke all on function public.mfg_cancel_order(uuid,text) from public,anon;
grant execute on function public.mfg_guard(text) to authenticated;
grant execute on function public.mfg_list_boms() to authenticated;
grant execute on function public.mfg_save_bom(uuid,text,uuid,jsonb,text,boolean) to authenticated;
grant execute on function public.mfg_list_orders(integer) to authenticated;
grant execute on function public.mfg_create_order(uuid,uuid,uuid,uuid,numeric,timestamptz,text) to authenticated;
grant execute on function public.mfg_approve_order(uuid) to authenticated;
grant execute on function public.mfg_start_order(uuid) to authenticated;
grant execute on function public.mfg_complete_order(uuid,numeric,bigint,bigint) to authenticated;
grant execute on function public.mfg_cancel_order(uuid,text) to authenticated;
