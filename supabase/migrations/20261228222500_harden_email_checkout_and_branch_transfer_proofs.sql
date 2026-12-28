-- Keep customer checkout tied to the authenticated customer identity.
-- Manual-transfer proofs must be validated against the selected branch's own destination.
create or replace function public.store_place_order_idempotent(
 p_tenant_id uuid,p_customer uuid,p_fulfillment text,p_address text,p_notes text,
 p_items jsonb,p_branch_id uuid,p_request_key uuid
) returns jsonb
language plpgsql security definer set search_path=public as $$
declare
 c public.store_customers;
 existing public.store_orders;
 created jsonb;
 created_id uuid;
 v_provider text:=coalesce(auth.jwt()->'app_metadata'->>'provider','');
 v_email_confirmed boolean:=false;
begin
 if auth.uid() is null then raise exception 'customer_login_required'; end if;
 if v_provider not in ('google','apple','email') then raise exception 'customer_login_required'; end if;
 if v_provider='email' then
   select exists(select 1 from auth.users u where u.id=auth.uid() and u.email_confirmed_at is not null) into v_email_confirmed;
   if not v_email_confirmed then raise exception 'email_not_verified'; end if;
 end if;
 if p_request_key is null then raise exception 'request_key_required'; end if;
 select * into c from public.store_customers
 where token=p_customer and tenant_id=p_tenant_id and auth_user_id=auth.uid();
 if not found then raise exception 'customer_identity_mismatch'; end if;
 perform pg_advisory_xact_lock(hashtext('store-order-request:'||p_tenant_id::text||':'||p_request_key::text));
 select * into existing from public.store_orders
 where tenant_id=p_tenant_id and client_request_key=p_request_key;
 if found then
   if existing.customer_id is distinct from c.id then raise exception 'request_key_conflict'; end if;
   return jsonb_build_object('id',existing.id,'track',existing.track_token,'order_no',existing.order_no,
     'total',existing.total,'branch_id',existing.branch_id,'duplicate',true);
 end if;
 created:=public.store_place_order(p_tenant_id,p_customer,p_fulfillment,p_address,p_notes,p_items,p_branch_id);
 created_id:=(created->>'id')::uuid;
 update public.store_orders set client_request_key=p_request_key
 where id=created_id and tenant_id=p_tenant_id and customer_id=c.id;
 if not found then raise exception 'created_order_not_linked'; end if;
 return created||jsonb_build_object('duplicate',false);
end; $$;
revoke all on function public.store_place_order_idempotent(uuid,uuid,text,text,text,jsonb,uuid,uuid) from public,anon;
grant execute on function public.store_place_order_idempotent(uuid,uuid,text,text,text,jsonb,uuid,uuid) to authenticated;

create or replace function public.store_submit_payment_proof(
 p_track text,p_customer uuid,p_method text,p_reference text
) returns jsonb
language plpgsql security definer set search_path=public as $$
declare
 o public.store_orders;
 c public.store_customers;
 s public.store_payment_settings;
 ba public.store_branch_transfer_accounts;
 pid uuid;
 branch_count integer;
 branch_account_found boolean:=false;
begin
 if auth.uid() is null then raise exception 'customer_login_required'; end if;
 if length(coalesce(p_track,''))<24 or length(p_track)>80 then raise exception 'bad_track'; end if;
 if p_method not in ('instapay','wallet') then raise exception 'bad_transfer_method'; end if;
 if length(coalesce(trim(p_reference),''))<4 or length(p_reference)>120 then raise exception 'bad_transfer_reference'; end if;
 select * into o from public.store_orders where track_token=p_track for update;
 if not found then raise exception 'order_not_found'; end if;
 select * into c from public.store_customers
 where token=p_customer and id=o.customer_id and tenant_id=o.tenant_id and auth_user_id=auth.uid();
 if not found then raise exception 'customer_mismatch'; end if;
 if o.status in ('delivered','cancelled') or o.payment_status<>'unpaid' then raise exception 'order_not_payable'; end if;
 if o.payment_attempt_ref is not null or o.payment_method in ('kashier','paymob') then raise exception 'gateway_attempt_active'; end if;
 select * into s from public.store_payment_settings where tenant_id=o.tenant_id;
 if not found or not s.is_prepaid_enabled or s.escrow_enabled or s.active_gateway<>'manual_transfer' then
   raise exception 'manual_transfer_not_enabled';
 end if;
 select count(*) into branch_count from public.branches where tenant_id=o.tenant_id and is_active;
 select * into ba from public.store_branch_transfer_accounts
 where tenant_id=o.tenant_id and branch_id=o.branch_id;
 branch_account_found:=found;
 if branch_account_found then
   if not ba.is_enabled then raise exception 'branch_transfer_disabled'; end if;
   if p_method='instapay' and nullif(trim(ba.instapay_address),'') is null then raise exception 'instapay_not_configured'; end if;
   if p_method='wallet' and nullif(trim(ba.mobile_wallet_number),'') is null then raise exception 'wallet_not_configured'; end if;
 else
   if branch_count>1 then raise exception 'branch_transfer_account_required'; end if;
   if p_method='instapay' and nullif(trim(s.instapay_address),'') is null then raise exception 'instapay_not_configured'; end if;
   if p_method='wallet' and nullif(trim(s.mobile_wallet_number),'') is null then raise exception 'wallet_not_configured'; end if;
 end if;
 if exists(select 1 from public.store_payment_proofs where order_id=o.id and status='pending') then
   raise exception 'proof_already_pending';
 end if;
 insert into public.store_payment_proofs(tenant_id,order_id,customer_id,method,reference)
 values(o.tenant_id,o.id,c.id,p_method,trim(p_reference)) returning id into pid;
 update public.store_orders set payment_method='manual_transfer',updated_at=now() where id=o.id;
 return jsonb_build_object('ok',true,'proof_id',pid,'status','pending','branch_id',o.branch_id);
end; $$;
revoke all on function public.store_submit_payment_proof(text,uuid,text,text) from public,anon;
grant execute on function public.store_submit_payment_proof(text,uuid,text,text) to authenticated;
