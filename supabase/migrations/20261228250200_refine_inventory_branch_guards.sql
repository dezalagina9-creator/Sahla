create or replace function public.guard_inventory_permissions()
returns trigger language plpgsql security definer set search_path=public
as $function$
declare tid uuid:=public.cx_my_tenant(); role_name text:=public.cx_my_role(); wid uuid; bid uuid; w_kind text; sid uuid;
begin
 if auth.uid() is null then if tg_op='DELETE' then return old; else return new; end if; end if;
 if tg_table_name in ('stocktake_sessions','stocktake_counts') then
  if role_name not in ('cfo','branch_manager','storekeeper','accountant') or not public.cx_has_screen('stocktake') then raise exception 'forbidden_screen'; end if;
  if tg_table_name='stocktake_sessions' then
   if new.tenant_id<>tid then raise exception 'forbidden_tenant'; end if;
   select branch_id,kind into bid,w_kind from public.warehouses where id=new.warehouse_id and tenant_id=tid;
   if not found or w_kind='transit' or bid is null or not public.cx_can_branch(bid) then raise exception 'forbidden_branch'; end if;
  else
   sid:=case when tg_op='DELETE' then old.session_id else new.session_id end;
   select s.warehouse_id,w.branch_id,w.kind into wid,bid,w_kind from public.stocktake_sessions s join public.warehouses w on w.id=s.warehouse_id and w.tenant_id=s.tenant_id
   where s.id=sid and s.tenant_id=tid and s.status='open';
   if not found or w_kind='transit' or bid is null or not public.cx_can_branch(bid) then raise exception 'forbidden_branch_or_closed_session'; end if;
   if tg_op<>'DELETE' and new.tenant_id<>tid then raise exception 'forbidden_tenant'; end if;
  end if;
 elsif tg_table_name='stock_transfers' then
  if role_name not in ('cfo','branch_manager','storekeeper') or not public.cx_has_screen('warehouses') then raise exception 'forbidden_screen'; end if;
  if new.tenant_id<>tid then raise exception 'forbidden_tenant'; end if;
  if role_name<>'cfo' then
   if tg_op='INSERT' and (not public.cx_can_branch(new.source_branch_id) or not public.cx_can_branch(new.destination_branch_id)) then raise exception 'forbidden_branch'; end if;
   if tg_op='UPDATE' and not public.cx_can_branch(new.destination_branch_id) then raise exception 'forbidden_branch'; end if;
  end if;
 end if;
 if tg_op='DELETE' then return old; else return new; end if;
end $function$;
