-- patch-83: manual bank-transfer proof review for public store orders
create table if not exists public.store_payment_proofs (
 id uuid primary key default gen_random_uuid(), tenant_id uuid not null references public.tenants(id) on delete cascade,
 order_id uuid not null references public.store_orders(id) on delete restrict,
 customer_id uuid not null references public.store_customers(id) on delete restrict,
 method text not null check(method in ('instapay','wallet')), reference text not null,
 status text not null default 'pending' check(status in ('pending','approved','rejected')),
 note text, created_at timestamptz not null default now(), reviewed_at timestamptz, reviewed_by uuid references auth.users(id)
);
create unique index if not exists store_payment_proofs_one_pending_per_order on public.store_payment_proofs(order_id) where status='pending';
create unique index if not exists store_payment_proofs_unique_reference on public.store_payment_proofs(tenant_id,reference) where status in ('pending','approved');
create index if not exists store_payment_proofs_tenant_status_created_idx on public.store_payment_proofs(tenant_id,status,created_at desc);
alter table public.store_payment_proofs enable row level security;
revoke all on public.store_payment_proofs from anon,authenticated;
grant all on public.store_payment_proofs to service_role;

create or replace function public.store_submit_payment_proof(p_track text,p_customer uuid,p_method text,p_reference text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare o public.store_orders; c public.store_customers; s public.store_payment_settings; pid uuid;
begin
 if length(coalesce(p_track,''))<24 or length(p_track)>80 then raise exception 'bad_track'; end if;
 if p_method not in ('instapay','wallet') then raise exception 'bad_transfer_method'; end if;
 if length(coalesce(trim(p_reference),''))<4 or length(p_reference)>120 then raise exception 'bad_transfer_reference'; end if;
 select * into o from public.store_orders where track_token=p_track for update;
 if not found then raise exception 'order_not_found'; end if;
 select * into c from public.store_customers where token=p_customer and id=o.customer_id and tenant_id=o.tenant_id;
 if not found then raise exception 'customer_mismatch'; end if;
 if o.status in ('delivered','cancelled') or o.payment_status<>'unpaid' then raise exception 'order_not_payable'; end if;
 if o.payment_attempt_ref is not null or o.payment_method in ('kashier','paymob') then raise exception 'gateway_attempt_active'; end if;
 select * into s from public.store_payment_settings where tenant_id=o.tenant_id;
 if not found or not s.is_prepaid_enabled or s.escrow_enabled or s.active_gateway<>'manual_transfer' then raise exception 'manual_transfer_not_enabled'; end if;
 if p_method='instapay' and nullif(trim(s.instapay_address),'') is null then raise exception 'instapay_not_configured'; end if;
 if p_method='wallet' and nullif(trim(s.mobile_wallet_number),'') is null then raise exception 'wallet_not_configured'; end if;
 if exists(select 1 from public.store_payment_proofs where order_id=o.id and status='pending') then raise exception 'proof_already_pending'; end if;
 insert into public.store_payment_proofs(tenant_id,order_id,customer_id,method,reference) values(o.tenant_id,o.id,c.id,p_method,trim(p_reference)) returning id into pid;
 update public.store_orders set payment_method='manual_transfer',updated_at=now() where id=o.id;
 return jsonb_build_object('ok',true,'proof_id',pid,'status','pending');
end $$;
revoke all on function public.store_submit_payment_proof(text,uuid,text,text) from public;
grant execute on function public.store_submit_payment_proof(text,uuid,text,text) to anon,authenticated;

create or replace function public.store_manage_payment_proofs()
returns jsonb language plpgsql stable security definer set search_path=public as $$
declare tid uuid:=public.cx_my_tenant(); r text:=public.cx_my_role();
begin
 if auth.uid() is null or tid is null or r not in ('cfo','branch_manager','cashier') then raise exception 'forbidden'; end if;
 return (select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'order_id',o.id,'order_no',o.order_no,
  'customer_name',o.customer_name,'phone',o.phone,'total',o.total,'method',p.method,'reference',p.reference,
  'status',p.status,'created_at',p.created_at,'note',p.note) order by p.created_at desc),'[]'::jsonb)
 from public.store_payment_proofs p join public.store_orders o on o.id=p.order_id
 where p.tenant_id=tid and p.status='pending' and p.created_at>=now()-interval '90 days'
 and (r='cfo' or o.branch_id is null or public.cx_can_branch(o.branch_id)));
end $$;
revoke all on function public.store_manage_payment_proofs() from public;
grant execute on function public.store_manage_payment_proofs() to authenticated;

create or replace function public.store_review_payment_proof(p_proof uuid,p_decision text,p_note text default null)
returns jsonb language plpgsql security definer set search_path=public as $$
declare p public.store_payment_proofs; o public.store_orders;
begin
 if auth.uid() is null or public.cx_my_role() not in ('cfo','branch_manager','cashier') then raise exception 'forbidden'; end if;
 if p_decision not in ('approve','reject') then raise exception 'bad_decision'; end if;
 select * into p from public.store_payment_proofs where id=p_proof and tenant_id=public.cx_my_tenant() for update;
 if not found then raise exception 'proof_not_found'; end if;
 select * into o from public.store_orders where id=p.order_id for update;
 if o.branch_id is not null and public.cx_my_role()<>'cfo' and not public.cx_can_branch(o.branch_id) then raise exception 'forbidden_branch'; end if;
 if p.status<>'pending' then raise exception 'proof_already_reviewed'; end if;
 if p_decision='approve' then
  if o.status in ('delivered','cancelled') or o.payment_status<>'unpaid' then raise exception 'order_not_payable'; end if;
  update public.store_payment_proofs set status='approved',note=left(nullif(trim(p_note),''),500),reviewed_at=now(),reviewed_by=auth.uid() where id=p.id;
  update public.store_orders set payment_status='paid',payment_method='manual_transfer',pay_ref=p.reference,updated_at=now() where id=o.id and payment_status='unpaid';
  return jsonb_build_object('ok',true,'status','approved','order_id',o.id);
 end if;
 update public.store_payment_proofs set status='rejected',note=left(nullif(trim(p_note),''),500),reviewed_at=now(),reviewed_by=auth.uid() where id=p.id;
 update public.store_orders set payment_method='cod',updated_at=now() where id=o.id and payment_status='unpaid' and payment_method='manual_transfer';
 return jsonb_build_object('ok',true,'status','rejected','order_id',o.id);
end $$;
revoke all on function public.store_review_payment_proof(uuid,text,text) from public;
grant execute on function public.store_review_payment_proof(uuid,text,text) to authenticated;

create or replace function public.get_store_public_payment_methods(p_store_id uuid)
returns jsonb language sql stable security definer set search_path=public as $$
 select coalesce((select jsonb_build_object(
  'is_prepaid_enabled',s.is_prepaid_enabled,'active_gateway',s.active_gateway,'escrow_enabled',false,
  'paymob',s.is_prepaid_enabled and not s.escrow_enabled and s.active_gateway in ('paymob','both') and s.paymob_api_key is not null and s.paymob_integration_id is not null and s.paymob_iframe_id is not null and s.paymob_hmac_secret is not null,
  'kashier',s.is_prepaid_enabled and not s.escrow_enabled and s.active_gateway in ('kashier','both') and s.kashier_merchant_id is not null and s.kashier_api_key is not null,
  'manual_transfer',s.is_prepaid_enabled and not s.escrow_enabled and s.active_gateway='manual_transfer' and (nullif(trim(s.instapay_address),'') is not null or nullif(trim(s.mobile_wallet_number),'') is not null),
  'instapay_address',s.instapay_address,'mobile_wallet_number',s.mobile_wallet_number
 ) from public.store_payment_settings s join public.tenants t on t.id=s.tenant_id where s.tenant_id=p_store_id and t.is_active and t.sub_status<>'expired'),
 jsonb_build_object('is_prepaid_enabled',false,'escrow_enabled',false,'paymob',false,'kashier',false,'manual_transfer',false))
$$;
revoke all on function public.get_store_public_payment_methods(uuid) from public;
grant execute on function public.get_store_public_payment_methods(uuid) to anon,authenticated;

-- The same delivery/finalization logic is retained, with manual transfers treated as prepaid until owner verification.
create or replace function public.store_finalize_order(p_order uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare o public.store_orders; cust uuid; inv uuid; wh uuid; seq bigint; tax_total bigint; missing_product boolean; enough boolean; item record; has_reservation boolean; accounting jsonb;
begin
 select * into o from public.store_orders where id=p_order for update;
 if not found then raise exception 'not_found'; end if;
 if o.status<>'delivered' then raise exception 'order_not_delivered'; end if;
 if o.payment_method in ('kashier','paymob','manual_transfer') and o.payment_status<>'paid' then raise exception 'online_payment_required'; end if;
 if o.invoice_id is not null then accounting:=public.finance_post_invoice_internal(o.invoice_id);
  return jsonb_build_object('ok',true,'invoice_id',o.invoice_id,'invoice_status',o.invoice_posting_status,'inventory_status',o.inventory_posting_status,'accounting',accounting); end if;
 if o.branch_id is null then update public.store_orders set invoice_posting_status='pending_branch',inventory_posting_status='no_warehouse' where id=o.id; return jsonb_build_object('ok',false,'reason','branch_required'); end if;
 select exists(select 1 from public.store_order_items where order_id=o.id and product_id is null) into missing_product;
 if missing_product then update public.store_orders set invoice_posting_status='pending_product',inventory_posting_status='pending_product' where id=o.id; return jsonb_build_object('ok',false,'reason','product_reference_missing'); end if;
 select id into cust from public.customers where tenant_id=o.tenant_id and phone=o.phone order by id limit 1;
 if cust is null then insert into public.customers(tenant_id,name,phone,address) values(o.tenant_id,o.customer_name,o.phone,o.address) returning id into cust; end if;
 insert into public.tenant_counters(tenant_id,name,value) values(o.tenant_id,'store_invoice',1)
  on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
 tax_total:=coalesce((select sum(tax) from public.store_order_items where order_id=o.id),0);
 inv:=gen_random_uuid();
 insert into public.invoices(id,tenant_id,branch_id,invoice_no,is_return,subtotal,discount,tax,total,change_given,customer_id,created_by,created_at,delivery_fee,channel,source_order_id)
 values(inv,o.tenant_id,o.branch_id,'WEB-'||lpad(seq::text,7,'0'),false,o.subtotal,0,tax_total,o.total,0,cust,null,now(),o.delivery_fee,'store',o.id);
 insert into public.invoice_items(id,tenant_id,invoice_id,product_id,name,qty,unit_price,discount,tax,cost)
 select gen_random_uuid(),i.tenant_id,inv,i.product_id,i.product_name,i.qty,i.unit_price,0,i.tax,i.cost from public.store_order_items i where i.order_id=o.id;
 accounting:=public.finance_post_invoice_internal(inv);
 select id into wh from public.warehouses where tenant_id=o.tenant_id and branch_id=o.branch_id and kind='branch' order by id limit 1;
 if wh is null then select id into wh from public.warehouses where tenant_id=o.tenant_id and kind='main' order by id limit 1; end if;
 if wh is null then update public.store_orders set invoice_id=inv,invoice_posting_status='posted',inventory_posting_status='no_warehouse' where id=o.id;
  return jsonb_build_object('ok',true,'invoice_id',inv,'invoice_status','posted','inventory_status','no_warehouse','accounting',accounting); end if;
 for item in select product_id from public.store_order_items where order_id=o.id group by product_id order by product_id loop perform pg_advisory_xact_lock(hashtext(wh::text||':'||item.product_id::text)); end loop;
 select exists(select 1 from public.store_stock_reservations where order_id=o.id and status='reserved') into has_reservation;
 select not exists(select 1 from (select product_id,sum(qty) qty from public.store_order_items where order_id=o.id group by product_id) i
  where coalesce((select sum(sm.qty) from public.stock_movements sm where sm.tenant_id=o.tenant_id and sm.warehouse_id=wh and sm.product_id=i.product_id),0)<i.qty) into enough;
 if not enough then update public.store_orders set invoice_id=inv,invoice_posting_status='posted',inventory_posting_status='insufficient_stock' where id=o.id;
  return jsonb_build_object('ok',true,'invoice_id',inv,'invoice_status','posted','inventory_status','insufficient_stock','accounting',accounting); end if;
 for item in select product_id,sum(qty) qty from public.store_order_items where order_id=o.id group by product_id loop
  insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by)
  values(gen_random_uuid(),o.tenant_id,wh,item.product_id,-item.qty,'sale','store_order',o.id,null); end loop;
 update public.store_stock_reservations set status='consumed',updated_at=now() where order_id=o.id and status='reserved';
 update public.store_orders set invoice_id=inv,invoice_posting_status='posted',inventory_posting_status='posted' where id=o.id;
 return jsonb_build_object('ok',true,'invoice_id',inv,'invoice_status','posted','inventory_status','posted','reservation_used',has_reservation,'accounting',accounting);
end $$;

create or replace function public.store_set_status(p_order uuid,p_status text)
returns void language plpgsql security definer set search_path=public as $$
declare o public.store_orders; r text:=public.cx_my_role(); ok boolean:=false;
begin
 select * into o from public.store_orders where id=p_order and tenant_id=public.cx_my_tenant() for update;
 if not found then raise exception 'not_found'; end if;
 if r='driver' then if o.driver_id is distinct from auth.uid() then raise exception 'not_yours'; end if; ok:=o.status='ready' and p_status='out';
 elsif r in ('cfo','branch_manager','cashier') then
  ok:=(p_status='cancelled' and o.status in ('new','preparing')) or (o.status='new' and p_status='preparing')
   or (o.status='preparing' and p_status='ready') or (o.status='ready' and p_status='out' and o.fulfillment='delivery')
   or (o.status='ready' and p_status='delivered' and o.fulfillment='pickup');
 end if;
 if not ok then raise exception 'bad_transition'; end if;
 if p_status='cancelled' and o.payment_status='paid' then raise exception 'refund_required_before_cancel'; end if;
 if p_status='cancelled' and o.payment_method in ('kashier','paymob','manual_transfer') and o.payment_status<>'paid' then raise exception 'online_payment_pending'; end if;
 update public.store_orders set status=p_status,delivery_confirmed_at=case when p_status='delivered' and fulfillment='pickup' then now() else delivery_confirmed_at end,updated_at=now() where id=o.id;
 if p_status='cancelled' then update public.store_stock_reservations set status='released',updated_at=now() where order_id=o.id and status='reserved'; end if;
 if p_status='delivered' and o.fulfillment='pickup' then perform public.store_finalize_order(o.id); end if;
end $$;

create or replace function public.store_confirm_delivery(p_track text,p_customer uuid,p_session_id text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare o public.store_orders; c public.store_customers; sess public.delivery_confirm_sessions; s public.store_payment_settings; fee bigint; settlement_id uuid; posted jsonb; sid uuid;
begin
 select * into o from public.store_orders where track_token=p_track for update;
 if not found then raise exception 'not_found'; end if;
 select * into c from public.store_customers where token=p_customer and id=o.customer_id and tenant_id=o.tenant_id;
 if not found then raise exception 'customer_mismatch'; end if;
 begin sid:=p_session_id::uuid; exception when others then raise exception 'bad_confirmation_session'; end;
 select * into sess from public.delivery_confirm_sessions where id=sid and store_order_id=o.id and store_customer_id=c.id and confirmed_at is null and expires_at>now() for update;
 if not found then raise exception 'invalid_or_expired_confirmation'; end if;
 if now()<sess.scanned_at+interval '5 seconds' then raise exception 'confirmation_too_early'; end if;
 if o.status<>'out' or o.fulfillment<>'delivery' or o.delivery_qr_hash is null or o.delivery_qr_hash<>sess.qr_hash or o.delivery_qr_expires_at<now() then raise exception 'invalid_or_expired_qr'; end if;
 if o.payment_method in ('kashier','paymob','manual_transfer') and o.payment_status<>'paid' then raise exception 'payment_not_confirmed'; end if;
 update public.store_orders set status='delivered',delivery_confirmed_at=now(),delivery_qr_hash=null,delivery_qr_expires_at=null,updated_at=now() where id=o.id;
 update public.delivery_confirm_sessions set confirmed_at=now() where id=sid;
 posted:=public.store_finalize_order(o.id);
 select * into s from public.store_payment_settings where tenant_id=o.tenant_id;
 if o.payment_method in ('kashier','paymob') and coalesce(s.escrow_enabled,false) and coalesce(s.escrow_provider_approved,false) then
  fee:=floor(o.total*coalesce(s.platform_fee_bps,0)::numeric/10000)::bigint;
  insert into public.merchant_settlements(tenant_id,branch_id,store_order_id,provider,provider_payment_ref,currency,gross_amount,platform_fee,net_amount,status,idempotency_key,release_requested_at)
  values(o.tenant_id,o.branch_id,o.id,o.payment_method,coalesce(o.pay_ref,''),'EGP',o.total,fee,o.total-fee,'release_requested','store-delivery:'||o.id::text,now())
  on conflict(store_order_id) do nothing returning id into settlement_id;
  update public.store_orders set settlement_status='release_requested' where id=o.id;
 end if;
 return jsonb_build_object('ok',true,'delivered_at',now(),'invoice',posted,'settlement_status',case when settlement_id is not null then 'release_requested' else 'not_applicable' end);
end $$;

create or replace function public.store_track_order(p_track text)
returns jsonb language sql stable security definer set search_path=public as $$
 select jsonb_build_object(
  'order_no',o.order_no,'status',o.status,'fulfillment',o.fulfillment,'subtotal',o.subtotal,'delivery_fee',o.delivery_fee,
  'total',o.total,'payment_status',o.payment_status,'payment_method',o.payment_method,'created_at',o.created_at,
  'delivery_confirmed_at',o.delivery_confirmed_at,'store_name',t.name,'invoice_id',o.invoice_id,'invoice_no',inv.invoice_no,
  'invoice_posting_status',o.invoice_posting_status,'inventory_posting_status',o.inventory_posting_status,'refunded_amount',o.refunded_amount,
  'items',coalesce((select jsonb_agg(jsonb_build_object('id',i.id,'name',i.product_name,'qty',i.qty,'price',i.unit_price,
   'returnable_qty',case when o.invoice_posting_status='posted' and o.inventory_posting_status='posted'
    then greatest(0,i.qty-coalesce((select sum(ri.qty) from public.store_return_items ri join public.store_return_requests rr on rr.id=ri.return_id
     where ri.order_item_id=i.id and rr.status in ('requested','approved_pending_refund','completed')),0)) else 0 end)
   order by i.created_at) from public.store_order_items i where i.order_id=o.id),'[]'::jsonb),
  'returns',coalesce((select jsonb_agg(jsonb_build_object('status',rr.status,'reason',rr.reason,'refund_amount',rr.refund_amount,
   'refund_reference',rr.refund_reference,'created_at',rr.created_at,'invoice_no',ri.invoice_no) order by rr.created_at desc)
   from public.store_return_requests rr left join public.invoices ri on ri.id=rr.return_invoice_id where rr.order_id=o.id),'[]'::jsonb),
  'payment_proofs',coalesce((select jsonb_agg(jsonb_build_object('method',p.method,'reference',p.reference,'status',p.status,'created_at',p.created_at)
   order by p.created_at desc) from public.store_payment_proofs p where p.order_id=o.id),'[]'::jsonb)
 )
 from public.store_orders o join public.tenants t on t.id=o.tenant_id left join public.invoices inv on inv.id=o.invoice_id where o.track_token=p_track
$$;
revoke all on function public.store_track_order(text) from public;
grant execute on function public.store_track_order(text) to anon,authenticated;
