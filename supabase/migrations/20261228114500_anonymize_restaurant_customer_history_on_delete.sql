-- Preserve invoice/order/audit history while removing the customer's personal data.
create or replace function public.rs_delete_customer_secure(p_customer uuid,p_pin text)
returns jsonb
language plpgsql
security definer
set search_path to 'public','extensions'
as $function$
declare
  c public.rest_customers;
  lim public.rest_customer_auth_limits;
  failures integer;
begin
  if p_customer is null or p_pin !~ '^[0-9]{4,8}$' then
    return jsonb_build_object('error','bad_input');
  end if;
  select * into c from public.rest_customers where token=p_customer for update;
  if not found then return jsonb_build_object('error','invalid_customer_session'); end if;

  insert into public.rest_customer_auth_limits(tenant_id,phone)
  values(c.tenant_id,c.phone) on conflict(tenant_id,phone) do nothing;
  select * into lim from public.rest_customer_auth_limits
  where tenant_id=c.tenant_id and phone=c.phone for update;
  if lim.blocked_until is not null and lim.blocked_until>now() then
    return jsonb_build_object('error','auth_rate_limited');
  end if;

  if c.pin_hash is null or c.pin_hash<>crypt(p_pin,c.pin_hash) then
    failures:=case when lim.window_started_at<now()-interval '15 minutes' then 1 else lim.failed_attempts+1 end;
    update public.rest_customer_auth_limits
    set failed_attempts=case when failures>=5 then 0 else failures end,
        window_started_at=case when lim.window_started_at<now()-interval '15 minutes' then now() else lim.window_started_at end,
        blocked_until=case when failures>=5 then now()+interval '15 minutes' else null end,
        updated_at=now()
    where tenant_id=c.tenant_id and phone=c.phone;
    return jsonb_build_object('error','wrong_pin');
  end if;

  -- Keep accounting/order rows and ratings, but detach the identity and erase copied PII.
  update public.rest_orders
  set customer_id=null,customer_name='عميل محذوف',phone=null,address=null,lat=null,lng=null,
      notes=null,receipt_image_url=null,delivery_qr_hash=null,delivery_qr_expires_at=null,updated_at=now()
  where customer_id=c.id and tenant_id=c.tenant_id;

  update public.store_reviews
  set customer_id=null,body=null,owner_reply=null,updated_at=now()
  where customer_id=c.id and tenant_id=c.tenant_id;

  delete from public.delivery_confirm_sessions where customer_id=c.id;
  delete from public.rest_customers where id=c.id and tenant_id=c.tenant_id;
  delete from public.rest_customer_auth_limits where tenant_id=c.tenant_id and phone=c.phone;
  return jsonb_build_object('ok',true,'history_preserved',true,'personal_data_anonymized',true);
end
$function$;
