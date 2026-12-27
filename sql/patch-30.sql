-- patch-30: idempotent order and paid-purchase analytics events
create unique index if not exists store_events_order_event_unique
  on public.store_events(tenant_id,session_hash,event_type)
  where event_type in ('order_placed','purchase');

create or replace function public.store_capture_order_event() returns trigger
language plpgsql security definer set search_path=public
as $$
declare vhash text := md5(coalesce(new.customer_id::text,new.track_token));
begin
  if tg_op='INSERT' then
    insert into public.store_events(tenant_id,branch_id,event_type,visitor_hash,session_hash,device_type)
    values(new.tenant_id,new.branch_id,'order_placed',vhash,md5(new.track_token),'unknown')
    on conflict do nothing;
  elsif tg_op='UPDATE' and new.payment_status='paid' and old.payment_status is distinct from 'paid' then
    insert into public.store_events(tenant_id,branch_id,event_type,visitor_hash,session_hash,device_type)
    values(new.tenant_id,new.branch_id,'purchase',vhash,md5(new.track_token),'unknown')
    on conflict do nothing;
  end if;
  return new;
end $$;

drop trigger if exists rest_orders_store_analytics on public.rest_orders;
create trigger rest_orders_store_analytics
after insert or update of payment_status on public.rest_orders
for each row execute function public.store_capture_order_event();

revoke all on function public.store_capture_order_event() from public,anon,authenticated;
