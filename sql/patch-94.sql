-- patch-94: public discovery cover/gallery imagery and proximity-aware recommendation ranking
create or replace function public.pub_search2(
  p_category text default null,p_acts text[] default null,p_lat double precision default null,p_lng double precision default null,
  p_q text default null,p_limit integer default 20,p_offset integer default 0,p_radius_km double precision default null,
  p_sort text default 'recommended'
) returns jsonb language sql stable security definer set search_path=public as $$
  select coalesce(jsonb_agg(to_jsonb(r)),'[]'::jsonb) from (
    select z.id,z.name,z.code,z.business_type,z.category,z.subcategory,z.logo_url,z.cover_url,z.gallery_urls,
      z.address,z.phone,z.whatsapp,z.delivers,z.hours,z.activities,
      round(z.d::numeric,1) as distance_km,round(z.rating_average,2) as rating_average,
      z.rating_count,z.visits_30d,z.orders_30d,z.sold_units_30d,
      round(((z.rating_average*z.rating_count)+(3.5*3))/(z.rating_count+3)
        +least(z.verified_count,z.rating_count)::numeric/greatest(z.rating_count,1)*0.05,3) as rank_score,
      round((100*(
        0.55*((((z.rating_average*z.rating_count)+(3.5*3))/(z.rating_count+3))/5.0)
        +0.30*(case when z.d is null then 0 else exp(-z.d/8.0) end)
        +0.15*least(ln(1+z.visits_30d+z.orders_30d*2)/ln(101),1)
      ))::numeric,1) as recommendation_score
    from (
      select t.id,t.name,t.code,t.business_type,p.category,p.subcategory,p.logo_url,p.cover_url,
        case when jsonb_typeof(p.store->'gallery')='array' then p.store->'gallery' else '[]'::jsonb end as gallery_urls,
        p.address,p.phone,p.whatsapp,p.delivers,p.hours,t.activities,
        case when p_lat is null or p_lng is null or not p.location_confirmed or p.lat is null or p.lng is null then null
          else 6371*2*asin(sqrt(least(1,
            power(sin(radians(p.lat-p_lat)/2),2)
            +cos(radians(p_lat))*cos(radians(p.lat))*power(sin(radians(p.lng-p_lng)/2),2)
          ))) end as d,
        coalesce(rv.rating_average,0)::numeric as rating_average,
        coalesce(rv.rating_count,0)::bigint as rating_count,
        coalesce(rv.verified_count,0)::bigint as verified_count,
        coalesce(v.visits_30d,0)::bigint as visits_30d,
        coalesce(s.orders_30d,0)::bigint as orders_30d,
        coalesce(s.sold_units_30d,0)::numeric as sold_units_30d
      from public.public_profiles p join public.tenants t on t.id=p.tenant_id
      left join lateral (
        select avg(r.rating)::numeric as rating_average,count(*)::bigint as rating_count,
          count(*) filter(where r.verified_purchase)::bigint as verified_count
        from public.store_reviews r where r.tenant_id=t.id and r.status='published'
      ) rv on true
      left join lateral (
        select count(*)::bigint as visits_30d from public.store_events e
        where e.tenant_id=t.id and e.event_type='store_view' and e.created_at>=now()-interval '30 days'
      ) v on true
      left join lateral (
        select
          (select count(*) from public.rest_orders ro where ro.tenant_id=t.id and ro.status='delivered' and ro.created_at>=now()-interval '30 days')
          +(select count(*) from public.store_orders so where so.tenant_id=t.id and so.status='delivered' and so.created_at>=now()-interval '30 days') as orders_30d,
          coalesce((select sum(ri.qty) from public.rest_order_items ri join public.rest_orders ro on ro.id=ri.order_id
            where ro.tenant_id=t.id and ro.status='delivered' and ro.created_at>=now()-interval '30 days'),0)
          +coalesce((select sum(si.qty) from public.store_order_items si join public.store_orders so on so.id=si.order_id
            where so.tenant_id=t.id and so.status='delivered' and so.created_at>=now()-interval '30 days'),0) as sold_units_30d
      ) s on true
      where p.listed and t.is_active and t.sub_status<>'expired'
        and (p_category is null or p.category=p_category)
        and ((p_acts is null and coalesce(p_q,'')='')
          or (p_acts is not null and t.activities && p_acts)
          or (coalesce(p_q,'')<>'' and (t.name ilike '%'||p_q||'%' or p.description ilike '%'||p_q||'%')))
    ) z
    where (p_radius_km is null or (z.d is not null and z.d<=p_radius_km))
    order by
      case when p_sort='recommended' then (
        0.55*((((z.rating_average*z.rating_count)+(3.5*3))/(z.rating_count+3))/5.0)
        +0.30*(case when z.d is null then 0 else exp(-z.d/8.0) end)
        +0.15*least(ln(1+z.visits_30d+z.orders_30d*2)/ln(101),1)
      ) end desc nulls last,
      case when p_sort='rating' then ((z.rating_average*z.rating_count)+(3.5*3))/(z.rating_count+3)
        +least(z.verified_count,z.rating_count)::numeric/greatest(z.rating_count,1)*0.05 end desc nulls last,
      case when p_sort='visits' then z.visits_30d end desc nulls last,
      case when p_sort='sales' then z.sold_units_30d end desc nulls last,
      case when p_sort in ('nearby','recommended') then z.d end asc nulls last,
      z.name
    limit least(greatest(p_limit,1),50) offset greatest(p_offset,0)
  ) r
$$;
revoke all on function public.pub_search2(text,text[],double precision,double precision,text,integer,integer,double precision,text) from public;
grant execute on function public.pub_search2(text,text[],double precision,double precision,text,integer,integer,double precision,text) to anon,authenticated;
