CREATE OR REPLACE FUNCTION public.mfg_complete_order(
  p_order_id uuid,
  p_material_actual jsonb,
  p_produced_qty numeric,
  p_labor_cost bigint DEFAULT 0,
  p_other_cost bigint DEFAULT 0,
  p_other_payment_account_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
declare
 tid uuid:=public.mfg_guard('manufacturing');
 r text:=public.cx_my_role();
 v_order public.production_orders;
 i record;
 item jsonb;
 used_qty numeric;
 delta numeric;
 avail numeric;
 reserved numeric;
 pname text;
 v_material bigint:=0;
 v_total bigint;
 v_unit bigint;
 v_existing_qty numeric;
 v_old_cost bigint;
 v_new_cost bigint;
 inventory_acc uuid;
 wages_acc uuid;
 other_acc uuid;
 seq bigint;
 jid uuid;
begin
 select * into v_order from public.production_orders where id=p_order_id and tenant_id=tid for update;
 if not found then raise exception 'production_order_not_found'; end if;
 if v_order.branch_id is not null and r<>'cfo' and not public.cx_can_branch(v_order.branch_id) then raise exception 'forbidden_branch'; end if;
 if v_order.status='completed' then
  return jsonb_build_object('id',v_order.id,'status',v_order.status,'total_cost',v_order.total_cost,'unit_cost',v_order.unit_cost,'journal_id',v_order.journal_id,'duplicate',true);
 end if;
 if v_order.status<>'in_progress' then raise exception 'invalid_order_status'; end if;
 if p_produced_qty is null or p_produced_qty<=0 or p_produced_qty>v_order.planned_qty then raise exception 'invalid_produced_quantity'; end if;
 if coalesce(p_labor_cost,0)<0 or coalesce(p_other_cost,0)<0 then raise exception 'invalid_production_cost'; end if;
 if p_material_actual is null or jsonb_typeof(p_material_actual) is distinct from 'array' then raise exception 'actual_materials_required'; end if;
 if exists(select 1 from jsonb_array_elements(p_material_actual) x group by x->>'product_id' having count(*)>1) then raise exception 'duplicate_actual_material'; end if;
 if exists(
   select 1 from jsonb_array_elements(p_material_actual) x
   left join public.production_order_items oi
     on oi.order_id=v_order.id and oi.component_product_id=(x->>'product_id')::uuid
   where oi.id is null or coalesce((x->>'qty_used')::numeric,0)<0
 ) then raise exception 'invalid_actual_material'; end if;
 for i in
   select * from public.production_order_items
   where tenant_id=tid and order_id=v_order.id
   order by component_product_id for update
 loop
  select value into item from jsonb_array_elements(p_material_actual)
   where value->>'product_id'=i.component_product_id::text;
  used_qty:=coalesce((item->>'qty_used')::numeric,0);
  if used_qty>100000000 then raise exception 'actual_material_quantity_too_large'; end if;
  delta:=used_qty-i.qty_issued;
  if delta>0 then
   perform pg_advisory_xact_lock(hashtextextended(v_order.raw_warehouse_id::text||':'||i.component_product_id::text,0));
   select coalesce(sum(qty),0) into avail from public.stock_movements
    where tenant_id=tid and warehouse_id=v_order.raw_warehouse_id and product_id=i.component_product_id;
   select coalesce(sum(qty),0) into reserved from public.store_stock_reservations
    where tenant_id=tid and warehouse_id=v_order.raw_warehouse_id and product_id=i.component_product_id and status='reserved';
   avail:=avail-reserved;
   if avail<delta then
    select name into pname from public.products where id=i.component_product_id;
    raise exception 'insufficient_extra_material:% available=% required=%',pname,avail,delta;
   end if;
   insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by)
   values(gen_random_uuid(),tid,v_order.raw_warehouse_id,i.component_product_id,-delta,'production_issue',
    'صرف خامات إضافية لأمر إنتاج '||v_order.order_no,v_order.id,auth.uid());
  elsif delta<0 then
   insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by)
   values(gen_random_uuid(),tid,v_order.raw_warehouse_id,i.component_product_id,-delta,'production_return',
    'إرجاع خامات غير مستخدمة لأمر إنتاج '||v_order.order_no,v_order.id,auth.uid());
  end if;
  update public.production_order_items
   set qty_issued=greatest(i.qty_issued,used_qty),
       qty_used=used_qty,
       qty_returned=greatest(0,greatest(i.qty_issued,used_qty)-used_qty),
       line_cost=round(used_qty*i.unit_cost)::bigint
   where id=i.id;
  v_material:=v_material+round(used_qty*i.unit_cost)::bigint;
 end loop;
 v_total:=v_material+coalesce(p_labor_cost,0)+coalesce(p_other_cost,0);
 v_unit:=round(v_total/p_produced_qty)::bigint;

 -- Serialize finished-product cost recalculation across every warehouse.
 -- Lock the product row before reading the tenant-wide stock quantity so a
 -- concurrent completion cannot calculate its weighted average from stale stock.
 perform pg_advisory_xact_lock(hashtextextended(tid::text||':mfg-finished:'||v_order.finished_product_id::text,0));
 perform 1 from public.products
  where id=v_order.finished_product_id and tenant_id=tid
  for update;
 if not found then raise exception 'finished_product_not_found'; end if;
 select coalesce(sum(qty),0) into v_existing_qty
  from public.warehouse_stock
  where tenant_id=tid and product_id=v_order.finished_product_id;
 select cost into v_old_cost
  from public.products
  where id=v_order.finished_product_id and tenant_id=tid;
 insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by)
 values(gen_random_uuid(),tid,v_order.finished_warehouse_id,v_order.finished_product_id,p_produced_qty,
  'production_output','إضافة منتج تام من أمر إنتاج '||v_order.order_no,v_order.id,auth.uid());
 if v_existing_qty>0 and coalesce(v_old_cost,0)>0 then
  v_new_cost:=round(((v_existing_qty*v_old_cost)+(p_produced_qty*v_unit))/(v_existing_qty+p_produced_qty))::bigint;
 else
  v_new_cost:=v_unit;
 end if;
 update public.products set cost=v_new_cost,updated_at=now()
  where id=v_order.finished_product_id and tenant_id=tid;

 jid:=null;
 if v_total>0 then
  perform public.finance_ensure_chart();
  select id into inventory_acc from public.finance_accounts
   where tenant_id=tid and code='1300' and is_active and not is_group and allow_manual_entry;
  select id into wages_acc from public.finance_accounts
   where tenant_id=tid and code='2300' and is_active and not is_group and allow_manual_entry;
  if coalesce(p_other_cost,0)>0 then
   select id into other_acc from public.finance_accounts
    where tenant_id=tid
      and id=coalesce(p_other_payment_account_id,(select id from public.finance_accounts where tenant_id=tid and code='1110'))
      and code in ('1110','1120') and is_active and not is_group and allow_manual_entry;
   if other_acc is null then raise exception 'invalid_other_payment_account'; end if;
  end if;
  if inventory_acc is null or (coalesce(p_labor_cost,0)>0 and wages_acc is null) then
   raise exception 'manufacturing_chart_accounts_missing';
  end if;
  insert into public.tenant_counters(tenant_id,name,value) values(tid,'finance_journal',1)
   on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
  jid:=gen_random_uuid();
  insert into public.finance_journals(
   id,tenant_id,branch_id,entry_no,entry_date,description,source_type,source_id,
   idempotency_key,status,total_debit,total_credit,created_by,posted_by,posted_at
  )
  values(jid,tid,v_order.branch_id,'JE-'||lpad(seq::text,7,'0'),current_date,
   'تكلفة أمر إنتاج '||v_order.order_no,'production',v_order.id,
   'production:'||v_order.id::text,'posted',v_total,v_total,auth.uid(),auth.uid(),now());
  insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
   values(tid,jid,inventory_acc,v_total,0,'إضافة المنتج التام للمخزون بالتكلفة');
  if v_material>0 then
   insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
    values(tid,jid,inventory_acc,0,v_material,'صرف خامات من المخزون للإنتاج');
  end if;
  if coalesce(p_labor_cost,0)>0 then
   insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
    values(tid,jid,wages_acc,0,p_labor_cost,'أجور تشغيل الإنتاج');
  end if;
  if coalesce(p_other_cost,0)>0 then
   insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
    values(tid,jid,other_acc,0,p_other_cost,'مصروفات تشغيل الإنتاج');
  end if;
 end if;
 update public.production_orders
  set status='completed',produced_qty=p_produced_qty,material_cost=v_material,
      labor_cost=coalesce(p_labor_cost,0),other_cost=coalesce(p_other_cost,0),
      total_cost=v_total,unit_cost=v_unit,journal_id=jid,
      completed_by=auth.uid(),completed_at=now()
  where id=v_order.id returning * into v_order;
 insert into public.production_order_events(tenant_id,order_id,from_status,to_status,note,actor_id)
 values(tid,v_order.id,'in_progress','completed',
  'إتمام الإنتاج وإضافة المنتج التام وترحيل التكلفة',auth.uid());
 return jsonb_build_object('id',v_order.id,'status',v_order.status,'produced_qty',v_order.produced_qty,
  'material_cost',v_material,'labor_cost',v_order.labor_cost,'other_cost',v_order.other_cost,
  'total_cost',v_total,'unit_cost',v_unit,'updated_product_cost',v_new_cost,'journal_id',jid);
end
$function$;

REVOKE ALL ON FUNCTION public.mfg_complete_order(uuid,jsonb,numeric,bigint,bigint,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mfg_complete_order(uuid,jsonb,numeric,bigint,bigint,uuid) TO authenticated;
