-- patch-36: allow verified reviews after non-delivery pickup and dine-in fulfillment
create or replace function public.rs_submit_store_review(p_track text,p_customer uuid,p_rating integer,p_body text default null) returns jsonb
language plpgsql security definer set search_path=public as $$
declare o public.rest_orders; c public.rest_customers; rid uuid;
begin
  if p_rating not between 1 and 5 or length(coalesce(p_body,''))>1200 then raise exception 'bad_review'; end if;
  select * into o from public.rest_orders where track_token=p_track;
  if not found or o.status<>'delivered' or (o.kind='delivery' and o.delivery_confirmed_at is null) then raise exception 'order_not_delivered'; end if;
  select * into c from public.rest_customers where token=p_customer and id=o.customer_id and tenant_id=o.tenant_id;
  if not found then raise exception 'customer_mismatch'; end if;
  insert into public.store_reviews(tenant_id,branch_id,order_id,store_order_id,customer_id,store_customer_id,rating,body,status)
  values(o.tenant_id,o.branch_id,o.id,null,c.id,null,p_rating,nullif(btrim(p_body),''),'pending')
  on conflict(order_id) do nothing returning id into rid;
  if rid is null then raise exception 'review_already_exists'; end if;
  return jsonb_build_object('ok',true,'review_id',rid,'status','pending');
end $$;

create or replace function public.store_set_status(p_order uuid,p_status text) returns void
language plpgsql security definer set search_path=public as $$
declare o public.store_orders; r text:=public.cx_my_role(); ok boolean:=false;
begin
  select * into o from public.store_orders where id=p_order and tenant_id=public.cx_my_tenant() for update;
  if not found then raise exception 'not_found'; end if;
  if r='driver' then
    if o.driver_id is distinct from auth.uid() then raise exception 'not_yours'; end if;
    ok:=o.status='ready' and p_status='out';
  elsif r in ('cfo','branch_manager','cashier') then
    ok:=(p_status='cancelled' and o.status in ('new','preparing'))
      or (o.status='new' and p_status='preparing')
      or (o.status='preparing' and p_status='ready')
      or (o.status='ready' and p_status='out' and o.fulfillment='delivery')
      or (o.status='ready' and p_status='delivered' and o.fulfillment='pickup');
  end if;
  if not ok then raise exception 'bad_transition'; end if;
  update public.store_orders set status=p_status,
    delivery_confirmed_at=case when p_status='delivered' and fulfillment='pickup' then now() else delivery_confirmed_at end,
    updated_at=now() where id=o.id;
end $$;

revoke all on function public.rs_submit_store_review(text,uuid,integer,text),public.store_set_status(uuid,text) from public;
grant execute on function public.rs_submit_store_review(text,uuid,integer,text) to anon,authenticated;
grant execute on function public.store_set_status(uuid,text) to authenticated;
