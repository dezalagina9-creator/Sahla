create or replace function public.mtn_list_assets()
returns jsonb language plpgsql stable security definer set search_path=public
as $$
declare tid uuid; r text:=public.cx_my_role();
begin
 if public.cx_has_screen('maintenance_assets') then tid:=public.mtn_guard('maintenance_assets'); else tid:=public.mtn_guard('maintenance_orders'); end if;
 return (select coalesce(jsonb_agg(jsonb_build_object('id',a.id,'branch_id',a.branch_id,'branch_name',b.name,'asset_tag',a.asset_tag,'name',a.name,'category',a.category,'serial_number',a.serial_number,'model',a.model,'location',a.location,'purchase_date',a.purchase_date,'warranty_until',a.warranty_until,'status',a.status,'notes',a.notes,'created_at',a.created_at,'open_orders',(select count(*) from public.maintenance_orders o where o.tenant_id=tid and o.asset_id=a.id and o.status in ('draft','approved','in_progress'))) order by a.name),'[]'::jsonb) from public.maintenance_assets a left join public.branches b on b.id=a.branch_id where a.tenant_id=tid and (r='cfo' or public.cx_can_branch(a.branch_id)));
end $$;

create or replace function public.mtn_save_asset(p_asset_id uuid,p_branch_id uuid,p_asset_tag text,p_name text,p_category text default null,p_serial_number text default null,p_model text default null,p_location text default null,p_purchase_date date default null,p_warranty_until date default null,p_notes text default null)
returns jsonb language plpgsql security definer set search_path=public
as $$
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
  if exists(select 1 from public.maintenance_orders o where o.tenant_id=tid and o.asset_id=p_asset_id and o.branch_id is distinct from p_branch_id) then raise exception 'asset_branch_locked_by_history'; end if;
  update public.maintenance_assets set branch_id=p_branch_id,asset_tag=trim(p_asset_tag),name=trim(p_name),category=nullif(trim(coalesce(p_category,'')),''),serial_number=nullif(trim(coalesce(p_serial_number,'')),''),model=nullif(trim(coalesce(p_model,'')),''),location=nullif(trim(coalesce(p_location,'')),''),purchase_date=p_purchase_date,warranty_until=p_warranty_until,notes=nullif(trim(coalesce(p_notes,'')),''),updated_at=now()
  where id=p_asset_id and tenant_id=tid and (r='cfo' or public.cx_can_branch(branch_id)) returning * into v;
  if not found then raise exception 'asset_not_found'; end if;
 end if;
 return jsonb_build_object('id',v.id,'asset_tag',v.asset_tag,'name',v.name);
end $$;