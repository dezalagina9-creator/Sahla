
update public.svc_services s
set duration_min=30
from public.tenants t
where t.id=s.tenant_id and t.code like 'demo-%'
  and t.is_active=false and t.sub_status='trial' and s.duration_min<1;

do $$
begin
  if not exists(select 1 from pg_constraint where conname='svc_services_price_nonnegative') then
    alter table public.svc_services add constraint svc_services_price_nonnegative check(price>=0) not valid;
  end if;
  if not exists(select 1 from pg_constraint where conname='svc_services_duration_positive') then
    alter table public.svc_services add constraint svc_services_duration_positive check(duration_min>=1) not valid;
  end if;
  if not exists(select 1 from pg_constraint where conname='svc_bookings_amounts_valid') then
    alter table public.svc_bookings add constraint svc_bookings_amounts_valid
      check(price>=0 and paid>=0 and paid<=price and amount_due>=0 and amount_due<=price) not valid;
  end if;
  if not exists(select 1 from pg_constraint where conname='svc_bookings_duration_positive') then
    alter table public.svc_bookings add constraint svc_bookings_duration_positive check(duration_min>=1) not valid;
  end if;
end $$;

alter table public.svc_services validate constraint svc_services_price_nonnegative;
alter table public.svc_services validate constraint svc_services_duration_positive;
alter table public.svc_bookings validate constraint svc_bookings_amounts_valid;
alter table public.svc_bookings validate constraint svc_bookings_duration_positive;

CREATE OR REPLACE FUNCTION public.pub_request_booking(p_id uuid, p_service uuid, p_name text, p_phone text, p_at timestamp with time zone, p_note text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s svc_services; c uuid; ph text := regexp_replace(coalesce(p_phone,''), '[^0-9+]', '', 'g'); nm text := btrim(coalesce(p_name,''));
begin
  if not exists (select 1 from public_profiles p join tenants t on t.id = p.tenant_id where p.tenant_id = p_id and p.listed and t.is_active and t.sub_status <> 'expired') then raise exception 'unavailable'; end if;
  if length(nm) < 2 or length(nm) > 80 then raise exception 'bad_name'; end if;
  if length(ph) < 8 or length(ph) > 16 then raise exception 'bad_phone'; end if;
  if p_at is null or p_at < now() - interval '1 hour' or p_at > now() + interval '1 year' then raise exception 'bad_time'; end if;
  if (select count(*) from svc_bookings where tenant_id = p_id and status = 'requested' and request_phone = ph and created_at > now() - interval '1 day') >= 3 then raise exception 'too_many'; end if;
  if (select count(*) from svc_bookings where tenant_id = p_id and status = 'requested' and created_at > now() - interval '1 hour') >= 40 then raise exception 'busy'; end if;
  select * into s from svc_services where id = p_service and tenant_id = p_id and is_active;
  if not found then raise exception 'service_unavailable'; end if;
  select id into c from svc_clients where tenant_id = p_id and phone = ph limit 1;
  if c is null then insert into svc_clients(tenant_id, name, phone, notes) values (p_id, nm, ph, 'من الدليل العام') returning id into c; end if;
  insert into svc_bookings(tenant_id, client_id, service_id, title, starts_at, duration_min, price, status, notes, request_phone)
  values (p_id, c, s.id, coalesce(s.name, 'طلب حجز'), p_at, greatest(5,coalesce(s.duration_min, 30)), coalesce(s.price, 0), 'requested', left(nullif(btrim(coalesce(p_note,'')), ''), 300), ph);
  return 'ok';
end $function$
;
CREATE OR REPLACE FUNCTION public.pub_request_booking2(p_id uuid, p_service uuid, p_name text, p_phone text, p_at timestamp with time zone, p_note text DEFAULT NULL::text, p_details jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s svc_services; c uuid; ph text := regexp_replace(coalesce(p_phone,''), '[^0-9+]', '', 'g'); nm text := btrim(coalesce(p_name,''));
  d jsonb := '{}'::jsonb; k text; val jsonb; n int := 0; ci date; co date; nights int := 1; units int := 1; total bigint := 0; pct int := 0; due bigint := 0; at_ timestamptz := p_at; dur int; bk svc_bookings;
begin
  if not exists (select 1 from public_profiles p join tenants t on t.id = p.tenant_id where p.tenant_id = p_id and p.listed and t.is_active and t.sub_status <> 'expired') then raise exception 'unavailable'; end if;
  if length(nm) < 2 or length(nm) > 80 then raise exception 'bad_name'; end if;
  if length(ph) < 8 or length(ph) > 16 then raise exception 'bad_phone'; end if;
  if (select count(*) from svc_bookings where tenant_id = p_id and status = 'requested' and request_phone = ph and created_at > now() - interval '1 day') >= 3 then raise exception 'too_many'; end if;
  if (select count(*) from svc_bookings where tenant_id = p_id and status = 'requested' and created_at > now() - interval '1 hour') >= 40 then raise exception 'busy'; end if;
  if jsonb_typeof(coalesce(p_details, '{}'::jsonb)) = 'object' then
    for k, val in select key, value from jsonb_each(p_details) loop
      exit when n >= 14;
      if k ~ '^[a-z_]{1,24}$' and jsonb_typeof(val) in ('string','number','boolean') then n := n + 1; d := d || jsonb_build_object(k, left(regexp_replace(val #>> '{}', '[[:cntrl:]]', ' ', 'g'), 160)); end if;
    end loop;
  end if;
  begin
    if coalesce(d->>'checkin','') <> '' then ci := (d->>'checkin')::date; end if;
    if coalesce(d->>'checkout','') <> '' then co := (d->>'checkout')::date; end if;
  exception when others then raise exception 'bad_time'; end;
  if ci is not null then
    if co is null or co <= ci or co - ci > 60 or ci < current_date - 1 or ci > current_date + 365 then raise exception 'bad_time'; end if;
    nights := co - ci; at_ := ((ci + time '14:00') at time zone 'Africa/Cairo');
  else
    if at_ is null or at_ < now() - interval '1 hour' or at_ > now() + interval '1 year' then raise exception 'bad_time'; end if;
  end if;
  if coalesce(d->>'rooms','') ~ '^[0-9]{1,2}$' then units := greatest(1, least(20, (d->>'rooms')::int)); end if;
  if coalesce(d->>'qty','') ~ '^[0-9]{1,2}$' then units := greatest(1, least(20, (d->>'qty')::int)); end if;
  select * into s from svc_services where id = p_service and tenant_id = p_id and is_active;
  if not found then raise exception 'service_unavailable'; end if;
  total := coalesce(s.price, 0) * nights * units;
  select case when p.store->>'deposit_pct' ~ '^[0-9]{1,3}$' then least(100, (p.store->>'deposit_pct')::int) else 0 end into pct from public_profiles p where p.tenant_id = p_id;
  due := round(total * coalesce(pct, 0) / 100.0);
  dur := case when ci is not null then nights * 1440 else greatest(5,coalesce(s.duration_min, 30)) end;
  select id into c from svc_clients where tenant_id = p_id and phone = ph limit 1;
  if c is null then insert into svc_clients(tenant_id, name, phone, notes) values (p_id, nm, ph, 'من الدليل العام') returning id into c; end if;
  insert into svc_bookings(tenant_id, client_id, service_id, title, starts_at, duration_min, price, status, notes, request_phone, details, amount_due, pay_status)
  values (p_id, c, s.id, coalesce(s.name, 'طلب حجز'), at_, dur, total, 'requested', left(nullif(btrim(coalesce(p_note,'')), ''), 300), ph, d, due, case when due > 0 then 'unpaid' else 'none' end)
  returning * into bk;
  return jsonb_build_object('track', bk.track, 'total', total, 'amount_due', due, 'nights', nights, 'units', units, 'deposit_pct', coalesce(pct, 0));
end $function$
;
CREATE OR REPLACE FUNCTION public.svc_create_booking(p_client uuid, p_service uuid, p_starts_at timestamp with time zone, p_notes text, p_initial_paid bigint, p_method text, p_request_key uuid, p_payment_request_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  tid uuid:=public.cx_my_tenant();
  role_name text:=public.cx_my_role();
  s public.svc_services;
  c public.svc_clients;
  existing public.svc_bookings;
  booking_id uuid:=gen_random_uuid();
  initial_paid bigint:=coalesce(p_initial_paid,0);
  payment_result jsonb;
begin
  if auth.uid() is null or tid is null
     or role_name not in ('cfo','branch_manager','cashier','accountant')
     or not public.cx_has_screen('svc_bookings') then
    raise exception 'forbidden';
  end if;
  if p_request_key is null then raise exception 'booking_request_key_required'; end if;
  perform pg_advisory_xact_lock(hashtext('svc-booking-create:'||tid::text||':'||p_request_key::text));
  select * into existing from public.svc_bookings where tenant_id=tid and request_key=p_request_key;
  if found then
    return jsonb_build_object('ok',true,'duplicate',true,'id',existing.id,'price',existing.price,'paid',existing.paid,'status',existing.status);
  end if;
  if p_starts_at is null or p_starts_at<now()-interval '1 hour' or p_starts_at>now()+interval '1 year' then
    raise exception 'bad_booking_time';
  end if;
  if initial_paid<0 then raise exception 'bad_initial_payment'; end if;
  select * into c from public.svc_clients where id=p_client and tenant_id=tid;
  if not found then raise exception 'service_client_not_found'; end if;
  select * into s from public.svc_services where id=p_service and tenant_id=tid and is_active;
  if not found then raise exception 'service_not_found_or_inactive'; end if;
  if initial_paid>s.price then raise exception 'initial_payment_exceeds_service_price'; end if;
  if initial_paid>0 and (p_payment_request_key is null or lower(coalesce(p_method,'')) not in ('cash','bank','wallet')) then
    raise exception 'initial_payment_method_required';
  end if;
  insert into public.svc_bookings(
    id,tenant_id,client_id,service_id,title,starts_at,duration_min,price,paid,status,notes,request_key
  ) values(
    booking_id,tid,c.id,s.id,s.name,p_starts_at,greatest(5,s.duration_min),s.price,0,'booked',
    left(nullif(btrim(p_notes),''),500),p_request_key
  );
  if initial_paid>0 then
    payment_result:=public.svc_record_booking_payment(
      booking_id,initial_paid,lower(p_method),p_payment_request_key,null
    );
  end if;
  return jsonb_build_object('ok',true,'duplicate',false,'id',booking_id,'price',s.price,'paid',initial_paid,'status','booked');
end
$function$
;
