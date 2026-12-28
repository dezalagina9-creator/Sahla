-- patch-103: auditable full refunds for paid store orders before delivery
-- Store orders are invoiced and posted only when delivered. A cancelled, undelivered
-- order must therefore keep an immutable refund audit trail but must not create a
-- sales/COGS journal or stock sale movement that never occurred.

create table if not exists public.store_pre_delivery_refunds (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  order_id uuid not null references public.store_orders(id) on delete restrict,
  payment_method text not null,
  payment_reference text,
  refund_reference text not null,
  refund_amount bigint not null check (refund_amount > 0),
  note text,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  unique (order_id)
);
create unique index if not exists store_pre_delivery_refunds_ref_uidx
  on public.store_pre_delivery_refunds(tenant_id, lower(refund_reference));
create index if not exists store_pre_delivery_refunds_tenant_created_idx
  on public.store_pre_delivery_refunds(tenant_id, created_at desc);

alter table public.store_pre_delivery_refunds enable row level security;
revoke all on public.store_pre_delivery_refunds from anon, authenticated;

create or replace function public.store_refund_cancel_pre_delivery(
  p_order uuid, p_reference text, p_note text default null
) returns jsonb
language plpgsql security definer set search_path=public as $$
declare
  o public.store_orders;
  prior public.store_pre_delivery_refunds;
  refund_id uuid;
  ref text := btrim(coalesce(p_reference,''));
begin
  if auth.uid() is null or public.cx_my_role() not in ('cfo','branch_manager','cashier') then
    raise exception 'forbidden';
  end if;
  if length(ref) < 3 or length(ref) > 160 then raise exception 'refund_reference_required'; end if;
  select * into o from public.store_orders
   where id=p_order and tenant_id=public.cx_my_tenant() for update;
  if not found then raise exception 'not_found'; end if;
  if o.branch_id is not null and public.cx_my_role()<>'cfo' and not public.cx_can_branch(o.branch_id) then
    raise exception 'forbidden_branch';
  end if;

  select * into prior from public.store_pre_delivery_refunds where order_id=o.id;
  if found then
    return jsonb_build_object('ok',true,'duplicate',true,'refund_id',prior.id,
      'status',o.status,'payment_status',o.payment_status,'refund_amount',prior.refund_amount,
      'refund_reference',prior.refund_reference);
  end if;

  if o.status not in ('new','preparing','ready','out') then raise exception 'order_not_pre_delivery'; end if;
  if o.payment_status <> 'paid' then raise exception 'order_payment_not_confirmed'; end if;
  if o.total is null or o.total <= 0 then raise exception 'invalid_refund_amount'; end if;
  if o.invoice_id is not null or o.invoice_posting_status='posted' then
    raise exception 'invoice_already_posted_use_return_workflow';
  end if;
  if exists(select 1 from public.merchant_settlements where store_order_id=o.id) then
    raise exception 'settlement_exists_manual_finance_review_required';
  end if;
  if exists(select 1 from public.store_return_requests where order_id=o.id and status in ('requested','approved_pending_refund')) then
    raise exception 'return_workflow_already_open';
  end if;

  insert into public.store_pre_delivery_refunds(
    tenant_id,order_id,payment_method,payment_reference,refund_reference,refund_amount,note,created_by
  ) values (
    o.tenant_id,o.id,o.payment_method,o.pay_ref,ref,o.total,left(nullif(btrim(p_note),''),500),auth.uid()
  ) returning id into refund_id;

  update public.store_orders
   set status='cancelled',payment_status='refunded',refunded_amount=o.total,
       delivery_qr_hash=null,delivery_qr_expires_at=null,updated_at=now()
   where id=o.id;

  update public.store_stock_reservations
   set status='released',updated_at=now()
   where order_id=o.id and status='reserved';

  return jsonb_build_object('ok',true,'duplicate',false,'refund_id',refund_id,
    'status','cancelled','payment_status','refunded','refund_amount',o.total,
    'refund_reference',ref,'accounting',jsonb_build_object(
      'posted',false,'reason','undelivered_order_has_no_sales_invoice_or_stock_posting'));
end $$;

revoke all on function public.store_refund_cancel_pre_delivery(uuid,text,text) from public, anon;
grant execute on function public.store_refund_cancel_pre_delivery(uuid,text,text) to authenticated;

create or replace function public.store_manage_orders()
returns jsonb language plpgsql stable security definer set search_path=public as $$
declare tid uuid:=public.cx_my_tenant();
begin
  if auth.uid() is null or tid is null or public.cx_my_role() not in ('cfo','branch_manager','cashier') then
    raise exception 'forbidden';
  end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
      'id',o.id,'order_no',o.order_no,'status',o.status,'fulfillment',o.fulfillment,'customer_name',o.customer_name,
      'phone',o.phone,'address',o.address,'subtotal',o.subtotal,'delivery_fee',o.delivery_fee,'total',o.total,
      'driver_id',o.driver_id,'payment_status',o.payment_status,'payment_method',o.payment_method,'created_at',o.created_at,
      'refunded_amount',o.refunded_amount,
      'pre_delivery_refund',(select jsonb_build_object('id',pr.id,'refund_amount',pr.refund_amount,
        'refund_reference',pr.refund_reference,'payment_method',pr.payment_method,'created_at',pr.created_at)
        from public.store_pre_delivery_refunds pr where pr.order_id=o.id),
      'invoice_no',inv.invoice_no,'invoice_posting_status',o.invoice_posting_status,'inventory_posting_status',o.inventory_posting_status,
      'items',(select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'product_name',i.product_name,'qty',i.qty,'unit_price',i.unit_price,'line_total',i.line_total)),'[]'::jsonb) from public.store_order_items i where i.order_id=o.id)
    ) order by o.created_at desc),'[]'::jsonb)
    from (select * from public.store_orders where tenant_id=tid and created_at>=now()-interval '45 days' order by created_at desc limit 300) o
    left join public.invoices inv on inv.id=o.invoice_id
  );
end $$;

create or replace function public.store_track_order(p_track text)
returns jsonb language sql stable security definer set search_path=public as $$
 select jsonb_build_object(
  'order_no',o.order_no,'status',o.status,'fulfillment',o.fulfillment,'subtotal',o.subtotal,'delivery_fee',o.delivery_fee,
  'total',o.total,'payment_status',o.payment_status,'payment_method',o.payment_method,'created_at',o.created_at,
  'delivery_confirmed_at',o.delivery_confirmed_at,'store_name',t.name,'invoice_id',o.invoice_id,'invoice_no',inv.invoice_no,
  'invoice_posting_status',o.invoice_posting_status,'inventory_posting_status',o.inventory_posting_status,'refunded_amount',o.refunded_amount,
  'pre_delivery_refunds',coalesce((select jsonb_agg(jsonb_build_object(
    'refund_amount',pr.refund_amount,'refund_reference',pr.refund_reference,'payment_method',pr.payment_method,'created_at',pr.created_at
   ) order by pr.created_at desc) from public.store_pre_delivery_refunds pr where pr.order_id=o.id),'[]'::jsonb),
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
 from public.store_orders o join public.tenants t on t.id=o.tenant_id left join public.invoices inv on inv.id=o.invoice_id
 where o.track_token=p_track
$$;

revoke all on function public.store_track_order(text) from public;
grant execute on function public.store_track_order(text) to anon, authenticated;
revoke all on function public.store_manage_orders() from public, anon;
grant execute on function public.store_manage_orders() to authenticated;
notify pgrst, 'reload schema';
