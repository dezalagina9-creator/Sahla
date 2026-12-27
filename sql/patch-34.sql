-- patch-34: keep restaurant and retail customer identities correctly separated in shared reviews
alter table public.store_reviews alter column customer_id drop not null;
alter table public.store_reviews add column if not exists store_customer_id uuid references public.store_customers(id) on delete restrict;
alter table public.store_reviews drop constraint if exists store_reviews_one_customer_source_check;
alter table public.store_reviews add constraint store_reviews_one_customer_source_check
  check ((customer_id is not null) <> (store_customer_id is not null));
create index if not exists store_reviews_store_customer_created_idx on public.store_reviews(store_customer_id,created_at desc) where store_customer_id is not null;

create or replace function public.store_submit_review(p_track text,p_customer uuid,p_rating integer,p_body text default null) returns jsonb
language plpgsql security definer set search_path=public as $$
declare o public.store_orders; c public.store_customers; rid uuid;
begin
  if p_rating not between 1 and 5 or length(coalesce(p_body,''))>1200 then raise exception 'bad_review'; end if;
  select * into o from public.store_orders where track_token=p_track;
  if not found or o.status<>'delivered' or o.delivery_confirmed_at is null then raise exception 'order_not_delivered'; end if;
  select * into c from public.store_customers where token=p_customer and id=o.customer_id and tenant_id=o.tenant_id;
  if not found then raise exception 'customer_mismatch'; end if;
  insert into public.store_reviews(tenant_id,branch_id,order_id,store_order_id,customer_id,store_customer_id,rating,body,status)
  values(o.tenant_id,o.branch_id,null,o.id,null,c.id,p_rating,nullif(btrim(p_body),''),'pending')
  on conflict(store_order_id) do nothing returning id into rid;
  if rid is null then raise exception 'review_already_exists'; end if;
  return jsonb_build_object('ok',true,'review_id',rid,'status','pending');
end $$;

create or replace function public.store_pending_reviews() returns jsonb
language plpgsql stable security definer set search_path=public as $$
declare tid uuid:=public.cx_my_tenant(); result jsonb;
begin
  if tid is null or public.cx_my_role() not in ('cfo','branch_manager') then raise exception 'forbidden'; end if;
  select coalesce(jsonb_agg(x order by x->>'created_at' desc),'[]'::jsonb) into result from (
    select jsonb_build_object('id',r.id,'rating',r.rating,'body',r.body,'customer_name',coalesce(sc.name,rc.name),'order_no',coalesce(so.order_no,ro.order_no),'created_at',r.created_at) as x
    from public.store_reviews r
    left join public.rest_orders ro on ro.id=r.order_id
    left join public.store_orders so on so.id=r.store_order_id
    left join public.rest_customers rc on rc.id=r.customer_id
    left join public.store_customers sc on sc.id=r.store_customer_id
    where r.tenant_id=tid and r.status='pending' order by r.created_at desc limit 100
  ) q;
  return result;
end $$;

revoke all on function public.store_submit_review(text,uuid,integer,text),public.store_pending_reviews() from public;
grant execute on function public.store_submit_review(text,uuid,integer,text) to anon,authenticated;
grant execute on function public.store_pending_reviews() to authenticated;
