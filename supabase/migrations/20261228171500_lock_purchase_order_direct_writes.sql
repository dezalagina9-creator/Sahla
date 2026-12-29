
create or replace function public.nv_cancel_purchase_order(p_po uuid)
returns text
language plpgsql
security definer
set search_path = public
as $function$
declare
  tid uuid:=public.cx_my_tenant();
  role_name text:=public.cx_my_role();
  o public.purchase_orders;
  w public.warehouses;
begin
  if auth.uid() is null or tid is null
     or role_name not in ('cfo','branch_manager','storekeeper','accountant')
     or not public.cx_has_screen('pur_orders') then
    raise exception 'forbidden';
  end if;
  select * into o from public.purchase_orders
  where id=p_po and tenant_id=tid for update;
  if not found then raise exception 'purchase_order_not_found'; end if;
  if o.status<>'draft' then raise exception 'only_draft_purchase_orders_can_be_cancelled'; end if;
  select * into w from public.warehouses
  where id=o.warehouse_id and tenant_id=tid and kind='branch';
  if not found or w.branch_id is null or not public.cx_can_branch(w.branch_id) then
    raise exception 'forbidden_branch';
  end if;
  update public.purchase_orders set status='cancelled'
  where id=o.id and tenant_id=tid and status='draft';
  if not found then raise exception 'purchase_order_state_changed'; end if;
  return 'ok';
end
$function$;

revoke all on function public.nv_cancel_purchase_order(uuid) from public,anon;
grant execute on function public.nv_cancel_purchase_order(uuid) to authenticated;

revoke insert,update,delete,truncate,references,trigger on public.purchase_orders from public,anon,authenticated;
revoke insert,update,delete,truncate,references,trigger on public.purchase_lines from public,anon,authenticated;
grant select on public.purchase_orders to authenticated;
grant select on public.purchase_lines to authenticated;
