-- Prevent duplicate public-store orders when checkout is double-submitted or a response is retried.
alter table public.store_orders
  add column if not exists client_request_key uuid;

create unique index if not exists store_orders_tenant_request_key_uidx
  on public.store_orders(tenant_id,client_request_key)
  where client_request_key is not null;

create or replace function public.store_place_order_idempotent(
  p_tenant_id uuid,
  p_customer uuid,
  p_fulfillment text,
  p_address text,
  p_notes text,
  p_items jsonb,
  p_branch_id uuid,
  p_request_key uuid
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  c public.store_customers;
  existing public.store_orders;
  created jsonb;
  created_id uuid;
begin
  if auth.uid() is null
     or coalesce(auth.jwt()->'app_metadata'->>'provider','') not in ('google','apple') then
    raise exception 'oauth_customer_login_required';
  end if;
  if p_request_key is null then raise exception 'request_key_required'; end if;

  select * into c
  from public.store_customers
  where token=p_customer and tenant_id=p_tenant_id;
  if not found then raise exception 'customer_required'; end if;

  perform pg_advisory_xact_lock(hashtext('store-order-request:'||p_tenant_id::text||':'||p_request_key::text));

  select * into existing
  from public.store_orders
  where tenant_id=p_tenant_id and client_request_key=p_request_key;
  if found then
    if existing.customer_id is distinct from c.id then raise exception 'request_key_conflict'; end if;
    return jsonb_build_object(
      'id',existing.id,'track',existing.track_token,'order_no',existing.order_no,
      'total',existing.total,'branch_id',existing.branch_id,'duplicate',true
    );
  end if;

  created:=public.store_place_order(
    p_tenant_id,p_customer,p_fulfillment,p_address,p_notes,p_items,p_branch_id
  );
  created_id:=(created->>'id')::uuid;
  update public.store_orders
  set client_request_key=p_request_key
  where id=created_id and tenant_id=p_tenant_id and customer_id=c.id;
  if not found then raise exception 'created_order_not_linked'; end if;

  return created||jsonb_build_object('duplicate',false);
end;
$function$;

revoke all on function public.store_place_order_idempotent(uuid,uuid,text,text,text,jsonb,uuid,uuid) from public,anon;
grant execute on function public.store_place_order_idempotent(uuid,uuid,text,text,text,jsonb,uuid,uuid) to authenticated;
