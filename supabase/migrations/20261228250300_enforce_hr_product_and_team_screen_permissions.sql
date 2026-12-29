create or replace function public.nv_price_adjust(p_percent numeric,p_ids uuid[],p_round integer default 0,p_target text default 'products')
returns integer language plpgsql security definer set search_path=public
as $function$
declare tn uuid:=public.cx_my_tenant(); n int; k numeric:=1+p_percent/100; rd int:=greatest(coalesce(p_round,0),1);
begin
 if auth.uid() is null or tn is null or public.cx_my_role()<>'cfo' then raise exception 'forbidden'; end if;
 if p_percent is null or p_percent < -90 or p_percent > 500 then raise exception 'bad_percent'; end if;
 if p_target not in ('products','menu') then raise exception 'bad_target'; end if;
 if p_target='menu' then
  if not public.cx_has_screen('rs_menu') then raise exception 'forbidden_screen'; end if;
  update public.menu_items set price=greatest(1,(round(price*k/rd)*rd)::int) where tenant_id=tn and (p_ids is null or id=any(p_ids));
 else
  if not public.cx_has_screen('products') then raise exception 'forbidden_screen'; end if;
  update public.products set price=greatest(1,(round(price*k/rd)*rd)::bigint),updated_at=now() where tenant_id=tn and (p_ids is null or id=any(p_ids));
 end if;
 get diagnostics n=row_count; return n;
end $function$;
create or replace function public.nv_salary_adjust(p_percent numeric,p_ids uuid[])
returns integer language plpgsql security definer set search_path=public
as $function$
declare tn uuid:=public.cx_my_tenant(); n int;
begin
 if auth.uid() is null or tn is null or public.cx_my_role()<>'cfo' or not public.cx_has_screen('hr_payroll') then raise exception 'forbidden'; end if;
 if p_percent is null or p_percent < -90 or p_percent > 300 then raise exception 'bad_percent'; end if;
 update public.employees set salary=round(salary*(1+p_percent/100))::bigint where tenant_id=tn and (p_ids is null or id=any(p_ids));
 get diagnostics n=row_count; return n;
end $function$;
create or replace function public.nv_set_discount(p_ids uuid[],p_pct integer)
returns integer language plpgsql security definer set search_path=public
as $function$
declare tn uuid:=public.cx_my_tenant(); n int;
begin
 if auth.uid() is null or tn is null or public.cx_my_role() not in ('cfo','branch_manager') or not public.cx_has_screen('rs_menu') then raise exception 'forbidden'; end if;
 if p_pct is null or p_pct<0 or p_pct>90 then raise exception 'bad_percent'; end if;
 update public.menu_items set discount_pct=p_pct where tenant_id=tn and id=any(p_ids);
 get diagnostics n=row_count; return n;
end $function$;
create or replace function public.nv_team_update(p_user uuid,p_branch_ids uuid[],p_screens text[],p_active boolean,p_set_screens boolean default false,p_set_branches boolean default false)
returns void language plpgsql security definer set search_path=public
as $function$
declare tn uuid:=public.cx_my_tenant(); t public.profiles; bid uuid;
begin
 if auth.uid() is null or tn is null or public.cx_my_role()<>'cfo' or not public.cx_has_screen('owner_settings') then raise exception 'forbidden'; end if;
 select * into t from public.profiles where user_id=p_user and tenant_id=tn;
 if not found or t.role in ('cfo','super_admin') then raise exception 'forbidden'; end if;
 if p_set_branches then
  foreach bid in array coalesce(p_branch_ids,'{}'::uuid[]) loop
   if not exists(select 1 from public.branches b where b.id=bid and b.tenant_id=tn and b.is_active) then raise exception 'bad_branch_assignment'; end if;
  end loop;
 end if;
 update public.profiles set is_active=coalesce(p_active,is_active),
  screens=case when p_set_screens then p_screens else screens end,
  branch_ids=case when p_set_branches then coalesce(p_branch_ids,'{}'::uuid[]) else branch_ids end
 where user_id=p_user and tenant_id=tn;
end $function$;
