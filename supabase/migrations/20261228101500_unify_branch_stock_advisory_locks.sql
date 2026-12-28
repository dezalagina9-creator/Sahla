-- Serialize every branch-level stock decrement/reservation with one branch+product lock.
-- This prevents POS sales, public-store reservations, restaurant recipe deductions,
-- branch transfers, supplier returns, and damage moves from racing one another.
do $migration$
declare
  v_def text;
begin
  select pg_get_functiondef('public.cx_post_sale(jsonb)'::regprocedure) into v_def;
  if position($old$perform pg_advisory_xact_lock(hashtext(v_warehouse::text||':'||v_product::text));$old$ in v_def)=0 then
    raise exception 'cx_post_sale stock lock signature changed; migration aborted';
  end if;
  v_def:=replace(v_def,
    $old$perform pg_advisory_xact_lock(hashtext(v_warehouse::text||':'||v_product::text));$old$,
    $new$perform pg_advisory_xact_lock(hashtext(v_branch::text||':'||v_product::text));$new$);
  execute v_def;

  select pg_get_functiondef('public.nv_create_stock_transfer(uuid,uuid,jsonb,text)'::regprocedure) into v_def;
  if position($old$perform pg_advisory_xact_lock(hashtext(src_wh.id::text||':'||pid::text));$old$ in v_def)=0 then
    raise exception 'nv_create_stock_transfer stock lock signature changed; migration aborted';
  end if;
  v_def:=replace(v_def,
    $old$perform pg_advisory_xact_lock(hashtext(src_wh.id::text||':'||pid::text));$old$,
    $new$perform pg_advisory_xact_lock(hashtext(p_source_branch::text||':'||pid::text));$new$);
  execute v_def;

  select pg_get_functiondef('public.nv_move_to_damaged(uuid,uuid,numeric,text,text)'::regprocedure) into v_def;
  if position($old$perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext(p_source_warehouse::text||':'||p_product::text));$old$ in v_def)=0 then
    raise exception 'nv_move_to_damaged source lock signature changed; migration aborted';
  end if;
  v_def:=replace(v_def,
    $old$perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext(p_source_warehouse::text||':'||p_product::text));$old$,
    $new$perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext(coalesce(v_source.branch_id::text,v_source.id::text)||':'||p_product::text));$new$);

  if position($old$  if not found then
    insert into public.warehouses(tenant_id,branch_id,name,kind)
    values(v_tenant,v_source.branch_id,'هالك - التخلص','damaged')
    returning * into v_damaged;
  end if;
  insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,created_by)$old$ in v_def)=0 then
    raise exception 'nv_move_to_damaged damaged lock insertion point changed; migration aborted';
  end if;
  v_def:=replace(v_def,
    $old$  if not found then
    insert into public.warehouses(tenant_id,branch_id,name,kind)
    values(v_tenant,v_source.branch_id,'هالك - التخلص','damaged')
    returning * into v_damaged;
  end if;
  insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,created_by)$old$,
    $new$  if not found then
    insert into public.warehouses(tenant_id,branch_id,name,kind)
    values(v_tenant,v_source.branch_id,'هالك - التخلص','damaged')
    returning * into v_damaged;
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext(v_damaged.id::text||':'||p_product::text));
  insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,created_by)$new$);
  execute v_def;

  select pg_get_functiondef('public.nv_return_purchase(uuid,jsonb,text,uuid)'::regprocedure) into v_def;
  if position($old$perform pg_advisory_xact_lock(hashtext(o.warehouse_id::text||':'||mov.product_id::text));$old$ in v_def)=0 then
    raise exception 'nv_return_purchase stock lock signature changed; migration aborted';
  end if;
  v_def:=replace(v_def,
    $old$perform pg_advisory_xact_lock(hashtext(o.warehouse_id::text||':'||mov.product_id::text));$old$,
    $new$perform pg_advisory_xact_lock(hashtext(coalesce(w.branch_id::text,o.warehouse_id::text)||':'||mov.product_id::text));$new$);
  execute v_def;
end
$migration$;
