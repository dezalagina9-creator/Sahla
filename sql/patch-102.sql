-- patch-102: verified service-booking reviews, reusing the unified public rating system
alter table public.store_reviews
  add column if not exists service_booking_id uuid references public.svc_bookings(id) on delete restrict;

alter table public.store_reviews drop constraint if exists store_reviews_one_order_source_check;
alter table public.store_reviews add constraint store_reviews_one_order_source_check
  check (num_nonnulls(order_id, store_order_id, service_booking_id) = 1);

alter table public.store_reviews drop constraint if exists store_reviews_one_customer_source_check;
alter table public.store_reviews add constraint store_reviews_one_customer_source_check
  check (
    (service_booking_id is not null and customer_id is null and store_customer_id is null)
    or
    (service_booking_id is null and ((customer_id is not null) <> (store_customer_id is not null)))
  );

create unique index if not exists store_reviews_service_booking_uidx
  on public.store_reviews(service_booking_id) where service_booking_id is not null;

create or replace function public.pub_submit_service_review(
  p_track text, p_phone text, p_rating integer, p_body text default null
) returns jsonb
language plpgsql security definer set search_path=public as $$
declare
  b public.svc_bookings;
  ph text := regexp_replace(coalesce(p_phone,''), '[^0-9+]', '', 'g');
  rid uuid;
begin
  if p_rating is null or p_rating not between 1 and 5 or length(coalesce(p_body,'')) > 1200 then
    raise exception 'bad_review';
  end if;
  if p_track is null or p_track !~ '^[a-f0-9]{32}$' or length(ph) < 8 or length(ph) > 16 then
    raise exception 'booking_verification_failed';
  end if;
  select * into b from public.svc_bookings
   where track=p_track and request_phone=ph
   for update;
  if not found or b.status <> 'done' then
    raise exception 'booking_not_completed_or_phone_mismatch';
  end if;
  insert into public.store_reviews(
    tenant_id, branch_id, order_id, store_order_id, service_booking_id,
    customer_id, store_customer_id, rating, body, status, verified_purchase
  ) values (
    b.tenant_id, null, null, null, b.id,
    null, null, p_rating, nullif(btrim(p_body), ''), 'pending', true
  ) on conflict (service_booking_id) where service_booking_id is not null
    do nothing returning id into rid;
  if rid is null then raise exception 'review_already_exists'; end if;
  return jsonb_build_object('ok',true,'review_id',rid,'status','pending');
end $$;

create or replace function public.svc_pending_reviews()
returns jsonb language plpgsql stable security definer set search_path=public as $$
declare tid uuid := public.cx_my_tenant(); role_name text := public.cx_my_role(); result jsonb;
begin
  if auth.uid() is null or tid is null or role_name not in ('cfo','branch_manager') then
    raise exception 'forbidden';
  end if;
  select coalesce(jsonb_agg(x order by x->>'created_at' desc),'[]'::jsonb)
    into result
  from (
    select jsonb_build_object(
      'id',r.id,'rating',r.rating,'body',r.body,'owner_reply',r.owner_reply,
      'created_at',r.created_at,'booking_title',b.title,
      'customer_name',c.name,'booking_at',b.starts_at
    ) x
    from public.store_reviews r
    join public.svc_bookings b on b.id=r.service_booking_id and b.tenant_id=tid
    left join public.svc_clients c on c.id=b.client_id
    where r.tenant_id=tid and r.status='pending'
    order by r.created_at desc limit 100
  ) q;
  return result;
end $$;

revoke all on function public.pub_submit_service_review(text,text,integer,text) from public;
grant execute on function public.pub_submit_service_review(text,text,integer,text) to anon, authenticated;
revoke all on function public.svc_pending_reviews() from public;
grant execute on function public.svc_pending_reviews() to authenticated;
notify pgrst, 'reload schema';