create or replace function public.mfg_save_bom(p_bom_id uuid,p_name text,p_finished_product_id uuid,p_items jsonb,p_notes text default null,p_is_active boolean default true)
returns jsonb language plpgsql security definer set search_path=public
as $$
declare tid uuid:=public.mfg_guard('manufacturing_bom'); v_bom public.production_boms; v_item jsonb; v_pid uuid; v_count integer:=0;
begin
 if length(trim(coalesce(p_name,''))) not between 2 and 140 then raise exception 'invalid_bom_name'; end if;
 if p_items is null or jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) not between 1 and 100 then raise exception 'invalid_bom_items'; end if;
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

create or replace function public.mfg_start_order(p_order_id uuid)
returns jsonb language plpgsql security definer set search_path=public
as $$
declare tid uuid:=public.mfg_guard('manufacturing'); r text:=public.cx_my_role(); v_order public.production_orders; i record; v_available numeric; v_name text; v_reserved numeric;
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
  select coalesce(sum(s.qty),0) into v_reserved from public.store_stock_reservations s where s.tenant_id=tid and s.warehouse_id=v_order.raw_warehouse_id and s.product_id=i.component_product_id and s.status='reserved';
  v_available:=v_available-v_reserved;
  if v_available<i.qty_required then select name into v_name from public.products where id=i.component_product_id and tenant_id=tid; raise exception 'insufficient_material:% available=% required=%',v_name,v_available,i.qty_required; end if;
  insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by) values(gen_random_uuid(),tid,v_order.raw_warehouse_id,i.component_product_id,-i.qty_required,'production_issue','صرف خامات لأمر إنتاج '||v_order.order_no,v_order.id,auth.uid());
  update public.production_order_items set qty_issued=qty_required where id=i.id;
 end loop;
 update public.production_orders set status='in_progress',started_by=auth.uid(),started_at=now() where id=v_order.id returning * into v_order;
 insert into public.production_order_events(tenant_id,order_id,from_status,to_status,note,actor_id) values(tid,v_order.id,'approved','in_progress','بدء صرف الخامات والإنتاج',auth.uid());
 return jsonb_build_object('id',v_order.id,'status',v_order.status);
end $$;

create or replace function public.mfg_cancel_order(p_order_id uuid,p_reason text default null)
returns jsonb language plpgsql security definer set search_path=public
as $$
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