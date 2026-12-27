-- patch-73: capture UTM campaigns in storefront analytics while preserving the old tracking RPC
alter table public.store_events add column if not exists campaign text;
create index if not exists store_events_tenant_campaign_created_idx
  on public.store_events(tenant_id,campaign,created_at);

create or replace function public.store_track_event(
  p_tenant_id uuid,p_event_type text,p_visitor_key text,p_session_key text,
  p_product_ref text,p_source text,p_referrer_host text,p_device_type text,p_campaign text
) returns void language plpgsql security definer set search_path=public as $$
begin
  if p_event_type not in ('store_view','product_view','product_click','contact_click','add_to_cart','checkout_started','order_placed','purchase') then raise exception 'bad_event'; end if;
  if length(coalesce(p_visitor_key,''))<16 or length(coalesce(p_visitor_key,''))>128
     or length(coalesce(p_session_key,''))<16 or length(coalesce(p_session_key,''))>128 then raise exception 'bad_visitor_key'; end if;
  if not exists(select 1 from public.public_profiles pp join public.tenants t on t.id=pp.tenant_id
    where pp.tenant_id=p_tenant_id and pp.listed and t.is_active and t.sub_status<>'expired') then raise exception 'store_unavailable'; end if;
  insert into public.store_events(tenant_id,event_type,visitor_hash,session_hash,product_ref,source,referrer_host,device_type,campaign)
  values(p_tenant_id,p_event_type,md5(p_visitor_key),md5(p_session_key),left(nullif(p_product_ref,''),120),
    left(nullif(p_source,''),120),left(nullif(p_referrer_host,''),160),
    case when p_device_type in ('mobile','tablet','desktop') then p_device_type else 'unknown' end,
    left(nullif(p_campaign,''),120));
end $$;
revoke all on function public.store_track_event(uuid,text,text,text,text,text,text,text,text) from public;
grant execute on function public.store_track_event(uuid,text,text,text,text,text,text,text,text) to anon,authenticated;

create or replace function public.store_analytics_summary(
  p_from timestamptz default now()-interval '30 days',p_to timestamptz default now()
) returns jsonb language plpgsql stable security definer set search_path=public as $$
declare tid uuid:=public.cx_my_tenant(); role_name text:=public.cx_my_role(); r jsonb;
begin
  if tid is null or role_name not in ('cfo','branch_manager','cashier','accountant') then raise exception 'forbidden'; end if;
  if p_from is null or p_to is null or p_from>=p_to or p_to>now()+interval '1 day' then raise exception 'bad_range'; end if;
  with ev as (
    select e.* from public.store_events e where e.tenant_id=tid and e.created_at>=p_from and e.created_at<p_to
      and (role_name='cfo' or e.branch_id is null or public.cx_can_branch(e.branch_id))
  ), ord as (
    select o.* from public.store_orders o where o.tenant_id=tid and o.created_at>=p_from and o.created_at<p_to and o.status<>'cancelled'
      and (role_name='cfo' or o.branch_id is null or public.cx_can_branch(o.branch_id))
  ), paid as (select * from ord where payment_status='paid'),
  metrics as (
    select count(*) filter(where event_type='store_view') visits,
      count(distinct visitor_hash) filter(where event_type='store_view') unique_visitors,
      count(distinct session_hash) sessions,count(*) filter(where event_type='product_view') product_views,
      count(*) filter(where event_type='product_click') product_clicks,count(*) filter(where event_type='contact_click') contact_clicks,
      count(*) filter(where event_type='add_to_cart') add_to_cart,count(*) filter(where event_type='checkout_started') checkout_started,
      count(*) filter(where event_type='order_placed') order_events,count(*) filter(where event_type='purchase') purchases from ev
  ), order_metrics as (
    select count(*) orders,count(*) filter(where payment_status='paid') paid_orders,
      coalesce(sum(total) filter(where payment_status='paid'),0) revenue,
      coalesce(round(avg(total) filter(where payment_status='paid')),0) average_order_value from ord
  ), repeat_metrics as (
    select count(*) repeat_customers from (select customer_id from paid group by customer_id having count(*)>=2) x
  ), returning_metrics as (
    select count(*) returning_visitors from (select visitor_hash from ev where event_type='store_view' group by visitor_hash having count(*)>=2) x
  )
  select jsonb_build_object(
    'visits',m.visits,'unique_visitors',m.unique_visitors,'sessions',m.sessions,'product_views',m.product_views,
    'product_clicks',m.product_clicks,'contact_clicks',m.contact_clicks,'add_to_cart',m.add_to_cart,
    'checkout_started',m.checkout_started,'order_events',m.order_events,'orders',om.orders,'paid_orders',om.paid_orders,
    'purchases',m.purchases,'revenue',om.revenue,'average_order_value',om.average_order_value,
    'repeat_customers',rm.repeat_customers,'returning_visitors',vm.returning_visitors,
    'conversion_rate',case when m.unique_visitors>0 then round(om.paid_orders::numeric*100/m.unique_visitors,2) else 0 end,
    'checkout_conversion_rate',case when m.checkout_started>0 then round(om.paid_orders::numeric*100/m.checkout_started,2) else 0 end,
    'cart_conversion_rate',case when m.add_to_cart>0 then round(om.paid_orders::numeric*100/m.add_to_cart,2) else 0 end,
    'top_products',(select coalesce(jsonb_agg(jsonb_build_object('product_name',x.product_name,'qty',x.qty,'revenue',x.revenue) order by x.qty desc),'[]'::jsonb)
      from (select oi.product_name,sum(oi.qty)::bigint qty,sum(oi.line_total)::bigint revenue from public.store_order_items oi
        join paid po on po.id=oi.order_id and po.tenant_id=oi.tenant_id group by oi.product_name order by sum(oi.qty) desc limit 10) x),
    'top_viewed_products',(select coalesce(jsonb_agg(jsonb_build_object('product_ref',x.product_ref,'views',x.views) order by x.views desc),'[]'::jsonb)
      from (select product_ref,count(*) views from ev where event_type='product_view' and product_ref is not null group by product_ref order by count(*) desc limit 10) x),
    'sources',(select coalesce(jsonb_agg(jsonb_build_object('source',x.source,'visits',x.visits) order by x.visits desc),'[]'::jsonb)
      from (select coalesce(nullif(source,''),nullif(referrer_host,''),'direct') source,count(*) visits from ev where event_type='store_view' group by 1 order by count(*) desc limit 10) x),
    'campaigns',(select coalesce(jsonb_agg(jsonb_build_object('campaign',x.campaign,'visits',x.visits) order by x.visits desc),'[]'::jsonb)
      from (select coalesce(nullif(campaign,''),'بدون حملة') campaign,count(*) visits from ev where event_type='store_view' group by 1 order by count(*) desc limit 10) x),
    'devices',(select coalesce(jsonb_agg(jsonb_build_object('device',x.device,'visits',x.visits) order by x.visits desc),'[]'::jsonb)
      from (select coalesce(nullif(device_type,''),'unknown') device,count(*) visits from ev where event_type='store_view' group by 1 order by count(*) desc limit 10) x),
    'branches',(select coalesce(jsonb_agg(jsonb_build_object('branch_id',x.branch_id,'branch_name',coalesce(b.name,'بدون فرع'),'orders',x.orders,'paid_orders',x.paid_orders,'revenue',x.revenue) order by x.revenue desc),'[]'::jsonb)
      from (select branch_id,count(*) orders,count(*) filter(where payment_status='paid') paid_orders,
        coalesce(sum(total) filter(where payment_status='paid'),0) revenue from ord group by branch_id) x left join public.branches b on b.id=x.branch_id)
  ) into r from metrics m cross join order_metrics om cross join repeat_metrics rm cross join returning_metrics vm;
  return coalesce(r,'{}'::jsonb);
end $$;
