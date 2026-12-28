drop policy if exists stock_disposal_events_read_own on public.stock_disposal_events;
create policy stock_disposal_events_read_own on public.stock_disposal_events for select to authenticated
using (tenant_id=public.cx_my_tenant() and public.cx_has_screen('stock') and (
 public.cx_my_role()='cfo' or exists(select 1 from public.warehouses w
 where w.id=coalesce(stock_disposal_events.damaged_warehouse_id,stock_disposal_events.source_warehouse_id)
 and w.tenant_id=stock_disposal_events.tenant_id and w.branch_id is not null and public.cx_can_branch(w.branch_id))
));
create or replace function public.nv_strip_disposal_cost()
returns trigger language plpgsql set search_path='' as $$
begin new.product_snapshot:=new.product_snapshot-'cost'; return new; end; $$;
drop trigger if exists stock_disposal_events_strip_cost on public.stock_disposal_events;
create trigger stock_disposal_events_strip_cost before insert or update of product_snapshot on public.stock_disposal_events
for each row execute function public.nv_strip_disposal_cost();