create or replace function public.mfg_cancel_order(p_order_id uuid,p_reason text default null)
returns jsonb language plpgsql security definer set search_path=public
as $$
declare tid uuid:=public.mfg_guard('manufacturing'); r text:=public.cx_my_role(); v_order public.production_orders; v_from text; i record;
begin
 select * into v_order from public.production_orders where id=p_order_id and tenant_id=tid for update;
 if not found then raise exception 'production_order_not_found'; end if;
 if v_order.branch_id is not null and r<>'cfo' and not public.cx_can_branch(v_order.branch_id) then raise exception 'forbidden_branch'; end if;
 if v_order.status not in ('draft','approved','in_progress') then raise exception 'invalid_order_status'; end if;
 v_from:=v_order.status;
 if v_from='in_progress' then
  for i in select * from public.production_order_items where tenant_id=tid and order_id=v_order.id and qty_issued>0 order by component_product_id loop
   insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by)
   values(gen_random_uuid(),tid,v_order.raw_warehouse_id,i.component_product_id,i.qty_issued,'production_return','إرجاع خامات من أمر إنتاج ملغي '||v_order.order_no||' — '||left(coalesce(p_reason,''),200),v_order.id,auth.uid());
  end loop;
 end if;
 update public.production_orders set status='cancelled' where id=v_order.id returning * into v_order;
 insert into public.production_order_events(tenant_id,order_id,from_status,to_status,note,actor_id) values(tid,v_order.id,v_from,'cancelled',nullif(left(trim(coalesce(p_reason,'')),300),''),auth.uid());
 return jsonb_build_object('id',v_order.id,'status',v_order.status);
end $$;