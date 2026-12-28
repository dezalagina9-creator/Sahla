create or replace function public.sahla_support_destination(p_tenant_id uuid,p_branch_id uuid,p_scope text)
returns text language plpgsql security definer set search_path=public as $$
declare v_number text;
begin
 if p_scope='platform' then select value into v_number from public.platform_settings where key='whatsapp' limit 1;
 elsif p_scope='activity' then
   if p_branch_id is not null then select nullif(regexp_replace(coalesce(branch_whatsapp,''),'[^0-9]','','g'),'') into v_number from public.store_branch_settings where tenant_id=p_tenant_id and branch_id=p_branch_id limit 1; end if;
   if coalesce(v_number,'')='' then select nullif(regexp_replace(coalesce(whatsapp,''),'[^0-9]','','g'),'') into v_number from public.public_profiles where tenant_id=p_tenant_id limit 1; end if;
 end if;
 return nullif(regexp_replace(coalesce(v_number,''),'[^0-9]','','g'),'');
end; $$;
revoke all on function public.sahla_support_destination(uuid,uuid,text) from public;
grant execute on function public.sahla_support_destination(uuid,uuid,text) to anon,authenticated;
