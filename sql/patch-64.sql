-- patch-64: release reserved store stock whenever an order cannot post inventory or is cancelled
create or replace function public.store_release_unpostable_reservations()
returns trigger language plpgsql security definer set search_path=public as $$
begin
  if new.status='cancelled'
     or new.inventory_posting_status in ('no_warehouse','pending_product','insufficient_stock') then
    update public.store_stock_reservations
    set status='released',updated_at=now()
    where order_id=new.id and status='reserved';
  end if;
  return new;
end $$;
revoke all on function public.store_release_unpostable_reservations() from public,anon,authenticated;
drop trigger if exists store_release_unpostable_reservations_trg on public.store_orders;
create trigger store_release_unpostable_reservations_trg
after update of status,inventory_posting_status on public.store_orders
for each row execute function public.store_release_unpostable_reservations();
