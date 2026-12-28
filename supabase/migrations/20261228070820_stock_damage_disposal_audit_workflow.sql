create table if not exists public.stock_disposal_events (
 id uuid primary key default gen_random_uuid(),
 tenant_id uuid not null references public.tenants(id),
 product_id uuid null,
 event_type text not null check (event_type in ('moved_to_damaged','destroyed')),
 source_warehouse_id uuid null references public.warehouses(id),
 damaged_warehouse_id uuid null references public.warehouses(id),
 quantity numeric not null check (quantity > 0),
 barcode text null, reason text not null, product_snapshot jsonb not null,
 actor_id uuid null references auth.users(id), created_at timestamptz not null default now()
);
create index if not exists stock_disposal_events_tenant_created_idx on public.stock_disposal_events(tenant_id,created_at desc);
create index if not exists stock_disposal_events_product_idx on public.stock_disposal_events(tenant_id,product_id,created_at desc);
alter table public.stock_disposal_events enable row level security;
drop policy if exists stock_disposal_events_read_own on public.stock_disposal_events;
create policy stock_disposal_events_read_own on public.stock_disposal_events for select to authenticated
 using (tenant_id=public.cx_my_tenant() and public.cx_has_screen('stock'));
revoke insert,update,delete,truncate,references,trigger on public.stock_disposal_events from anon,authenticated;
grant select on public.stock_disposal_events to authenticated;

create or replace function public.nv_move_to_damaged(p_product uuid,p_source_warehouse uuid,p_qty numeric,p_reason text default null,p_barcode text default null)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_tenant uuid:=public.cx_my_tenant(); v_role text:=public.cx_my_role(); v_source public.warehouses; v_damaged public.warehouses; v_product public.products; v_available numeric; v_reason text:=left(coalesce(nullif(btrim(p_reason),''),'نقل إلى مخزن الهالك'),500);
begin
 if auth.uid() is null or v_tenant is null or v_role not in ('cfo','branch_manager','storekeeper') or not public.cx_has_screen('stock') then raise exception 'forbidden'; end if;
 if p_qty is null or p_qty<=0 then raise exception 'invalid_quantity'; end if;
 select * into v_source from public.warehouses where id=p_source_warehouse and tenant_id=v_tenant for update;
 if not found or v_source.kind='damaged' then raise exception 'invalid_source_warehouse'; end if;
 if v_source.branch_id is null then if v_role<>'cfo' then raise exception 'forbidden_branch'; end if;
 elsif v_role<>'cfo' and not public.cx_can_branch(v_source.branch_id) then raise exception 'forbidden_branch'; end if;
 select * into v_product from public.products where id=p_product and tenant_id=v_tenant for update;
 if not found then raise exception 'product_not_found'; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext(p_source_warehouse::text||':'||p_product::text));
 select coalesce(sum(m.qty),0) into v_available from public.stock_movements m where m.tenant_id=v_tenant and m.warehouse_id=p_source_warehouse and m.product_id=p_product;
 if p_qty>greatest(v_available,0) then raise exception 'insufficient_stock'; end if;
 select * into v_damaged from public.warehouses where tenant_id=v_tenant and kind='damaged' and branch_id is not distinct from v_source.branch_id order by name limit 1 for update;
 if not found then insert into public.warehouses(tenant_id,branch_id,name,kind) values(v_tenant,v_source.branch_id,'هالك - التخلص','damaged') returning * into v_damaged; end if;
 insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,created_by)
 values(gen_random_uuid(),v_tenant,p_source_warehouse,p_product,-p_qty,'damage',v_reason,auth.uid()),(gen_random_uuid(),v_tenant,v_damaged.id,p_product,p_qty,'damage',v_reason,auth.uid());
 insert into public.stock_disposal_events(tenant_id,product_id,event_type,source_warehouse_id,damaged_warehouse_id,quantity,barcode,reason,product_snapshot,actor_id)
 values(v_tenant,p_product,'moved_to_damaged',p_source_warehouse,v_damaged.id,p_qty,nullif(left(btrim(coalesce(p_barcode,'')),80),''),v_reason,
 jsonb_build_object('id',v_product.id,'sku',v_product.sku,'name',v_product.name,'unit',v_product.unit,'category',v_product.category,'price',v_product.price,'cost',v_product.cost,'tax_rate',v_product.tax_rate,'barcode',nullif(left(btrim(coalesce(p_barcode,'')),80),'')),auth.uid());
 return jsonb_build_object('ok',true,'damaged_warehouse_id',v_damaged.id,'warehouse_name',v_damaged.name,'quantity',p_qty);
end; $$;

create or replace function public.nv_destroy_damaged(p_product uuid,p_damaged_warehouse uuid,p_qty numeric,p_reason text default null,p_barcode text default null)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_tenant uuid:=public.cx_my_tenant(); v_role text:=public.cx_my_role(); v_wh public.warehouses; v_product public.products; v_available numeric; v_total numeric; v_reason text:=left(coalesce(nullif(btrim(p_reason),''),'إعدام نهائي للهالك'),500);
begin
 if auth.uid() is null or v_tenant is null or v_role not in ('cfo','branch_manager','storekeeper') or not public.cx_has_screen('stock') then raise exception 'forbidden'; end if;
 if p_qty is null or p_qty<=0 then raise exception 'invalid_quantity'; end if;
 select * into v_wh from public.warehouses where id=p_damaged_warehouse and tenant_id=v_tenant and kind='damaged' for update;
 if not found then raise exception 'damaged_warehouse_not_found'; end if;
 if v_wh.branch_id is null then if v_role<>'cfo' then raise exception 'forbidden_branch'; end if;
 elsif v_role<>'cfo' and not public.cx_can_branch(v_wh.branch_id) then raise exception 'forbidden_branch'; end if;
 select * into v_product from public.products where id=p_product and tenant_id=v_tenant for update;
 if not found then raise exception 'product_not_found'; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext(p_damaged_warehouse::text||':'||p_product::text));
 select coalesce(sum(m.qty),0) into v_available from public.stock_movements m where m.tenant_id=v_tenant and m.warehouse_id=p_damaged_warehouse and m.product_id=p_product;
 if p_qty>greatest(v_available,0) then raise exception 'insufficient_damaged_stock'; end if;
 insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,created_by) values(gen_random_uuid(),v_tenant,p_damaged_warehouse,p_product,-p_qty,'destroy',v_reason,auth.uid());
 insert into public.stock_disposal_events(tenant_id,product_id,event_type,source_warehouse_id,damaged_warehouse_id,quantity,barcode,reason,product_snapshot,actor_id)
 values(v_tenant,p_product,'destroyed',null,p_damaged_warehouse,p_qty,nullif(left(btrim(coalesce(p_barcode,'')),80),''),v_reason,
 jsonb_build_object('id',v_product.id,'sku',v_product.sku,'name',v_product.name,'unit',v_product.unit,'category',v_product.category,'price',v_product.price,'cost',v_product.cost,'tax_rate',v_product.tax_rate,'barcode',nullif(left(btrim(coalesce(p_barcode,'')),80),'')),auth.uid());
 select coalesce(sum(m.qty),0) into v_total from public.stock_movements m where m.tenant_id=v_tenant and m.product_id=p_product;
 if v_total<=0 and not exists(select 1 from public.store_stock_reservations r where r.tenant_id=v_tenant and r.product_id=p_product and r.status='reserved') then
  update public.products set is_active=false,is_public=false,updated_at=now() where id=p_product and tenant_id=v_tenant;
  delete from public.store_branch_products where tenant_id=v_tenant and product_id=p_product;
 end if;
 return jsonb_build_object('ok',true,'destroyed_quantity',p_qty,'remaining_damaged_quantity',greatest(v_available-p_qty,0),'product_archived',(v_total-p_qty)<=0);
end; $$;
revoke all on function public.nv_move_to_damaged(uuid,uuid,numeric,text,text) from public,anon;
revoke all on function public.nv_destroy_damaged(uuid,uuid,numeric,text,text) from public,anon;
grant execute on function public.nv_move_to_damaged(uuid,uuid,numeric,text,text) to authenticated;
grant execute on function public.nv_destroy_damaged(uuid,uuid,numeric,text,text) to authenticated;