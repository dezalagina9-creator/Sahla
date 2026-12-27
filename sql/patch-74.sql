-- patch-74: calculate conversion rates from distinct visitor/session events, not raw event counts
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
      count(*) filter(where event_type='order_placed') order_events,count(*) filter(where event_type='purchase') purchases,
      count(distinct visitor_hash) filter(where event_type='purchase') purchase_visitors,
      count(distinct session_hash) filter(where event_type='purchase') purchase_sessions,
      count(distinct session_hash) filter(where event_type='checkout_started') checkout_sessions,
      count(distinct session_hash) filter(where event_type='add_to_cart') cart_sessions
    from ev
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
    'conversion_rate',case when m.unique_visitors>0 then round(m.purchase_visitors::numeric*100/m.unique_visitors,2) else 0 end,
    'checkout_conversion_rate',case when m.checkout_sessions>0 then round(m.purchase_sessions::numeric*100/m.checkout_sessions,2) else 0 end,
    'cart_conversion_rate',case when m.cart_sessions>0 then round(m.purchase_sessions::numeric*100/m.cart_sessions,2) else 0 end,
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
