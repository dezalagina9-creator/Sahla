-- patch-93: reject malformed return arrays and stop after the full product subtotal has been refunded
create or replace function public.store_request_return(p_track text,p_customer uuid,p_reason text,p_items jsonb)
returns jsonb language plpgsql security definer set search_path=public as $$
declare o public.store_orders; c public.store_customers; rid uuid; it jsonb; oi public.store_order_items; q integer; used_qty bigint; line_count integer:=0;
begin
 if length(coalesce(p_track,''))<24 or length(p_track)>80 then raise exception 'bad_track'; end if;
 if length(coalesce(trim(p_reason),''))<5 or length(p_reason)>500 then raise exception 'bad_return_reason'; end if;
 if p_items is null or jsonb_typeof(p_items)<>'array' then raise exception 'bad_return_items'; end if;
 if jsonb_array_length(p_items)<1 or jsonb_array_length(p_items)>60 then raise exception 'bad_return_items'; end if;
 select * into o from public.store_orders where track_token=p_track for update;
 if not found then raise exception 'order_not_found'; end if;
 select * into c from public.store_customers where token=p_customer and id=o.customer_id and tenant_id=o.tenant_id;
 if not found then raise exception 'customer_mismatch'; end if;
 if o.status<>'delivered' then raise exception 'return_after_delivery_only'; end if;
 if o.payment_status='refunded' or o.refunded_amount>=o.subtotal then raise exception 'order_products_already_refunded'; end if;
 if o.invoice_id is null or o.invoice_posting_status<>'posted' or o.inventory_posting_status<>'posted' then raise exception 'return_requires_posted_invoice_and_stock'; end if;
 if exists(select 1 from (select value->>'id' id,count(*) n from jsonb_array_elements(p_items) group by value->>'id') x where x.n>1) then raise exception 'duplicate_return_item'; end if;
 insert into public.store_return_requests(tenant_id,order_id,customer_id,reason) values(o.tenant_id,o.id,c.id,trim(p_reason)) returning id into rid;
 for it in select value from jsonb_array_elements(p_items) loop
  begin q:=(it->>'qty')::integer; exception when others then raise exception 'bad_return_quantity'; end;
  if q<1 or q>99 then raise exception 'bad_return_quantity'; end if;
  select * into oi from public.store_order_items where id=(it->>'id')::uuid and order_id=o.id and tenant_id=o.tenant_id;
  if not found then raise exception 'return_item_not_in_order'; end if;
  select coalesce(sum(ri.qty),0) into used_qty from public.store_return_items ri join public.store_return_requests rr on rr.id=ri.return_id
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
