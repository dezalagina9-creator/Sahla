-- Enforce screen and branch permissions on stocktake and branch transfers.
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
     if not found or w_kind<>'branch' or bid is null or not public.cx_can_branch(bid) then raise exception 'forbidden_branch'; end if;
   else
     sid:=case when tg_op='DELETE' then old.session_id else new.session_id end;
     select s.warehouse_id,w.branch_id,w.kind into wid,bid,w_kind from public.stocktake_sessions s
     join public.warehouses w on w.id=s.warehouse_id and w.tenant_id=s.tenant_id
     where s.id=sid and s.tenant_id=tid and s.status='open';
     if not found or w_kind<>'branch' or bid is null or not public.cx_can_branch(bid) then raise exception 'forbidden_branch_or_closed_session'; end if;
     if tg_op<>'DELETE' and new.tenant_id<>tid then raise exception 'forbidden_tenant'; end if;
   end if;
 elsif tg_table_name='stock_transfers' then
   if role_name not in ('cfo','branch_manager','storekeeper') or not public.cx_has_screen('warehouses') then raise exception 'forbidden_screen'; end if;
   if new.tenant_id<>tid then raise exception 'forbidden_tenant'; end if;
   if role_name<>'cfo' and (not public.cx_can_branch(new.source_branch_id) or not public.cx_can_branch(new.destination_branch_id)) then raise exception 'forbidden_branch'; end if;
 end if;
 if tg_op='DELETE' then return old; else return new; end if;
end $function$;
drop trigger if exists guard_stocktake_sessions_permissions on public.stocktake_sessions;
create trigger guard_stocktake_sessions_permissions before insert or update on public.stocktake_sessions for each row execute function public.guard_inventory_permissions();
drop trigger if exists guard_stocktake_counts_permissions on public.stocktake_counts;
create trigger guard_stocktake_counts_permissions before insert or update or delete on public.stocktake_counts for each row execute function public.guard_inventory_permissions();
drop trigger if exists guard_stock_transfers_permissions on public.stock_transfers;
create trigger guard_stock_transfers_permissions before insert or update on public.stock_transfers for each row execute function public.guard_inventory_permissions();
revoke all on function public.guard_inventory_permissions() from public,anon,authenticated;

create or replace function public.nv_debt_totals()
returns jsonb language plpgsql stable security definer set search_path=public
as $function$
begin
 if auth.uid() is null or public.cx_my_role() not in ('cfo','accountant','branch_manager','cashier') or not public.cx_has_screen('debts') then raise exception 'forbidden'; end if;
 return jsonb_build_object(
  'receivable',coalesce((select sum(b) from (select c.opening_balance+coalesce((select sum(delta) from public.party_ledger l where l.party_kind='customer' and l.party_id=c.id),0) b from public.customers c where c.tenant_id=public.cx_my_tenant()) q where b>0),0),
  'payable',coalesce((select sum(b) from (select s.opening_balance+coalesce((select sum(delta) from public.party_ledger l where l.party_kind='supplier' and l.party_id=s.id),0) b from public.suppliers s where s.tenant_id=public.cx_my_tenant()) q where b>0),0)
 );
end $function$;
create or replace function public.nv_party_balances(p_kind text,p_q text default null,p_limit integer default 50,p_offset integer default 0)
returns jsonb language sql stable security definer set search_path=public
as $function$
 select coalesce(jsonb_agg(r),'[]'::jsonb) from (
  select x.id,x.name,x.phone,x.opening_balance+coalesce((select sum(l.delta) from public.party_ledger l where l.tenant_id=x.tenant_id and l.party_kind=p_kind and l.party_id=x.id),0) as balance
  from (select id,tenant_id,name,phone,opening_balance from public.customers where p_kind='customer'
        union all select id,tenant_id,name,phone,opening_balance from public.suppliers where p_kind='supplier') x
  where x.tenant_id=public.cx_my_tenant() and public.cx_my_role() in ('cfo','accountant','branch_manager','cashier')
   and public.cx_has_screen('debts') and p_kind in ('customer','supplier')
   and (p_q is null or p_q='' or x.name ilike '%'||p_q||'%')
  order by 4 desc,x.name limit least(greatest(p_limit,1),100) offset greatest(p_offset,0)
 ) r
$function$;
create or replace function public.nv_stock_transfers(p_limit integer default 50)
returns jsonb language plpgsql stable security definer set search_path=public
as $function$
declare tid uuid:=public.cx_my_tenant(); r text:=public.cx_my_role();
begin
 if auth.uid() is null or tid is null or r not in ('cfo','branch_manager','storekeeper') or not public.cx_has_screen('warehouses') then raise exception 'forbidden'; end if;
 return (select coalesce(jsonb_agg(x.payload order by x.created_at desc),'[]'::jsonb) from (
  select t.created_at,jsonb_build_object('id',t.id,'transfer_no',t.transfer_no,'source_branch_id',t.source_branch_id,'source_branch',sb.name,
   'destination_branch_id',t.destination_branch_id,'destination_branch',db.name,'status',t.status,'notes',t.notes,'created_at',t.created_at,'received_at',t.received_at,
   'items',(select coalesce(jsonb_agg(jsonb_build_object('product_id',i.product_id,'product_name',p.name,'qty',i.qty,'unit',p.unit)),'[]'::jsonb)
    from public.stock_transfer_items i join public.products p on p.id=i.product_id where i.transfer_id=t.id)) payload
  from public.stock_transfers t join public.branches sb on sb.id=t.source_branch_id join public.branches db on db.id=t.destination_branch_id
  where t.tenant_id=tid and (r='cfo' or public.cx_can_branch(t.source_branch_id) or public.cx_can_branch(t.destination_branch_id))
  order by t.created_at desc limit greatest(1,least(coalesce(p_limit,50),200))
 ) x);
end $function$;
