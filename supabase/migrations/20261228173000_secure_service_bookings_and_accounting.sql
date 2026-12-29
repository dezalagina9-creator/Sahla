
alter table public.svc_bookings add column if not exists request_key uuid;
create unique index if not exists svc_bookings_request_key_uidx
  on public.svc_bookings(tenant_id,request_key) where request_key is not null;

create table if not exists public.svc_booking_payments (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  booking_id uuid not null references public.svc_bookings(id) on delete restrict,
  amount bigint not null check (amount>0),
  method text not null check (method in ('cash','bank','wallet')),
  reference text,
  request_key uuid not null,
  created_by uuid,
  created_at timestamptz not null default now(),
  unique (tenant_id,request_key)
);
create index if not exists svc_booking_payments_booking_idx
  on public.svc_booking_payments(tenant_id,booking_id,created_at desc);
alter table public.svc_booking_payments enable row level security;
revoke all on public.svc_booking_payments from public,anon,authenticated;

create or replace function public.svc_record_booking_payment(
  p_booking uuid,
  p_amount bigint,
  p_method text,
  p_request_key uuid,
  p_reference text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  tid uuid:=public.cx_my_tenant();
  role_name text:=public.cx_my_role();
  b public.svc_bookings;
  existing public.svc_booking_payments;
  payment_id uuid:=gen_random_uuid();
  cash_account uuid;
  bank_account uuid;
  advances_account uuid;
  receivable_account uuid;
  credit_account uuid;
  seq bigint;
  journal_id uuid:=gen_random_uuid();
  entry_no text;
  new_paid bigint;
begin
  if auth.uid() is null or tid is null
     or role_name not in ('cfo','branch_manager','cashier','accountant')
     or not public.cx_has_screen('svc_bookings') then
    raise exception 'forbidden';
  end if;
  if p_request_key is null or p_amount is null or p_amount<=0
     or lower(coalesce(p_method,'')) not in ('cash','bank','wallet') then
    raise exception 'bad_service_booking_payment';
  end if;
  perform pg_advisory_xact_lock(hashtext('svc-booking-payment:'||tid::text||':'||p_request_key::text));
  select * into existing from public.svc_booking_payments
  where tenant_id=tid and request_key=p_request_key;
  if found then
    return jsonb_build_object('ok',true,'duplicate',true,'payment_id',existing.id,'amount',existing.amount);
  end if;
  select * into b from public.svc_bookings
  where id=p_booking and tenant_id=tid for update;
  if not found or b.status not in ('booked','done') then raise exception 'service_booking_not_payable'; end if;
  if p_amount>b.price-b.paid then raise exception 'payment_exceeds_booking_balance'; end if;
  new_paid:=b.paid+p_amount;
  insert into public.svc_booking_payments(id,tenant_id,booking_id,amount,method,reference,request_key,created_by)
  values(payment_id,tid,b.id,p_amount,lower(p_method),left(nullif(btrim(p_reference),''),160),p_request_key,auth.uid());

  perform public.finance_seed_chart_for_tenant(tid);
  select id into cash_account from public.finance_accounts where tenant_id=tid and code='1110';
  select id into bank_account from public.finance_accounts where tenant_id=tid and code='1120';
  select id into advances_account from public.finance_accounts where tenant_id=tid and code='2400';
  select id into receivable_account from public.finance_accounts where tenant_id=tid and code='1200';
  credit_account:=case when b.status='done' then receivable_account else advances_account end;
  if cash_account is null or bank_account is null or credit_account is null then raise exception 'account_chart_incomplete'; end if;

  insert into public.tenant_counters(tenant_id,name,value) values(tid,'finance_auto_journal',1)
  on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
  entry_no:='SVC-PAY-'||lpad(seq::text,7,'0');
  insert into public.finance_journals(
    id,tenant_id,branch_id,entry_no,entry_date,description,source_type,source_id,idempotency_key,
    status,total_debit,total_credit,created_by,posted_by,posted_at
  ) values(
    journal_id,tid,null,entry_no,now()::date,'تحصيل دفعة حجز خدمة '||b.title,
    'svc_booking_payment',payment_id,'svc_booking_payment:'||payment_id::text,
    'posted',p_amount,p_amount,auth.uid(),auth.uid(),now()
  );
  insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
  values(tid,journal_id,case when lower(p_method)='cash' then cash_account else bank_account end,p_amount,0,'تحصيل نقدي / بنكي لخدمة');
  insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
  values(tid,journal_id,credit_account,0,p_amount,
    case when b.status='done' then 'تخفيض مستحقات العميل عن خدمة منفذة' else 'دفعة مقدمة لحجز خدمة' end);

  update public.svc_bookings
  set paid=new_paid,
      pay_method=lower(p_method),
      pay_ref=left(nullif(btrim(p_reference),''),160),
      pay_status=case when amount_due>0 and new_paid>=amount_due then 'paid' else pay_status end
  where id=b.id and tenant_id=tid;
  return jsonb_build_object('ok',true,'duplicate',false,'payment_id',payment_id,'amount',p_amount,'paid',new_paid,'remaining',b.price-new_paid,'journal_id',journal_id,'entry_no',entry_no);
end
$function$;

create or replace function public.svc_create_booking(
  p_client uuid,
  p_service uuid,
  p_starts_at timestamptz,
  p_notes text,
  p_initial_paid bigint,
  p_method text,
  p_request_key uuid,
  p_payment_request_key uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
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
    booking_id,tid,c.id,s.id,s.name,p_starts_at,s.duration_min,s.price,0,'booked',
    left(nullif(btrim(p_notes),''),500),p_request_key
  );
  if initial_paid>0 then
    payment_result:=public.svc_record_booking_payment(
      booking_id,initial_paid,lower(p_method),p_payment_request_key,null
    );
  end if;
  return jsonb_build_object('ok',true,'duplicate',false,'id',booking_id,'price',s.price,'paid',initial_paid,'status','booked');
end
$function$;

create or replace function public.svc_update_booking_status(p_booking uuid,p_status text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  tid uuid:=public.cx_my_tenant();
  role_name text:=public.cx_my_role();
  b public.svc_bookings;
  advances_account uuid;
  receivable_account uuid;
  revenue_account uuid;
  seq bigint;
  jid uuid:=gen_random_uuid();
  entry_no text;
  due_amount bigint;
begin
  if auth.uid() is null or tid is null
     or role_name not in ('cfo','branch_manager','cashier','accountant')
     or not public.cx_has_screen('svc_bookings') then
    raise exception 'forbidden';
  end if;
  if p_status not in ('booked','done','cancelled','no_show') then raise exception 'bad_booking_status'; end if;
  select * into b from public.svc_bookings where id=p_booking and tenant_id=tid for update;
  if not found then raise exception 'service_booking_not_found'; end if;
  if b.status in ('done','cancelled','no_show') then
    if b.status=p_status then return jsonb_build_object('ok',true,'duplicate',true,'status',b.status); end if;
    raise exception 'service_booking_is_terminal';
  end if;
  if b.status='requested' and p_status not in ('booked','cancelled') then raise exception 'invalid_booking_transition'; end if;
  if b.status='booked' and p_status not in ('done','cancelled','no_show') then raise exception 'invalid_booking_transition'; end if;
  if p_status='cancelled' and b.paid>0 then raise exception 'booking_refund_required_before_cancellation'; end if;

  if p_status='done' and b.price>0 then
    perform public.finance_seed_chart_for_tenant(tid);
    select id into advances_account from public.finance_accounts where tenant_id=tid and code='2400';
    select id into receivable_account from public.finance_accounts where tenant_id=tid and code='1200';
    select id into revenue_account from public.finance_accounts where tenant_id=tid and code='4200';
    if advances_account is null or receivable_account is null or revenue_account is null then raise exception 'account_chart_incomplete'; end if;
    due_amount:=greatest(0,b.price-b.paid);
    insert into public.tenant_counters(tenant_id,name,value) values(tid,'finance_auto_journal',1)
    on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
    entry_no:='SVC-DONE-'||lpad(seq::text,7,'0');
    insert into public.finance_journals(
      id,tenant_id,branch_id,entry_no,entry_date,description,source_type,source_id,idempotency_key,
      status,total_debit,total_credit,created_by,posted_by,posted_at
    ) values(
      jid,tid,null,entry_no,now()::date,'إثبات إيراد خدمة منفذة '||b.title,
      'svc_booking_complete',b.id,'svc_booking_complete:'||b.id::text,
      'posted',b.price,b.price,auth.uid(),auth.uid(),now()
    );
    if b.paid>0 then
      insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
      values(tid,jid,advances_account,b.paid,0,'تسوية الدفعات المقدمة للحجز');
    end if;
    if due_amount>0 then
      insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
      values(tid,jid,receivable_account,due_amount,0,'مستحق على العميل عن الخدمة المنفذة');
    end if;
    insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
    values(tid,jid,revenue_account,0,b.price,'إيراد خدمة منفذة');
  end if;
  update public.svc_bookings set status=p_status where id=b.id and tenant_id=tid;
  return jsonb_build_object('ok',true,'duplicate',false,'status',p_status);
end
$function$;

create or replace function public.svc_manage_review(p_review uuid,p_status text,p_reply text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  tid uuid:=public.cx_my_tenant();
  role_name text:=public.cx_my_role();
  rv public.store_reviews;
begin
  if auth.uid() is null or tid is null
     or role_name not in ('cfo','branch_manager')
     or not public.cx_has_screen('svc_bookings') then
    raise exception 'forbidden';
  end if;
  if p_status not in ('published','rejected','pending') or length(coalesce(p_reply,''))>1200 then
    raise exception 'bad_review_status';
  end if;
  select * into rv from public.store_reviews
  where id=p_review and tenant_id=tid and service_booking_id is not null
  for update;
  if not found then raise exception 'service_review_not_found'; end if;
  update public.store_reviews set status=p_status,owner_reply=nullif(btrim(p_reply),''),updated_at=now()
  where id=p_review and tenant_id=tid;
  return jsonb_build_object('ok',true,'status',p_status);
end
$function$;

CREATE OR REPLACE FUNCTION public.svc_pending_reviews()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare tid uuid := public.cx_my_tenant(); role_name text := public.cx_my_role(); result jsonb;
begin
  if auth.uid() is null or tid is null or role_name not in ('cfo','branch_manager') or not public.cx_has_screen('svc_bookings') then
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
end $function$
;

revoke all on function public.svc_record_booking_payment(uuid,bigint,text,uuid,text) from public,anon;
revoke all on function public.svc_create_booking(uuid,uuid,timestamptz,text,bigint,text,uuid,uuid) from public,anon;
revoke all on function public.svc_update_booking_status(uuid,text) from public,anon;
revoke all on function public.svc_manage_review(uuid,text,text) from public,anon;
grant execute on function public.svc_record_booking_payment(uuid,bigint,text,uuid,text) to authenticated;
grant execute on function public.svc_create_booking(uuid,uuid,timestamptz,text,bigint,text,uuid,uuid) to authenticated;
grant execute on function public.svc_update_booking_status(uuid,text) to authenticated;
grant execute on function public.svc_manage_review(uuid,text,text) to authenticated;

revoke insert,update,delete on public.svc_bookings from public,anon,authenticated;
grant select on public.svc_bookings to authenticated;
