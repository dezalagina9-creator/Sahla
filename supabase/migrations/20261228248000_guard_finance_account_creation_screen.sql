create or replace function public.finance_create_account(
 p_code text,p_name text,p_name_en text,p_parent_id uuid,p_account_type text,p_normal_balance text
) returns uuid language plpgsql security definer set search_path=public
as $function$
declare tid uuid:=public.cx_my_tenant(); parent public.finance_accounts; new_id uuid;
begin
 if auth.uid() is null or tid is null or public.cx_my_role() not in ('cfo','accountant') or not public.cx_has_screen('acc_accounts') then raise exception 'forbidden'; end if;
 if coalesce(trim(p_code),'') !~ '^[0-9A-Za-z.-]{2,20}$' or length(trim(coalesce(p_name,''))) not between 2 and 100 then raise exception 'bad_account'; end if;
 if p_account_type not in ('asset','liability','equity','revenue','expense') or p_normal_balance not in ('debit','credit') then raise exception 'bad_account_type'; end if;
 select * into parent from public.finance_accounts where id=p_parent_id and tenant_id=tid and is_group and is_active;
 if not found or parent.account_type<>p_account_type then raise exception 'bad_parent'; end if;
 insert into public.finance_accounts(tenant_id,parent_id,code,name,name_en,account_type,normal_balance,is_group,allow_manual_entry)
 values(tid,p_parent_id,trim(p_code),trim(p_name),nullif(trim(p_name_en),''),p_account_type,p_normal_balance,false,true)
 returning id into new_id;
 return new_id;
end $function$;
