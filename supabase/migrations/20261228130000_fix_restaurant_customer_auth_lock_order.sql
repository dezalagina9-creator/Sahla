-- Keep restaurant customer authentication and deletion on the same lock order.
-- rs_customer_auth locks (tenant_id, phone) before updating rest_customers.
-- Deletion must acquire that same auth-limit lock before locking the customer row.

create or replace function public.rs_delete_customer_secure(p_customer uuid, p_pin text)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'extensions'
as $function$
declare
  c public.rest_customers;
  lim public.rest_customer_auth_limits;
  v_customer_id uuid;
  v_tenant_id uuid;
  v_phone text;
  failures integer;
begin
  if p_customer is null or p_pin is null or p_pin !~ '^[0-9]{4,8}$' then
    return jsonb_build_object('error','bad_input');
  end if;

  -- Initial lookup is intentionally unlocked. The session token identifies
  -- the customer, but the auth-limit row is always locked first.
  select * into c
  from public.rest_customers
  where token=p_customer;
  if not found then
    return jsonb_build_object('error','invalid_customer_session');
  end if;

  v_customer_id := c.id;
  v_tenant_id := c.tenant_id;
  v_phone := c.phone;

  insert into public.rest_customer_auth_limits(tenant_id,phone)
  values(v_tenant_id,v_phone)
  on conflict(tenant_id,phone) do nothing;

  select * into lim
  from public.rest_customer_auth_limits
  where tenant_id=v_tenant_id and phone=v_phone
  for update;

  -- Re-check the token after acquiring the shared auth lock. A concurrent
  -- login may have rotated it while this request was waiting.
  select * into c
  from public.rest_customers
  where id=v_customer_id
    and tenant_id=v_tenant_id
    and phone=v_phone
    and token=p_customer
  for update;
  if not found then
    return jsonb_build_object('error','invalid_customer_session');
  end if;

  if lim.blocked_until is not null and lim.blocked_until>now() then
    return jsonb_build_object('error','auth_rate_limited');
  end if;

  if c.pin_hash is null or c.pin_hash<>crypt(p_pin,c.pin_hash) then
    failures:=case
      when lim.window_started_at<now()-interval '15 minutes' then 1
      else lim.failed_attempts+1
    end;
    update public.rest_customer_auth_limits
    set failed_attempts=case when failures>=5 then 0 else failures end,
        window_started_at=case
          when lim.window_started_at<now()-interval '15 minutes' then now()
          else lim.window_started_at
        end,
        blocked_until=case when failures>=5 then now()+interval '15 minutes' else null end,
        updated_at=now()
    where tenant_id=v_tenant_id and phone=v_phone;
    return jsonb_build_object('error','wrong_pin');
  end if;

  -- Preserve operational/financial history while anonymizing customer PII.
  update public.rest_orders
  set customer_id=null,
      customer_name='عميل محذوف',
      phone=null,
      address=null,
      lat=null,
      lng=null,
      notes=null,
      receipt_image_url=null,
      delivery_qr_hash=null,
      delivery_qr_expires_at=null,
      updated_at=now()
  where customer_id=v_customer_id and tenant_id=v_tenant_id;

  update public.store_reviews
  set customer_id=null,
      body=null,
      owner_reply=null,
      updated_at=now()
  where customer_id=v_customer_id and tenant_id=v_tenant_id;

  delete from public.delivery_confirm_sessions
  where customer_id=v_customer_id;

  delete from public.rest_customers
  where id=v_customer_id and tenant_id=v_tenant_id;

  delete from public.rest_customer_auth_limits
  where tenant_id=v_tenant_id and phone=v_phone;

  return jsonb_build_object(
    'ok',true,
    'history_preserved',true,
    'personal_data_anonymized',true
  );
end
$function$;
