create or replace function public.nv_create_branch(p_name text)
returns jsonb language plpgsql security definer set search_path=public
as $function$
declare tid uuid:=public.cx_my_tenant(); t public.tenants; br public.branches; wh uuid; pp public.public_profiles;
begin
 if auth.uid() is null or public.cx_my_role()<>'cfo' or tid is null or not public.cx_has_screen('owner_settings') then raise exception 'forbidden'; end if;
 if length(trim(coalesce(p_name,'')))<2 or length(trim(p_name))>100 then raise exception 'bad_branch_name'; end if;
 select * into t from public.tenants where id=tid and is_active and sub_status not in ('expired','suspended') for update;
 if not found then raise exception 'tenant_unavailable'; end if;
 if exists(select 1 from public.branches where tenant_id=tid and lower(name)=lower(trim(p_name))) then raise exception 'branch_name_exists'; end if;
 if (select count(*) from public.branches where tenant_id=tid and is_active)>=greatest(t.planned_branches,1) then raise exception 'branch_limit_reached'; end if;
 insert into public.branches(tenant_id,name,code,is_active) values(tid,trim(p_name),'BR-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,6)),true) returning * into br;
 insert into public.warehouses(tenant_id,branch_id,name,kind) values(tid,br.id,br.name||' - المخزن الرئيسي','branch') returning id into wh;
 insert into public.warehouses(tenant_id,branch_id,name,kind) values(tid,br.id,br.name||' - مخزن التالف','damaged'),(tid,br.id,br.name||' - مخزن المرتجعات','returns');
 select * into pp from public.public_profiles where tenant_id=tid;
 insert into public.store_branch_settings(tenant_id,branch_id,is_store_enabled,store_name,delivery_enabled,pickup_enabled,delivery_fee,minimum_order)
 values(tid,br.id,true,br.name,coalesce(pp.delivers,false),true,coalesce((t.settings->>'store_delivery_fee')::bigint,(t.settings->>'delivery_fee')::bigint,0),0);
 return jsonb_build_object('branch_id',br.id,'branch_name',br.name,'warehouse_id',wh,'branch_code',br.code,'planned_branches',t.planned_branches);
end $function$;
create or replace function public.nv_set_modules(p_modules text[])
returns void language plpgsql security definer set search_path=public
as $function$
begin
 if auth.uid() is null or public.cx_my_role()<>'cfo' or not public.cx_has_screen('owner_settings') then raise exception 'forbidden'; end if;
 update public.tenants set modules=(select coalesce(array_agg(distinct m),'{}') from unnest(coalesce(p_modules,'{}'::text[])) m
 where m in ('inventory','purchasing','hr','finance','reports','sales','services','restaurant','contracting','manufacturing'))
 where id=public.cx_my_tenant();
end $function$;
