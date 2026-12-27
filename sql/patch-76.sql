-- patch-76: customer return requests, controlled restocking, return invoices and auditable refund confirmation
alter table public.store_orders add column if not exists refunded_amount bigint not null default 0;
alter table public.store_orders drop constraint if exists store_orders_refunded_amount_check;
alter table public.store_orders add constraint store_orders_refunded_amount_check check (refunded_amount >= 0 and refunded_amount <= subtotal);

create table if not exists public.store_return_requests (
 id uuid primary key default gen_random_uuid(), tenant_id uuid not null references public.tenants(id) on delete cascade,
 order_id uuid not null references public.store_orders(id) on delete restrict,
 customer_id uuid not null references public.store_customers(id) on delete restrict,
 reason text not null, status text not null default 'requested' check(status in ('requested','approved_pending_refund','completed','rejected')),
 owner_note text, return_invoice_id uuid references public.invoices(id) on delete restrict,
 refund_amount bigint not null default 0 check(refund_amount>=0), refund_reference text,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 processed_at timestamptz, processed_by uuid references auth.users(id)
);
create table if not exists public.store_return_items (
 id uuid primary key default gen_random_uuid(), return_id uuid not null references public.store_return_requests(id) on delete cascade,
 order_item_id uuid not null references public.store_order_items(id) on delete restrict,
 qty integer not null check(qty>0), tax_amount bigint not null default 0 check(tax_amount>=0),
 cost_amount bigint not null default 0 check(cost_amount>=0), unique(return_id,order_item_id)
);
create index if not exists store_return_requests_tenant_status_created_idx on public.store_return_requests(tenant_id,status,created_at desc);
create index if not exists store_return_requests_order_status_idx on public.store_return_requests(order_id,status);
create index if not exists store_return_items_order_item_idx on public.store_return_items(order_item_id);
alter table public.store_return_requests enable row level security;
alter table public.store_return_items enable row level security;
revoke all on public.store_return_requests,public.store_return_items from anon,authenticated;
grant all on public.store_return_requests,public.store_return_items to service_role;

create or replace function public.store_request_return(p_track text,p_customer uuid,p_reason text,p_items jsonb)
returns jsonb language plpgsql security definer set search_path=public as $$
declare o public.store_orders; c public.store_customers; rid uuid; it jsonb; oi public.store_order_items; q integer; used_qty bigint; line_count integer:=0;
begin
 if length(coalesce(p_track,''))<24 or length(p_track)>80 then raise exception 'bad_track'; end if;
 if length(coalesce(trim(p_reason),''))<5 or length(p_reason)>500 then raise exception 'bad_return_reason'; end if;
 if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)<1 or jsonb_array_length(p_items)>60 then raise exception 'bad_return_items'; end if;
 select * into o from public.store_orders where track_token=p_track for update;
 if not found then raise exception 'order_not_found'; end if;
 select * into c from public.store_customers where token=p_customer and id=o.customer_id and tenant_id=o.tenant_id;
 if not found then raise exception 'customer_mismatch'; end if;
 if o.status<>'delivered' then raise exception 'return_after_delivery_only'; end if;
 if o.invoice_id is null or o.invoice_posting_status<>'posted' or o.inventory_posting_status<>'posted' then raise exception 'return_requires_posted_invoice_and_stock'; end if;
 if exists(select 1 from (select value->>'id' id,count(*) n from jsonb_array_elements(p_items) group by value->>'id') x where x.n>1) then raise exception 'duplicate_return_item'; end if;
 insert into public.store_return_requests(tenant_id,order_id,customer_id,reason) values(o.tenant_id,o.id,c.id,trim(p_reason)) returning id into rid;
 for it in select value from jsonb_array_elements(p_items) loop
  begin q:=(it->>'qty')::integer; exception when others then raise exception 'bad_return_quantity'; end;
  if q<1 or q>99 then raise exception 'bad_return_quantity'; end if;
  select * into oi from public.store_order_items where id=(it->>'id')::uuid and order_id=o.id and tenant_id=o.tenant_id;
  if not found then raise exception 'return_item_not_in_order'; end if;
  select coalesce(sum(ri.qty),0) into used_qty from public.store_return_items ri
   join public.store_return_requests rr on rr.id=ri.return_id
   where ri.order_item_id=oi.id and rr.status in ('requested','approved_pending_refund','completed');
  if used_qty+q>oi.qty then raise exception 'return_quantity_exceeds_purchased'; end if;
  insert into public.store_return_items(return_id,order_item_id,qty) values(rid,oi.id,q);
  line_count:=line_count+1;
 end loop;
 if line_count=0 then raise exception 'bad_return_items'; end if;
 return jsonb_build_object('ok',true,'return_id',rid,'status','requested');
end $$;
revoke all on function public.store_request_return(text,uuid,text,jsonb) from public;
grant execute on function public.store_request_return(text,uuid,text,jsonb) to anon,authenticated;

create or replace function public.store_manage_returns()
returns jsonb language plpgsql stable security definer set search_path=public as $$
declare tid uuid:=public.cx_my_tenant(); r text:=public.cx_my_role();
begin
 if auth.uid() is null or tid is null or r not in ('cfo','branch_manager','cashier') then raise exception 'forbidden'; end if;
 return (select coalesce(jsonb_agg(jsonb_build_object(
  'id',rr.id,'order_id',o.id,'order_no',o.order_no,'customer_name',o.customer_name,'phone',o.phone,
  'payment_status',o.payment_status,'payment_method',o.payment_method,'status',rr.status,'reason',rr.reason,
  'owner_note',rr.owner_note,'refund_amount',rr.refund_amount,'refund_reference',rr.refund_reference,
  'return_invoice_no',ri.invoice_no,'created_at',rr.created_at,
  'items',(select coalesce(jsonb_agg(jsonb_build_object('name',oi.product_name,'qty',x.qty,'unit_price',oi.unit_price) order by oi.product_name),'[]'::jsonb)
    from public.store_return_items x join public.store_order_items oi on oi.id=x.order_item_id where x.return_id=rr.id)
 ) order by rr.created_at desc),'[]'::jsonb)
 from public.store_return_requests rr join public.store_orders o on o.id=rr.order_id
 left join public.invoices ri on ri.id=rr.return_invoice_id
 where rr.tenant_id=tid and (r='cfo' or o.branch_id is null or public.cx_can_branch(o.branch_id))
 and rr.created_at>=now()-interval '180 days');
end $$;
revoke all on function public.store_manage_returns() from public;
grant execute on function public.store_manage_returns() to authenticated;

create or replace function public.store_review_return(p_return uuid,p_decision text,p_note text default null)
returns jsonb language plpgsql security definer set search_path=public as $$
declare rr public.store_return_requests; o public.store_orders; it record; wh uuid; seq bigint; inv uuid;
 gross bigint:=0; tax_total bigint:=0; subtotal_value bigint:=0; cost_value bigint:=0; prev_qty bigint; prev_tax bigint; tax_part bigint; posted jsonb;
begin
 if auth.uid() is null or public.cx_my_role() not in ('cfo','branch_manager','cashier') then raise exception 'forbidden'; end if;
 if p_decision not in ('approve','reject') then raise exception 'bad_decision'; end if;
 select * into rr from public.store_return_requests where id=p_return and tenant_id=public.cx_my_tenant() for update;
 if not found then raise exception 'return_not_found'; end if;
 select * into o from public.store_orders where id=rr.order_id for update;
 if o.branch_id is not null and public.cx_my_role()<>'cfo' and not public.cx_can_branch(o.branch_id) then raise exception 'forbidden_branch'; end if;
 if rr.status<>'requested' then raise exception 'return_already_processed'; end if;
 if p_decision='reject' then
  update public.store_return_requests set status='rejected',owner_note=left(nullif(trim(p_note),''),500),processed_at=now(),processed_by=auth.uid(),updated_at=now() where id=rr.id;
  return jsonb_build_object('ok',true,'status','rejected');
 end if;
 if o.status<>'delivered' or o.invoice_id is null or o.invoice_posting_status<>'posted' or o.inventory_posting_status<>'posted' then raise exception 'return_requires_posted_invoice_and_stock'; end if;
 for it in select ri.id return_item_id,ri.order_item_id,ri.qty,oi.product_id,oi.product_name,oi.unit_price,oi.qty sold_qty,oi.tax,oi.cost
  from public.store_return_items ri join public.store_order_items oi on oi.id=ri.order_item_id
  where ri.return_id=rr.id order by oi.product_id
 loop
  select coalesce(sum(x.qty),0),coalesce(sum(x.tax_amount),0) into prev_qty,prev_tax
   from public.store_return_items x join public.store_return_requests r2 on r2.id=x.return_id
   where x.order_item_id=it.order_item_id and r2.status='completed';
  if prev_qty+it.qty>=it.sold_qty then tax_part:=it.tax-prev_tax;
  else tax_part:=floor(it.tax::numeric*it.qty/it.sold_qty)::bigint; end if;
  if tax_part<0 then raise exception 'return_tax_calculation_error'; end if;
  update public.store_return_items set tax_amount=tax_part,cost_amount=coalesce(it.cost,0)*it.qty where id=it.return_item_id;
  gross:=gross+it.unit_price*it.qty; tax_total:=tax_total+tax_part; cost_value:=cost_value+coalesce(it.cost,0)*it.qty;
  select sm.warehouse_id into wh from public.stock_movements sm
   where sm.tenant_id=o.tenant_id and sm.ref_id=o.id and sm.product_id=it.product_id and sm.kind='sale' and sm.qty<0
   order by sm.created_at limit 1;
  if wh is null then raise exception 'original_stock_movement_missing'; end if;
  perform pg_advisory_xact_lock(hashtext(wh::text||':'||it.product_id::text));
  insert into public.stock_movements(tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by)
   values(o.tenant_id,wh,it.product_id,it.qty,'return','store_return',rr.id,auth.uid());
 end loop;
 if gross<=0 or tax_total>gross then raise exception 'bad_return_total'; end if;
 subtotal_value:=gross-tax_total;
 insert into public.tenant_counters(tenant_id,name,value) values(o.tenant_id,'store_return_invoice',1)
  on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
 inv:=gen_random_uuid();
 insert into public.invoices(id,tenant_id,branch_id,invoice_no,is_return,ref_invoice_id,subtotal,discount,tax,total,
  change_given,customer_id,created_by,created_at,delivery_fee,channel,source_order_id)
 select inv,o.tenant_id,o.branch_id,'RET-'||lpad(seq::text,7,'0'),true,o.invoice_id,subtotal_value,0,tax_total,gross,
  0,original.customer_id,auth.uid(),now(),0,'store',o.id
 from public.invoices original where original.id=o.invoice_id and original.tenant_id=o.tenant_id;
 if not found then raise exception 'original_invoice_not_found'; end if;
 insert into public.invoice_items(id,tenant_id,invoice_id,product_id,name,qty,unit_price,discount,tax,cost)
 select gen_random_uuid(),o.tenant_id,inv,oi.product_id,oi.product_name,ri.qty,oi.unit_price,0,ri.tax_amount,ri.cost_amount
 from public.store_return_items ri join public.store_order_items oi on oi.id=ri.order_item_id where ri.return_id=rr.id;
 if o.payment_status='paid' then
  update public.store_return_requests set status='approved_pending_refund',owner_note=left(nullif(trim(p_note),''),500),
   return_invoice_id=inv,refund_amount=gross,processed_at=now(),processed_by=auth.uid(),updated_at=now() where id=rr.id;
  return jsonb_build_object('ok',true,'status','approved_pending_refund','return_invoice_id',inv,'refund_amount',gross,'cost_amount',cost_value);
 end if;
 posted:=public.finance_post_invoice_internal(inv);
 update public.store_return_requests set status='completed',owner_note=left(nullif(trim(p_note),''),500),
  return_invoice_id=inv,refund_amount=gross,processed_at=now(),processed_by=auth.uid(),updated_at=now() where id=rr.id;
 return jsonb_build_object('ok',true,'status','completed','return_invoice_id',inv,'refund_amount',gross,'accounting',posted);
end $$;
revoke all on function public.store_review_return(uuid,text,text) from public;
grant execute on function public.store_review_return(uuid,text,text) to authenticated;

create or replace function public.store_confirm_return_refund(p_return uuid,p_reference text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare rr public.store_return_requests; o public.store_orders; posted jsonb; new_refunded bigint;
begin
 if auth.uid() is null or public.cx_my_role() not in ('cfo','branch_manager','cashier') then raise exception 'forbidden'; end if;
 if length(coalesce(trim(p_reference),''))<3 or length(p_reference)>160 then raise exception 'refund_reference_required'; end if;
 select * into rr from public.store_return_requests where id=p_return and tenant_id=public.cx_my_tenant() for update;
 if not found then raise exception 'return_not_found'; end if;
 if rr.status='completed' then return jsonb_build_object('ok',true,'duplicate',true,'status','completed'); end if;
 if rr.status<>'approved_pending_refund' or rr.return_invoice_id is null then raise exception 'return_not_ready_for_refund'; end if;
 select * into o from public.store_orders where id=rr.order_id for update;
 if o.branch_id is not null and public.cx_my_role()<>'cfo' and not public.cx_can_branch(o.branch_id) then raise exception 'forbidden_branch'; end if;
 if o.payment_status<>'paid' then raise exception 'original_payment_not_paid'; end if;
 posted:=public.finance_post_invoice_internal(rr.return_invoice_id);
 new_refunded:=o.refunded_amount+rr.refund_amount;
 if new_refunded>o.subtotal then raise exception 'refund_exceeds_order_subtotal'; end if;
 update public.store_return_requests set status='completed',refund_reference=trim(p_reference),updated_at=now() where id=rr.id;
 update public.store_orders set refunded_amount=new_refunded,
  payment_status=case when new_refunded>=subtotal then 'refunded' else payment_status end,updated_at=now() where id=o.id;
 return jsonb_build_object('ok',true,'status','completed','refunded_amount',new_refunded,
  'payment_status',case when new_refunded>=o.subtotal then 'refunded' else 'paid' end,'accounting',posted);
end $$;
revoke all on function public.store_confirm_return_refund(uuid,text) from public;
grant execute on function public.store_confirm_return_refund(uuid,text) to authenticated;

create or replace function public.store_track_order(p_track text)
returns jsonb language sql stable security definer set search_path=public as $$
 select jsonb_build_object(
  'order_no',o.order_no,'status',o.status,'fulfillment',o.fulfillment,'subtotal',o.subtotal,
  'delivery_fee',o.delivery_fee,'total',o.total,'payment_status',o.payment_status,'payment_method',o.payment_method,
  'created_at',o.created_at,'delivery_confirmed_at',o.delivery_confirmed_at,'store_name',t.name,
  'invoice_id',o.invoice_id,'invoice_no',inv.invoice_no,'invoice_posting_status',o.invoice_posting_status,
  'inventory_posting_status',o.inventory_posting_status,'refunded_amount',o.refunded_amount,
  'items',coalesce((select jsonb_agg(jsonb_build_object(
    'id',i.id,'name',i.product_name,'qty',i.qty,'price',i.unit_price,
    'returnable_qty',greatest(0,i.qty-coalesce((select sum(ri.qty) from public.store_return_items ri
      join public.store_return_requests rr on rr.id=ri.return_id
      where ri.order_item_id=i.id and rr.status in ('requested','approved_pending_refund','completed')),0))
   ) order by i.created_at) from public.store_order_items i where i.order_id=o.id),'[]'::jsonb),
  'returns',coalesce((select jsonb_agg(jsonb_build_object('status',rr.status,'reason',rr.reason,
   'refund_amount',rr.refund_amount,'refund_reference',rr.refund_reference,'created_at',rr.created_at,
   'invoice_no',ri.invoice_no) order by rr.created_at desc)
   from public.store_return_requests rr left join public.invoices ri on ri.id=rr.return_invoice_id
   where rr.order_id=o.id),'[]'::jsonb)
 )
 from public.store_orders o join public.tenants t on t.id=o.tenant_id
 left join public.invoices inv on inv.id=o.invoice_id where o.track_token=p_track
$$;
revoke all on function public.store_track_order(text) from public;
grant execute on function public.store_track_order(text) to anon,authenticated;
