create or replace function public.finance_guard_manual_write()
returns trigger language plpgsql security definer set search_path=public
as $$
declare v_role text:=public.cx_my_role(); v_tenant uuid:=public.cx_my_tenant(); v_has_branches boolean; v_party_kind text;
begin
 if auth.uid() is null then return new; end if;
 if v_tenant is null or new.tenant_id<>v_tenant then raise exception 'forbidden_tenant'; end if;
 select has_branches into v_has_branches from public.tenants where id=v_tenant;
 if tg_table_name='finance_journals' then
  case new.source_type
   when 'manual' then if v_role not in ('cfo','accountant') or not public.cx_has_screen('acc_journals') then raise exception 'forbidden_screen'; end if;
   when 'expense' then if v_role not in ('cfo','accountant') or not public.cx_has_screen('acc_expenses') then raise exception 'forbidden_screen'; end if;
   when 'cash_transfer' then if v_role not in ('cfo','accountant') or not public.cx_has_screen('acc_transfers') then raise exception 'forbidden_screen'; end if;
   when 'opening_balance' then if v_role not in ('cfo','accountant') or not public.cx_has_screen('acc_journals') then raise exception 'forbidden_screen'; end if;
   when 'party_ledger' then
    if v_role not in ('cfo','accountant','branch_manager') or not public.cx_has_screen('debts') then raise exception 'forbidden_screen'; end if;
    select party_kind into v_party_kind from public.party_ledger where id=new.source_id and tenant_id=v_tenant;
    if v_party_kind not in ('customer','supplier') then raise exception 'forbidden_party_kind'; end if;
   when 'maintenance' then
    if v_role not in ('cfo','branch_manager') or not public.cx_has_screen('maintenance_orders') then raise exception 'forbidden_screen'; end if;
   else return new;
  end case;
  if v_has_branches and v_role<>'cfo' and new.branch_id is null and new.source_type not in ('party_ledger','opening_balance') then raise exception 'branch_required'; end if;
  if new.branch_id is not null and not public.cx_can_branch(new.branch_id) then raise exception 'forbidden_branch'; end if;
 elsif tg_table_name='finance_accounts' then
  if new.code not in ('1000','1100','1200','1300','1500','1110','1120','2000','2100','2200','2300','2400','3000','3100','3200','3300','4000','4100','4200','4300','4900','5000','5100','6000','6100','6200','6300','6400','6500','6600','6900') then
   if v_role not in ('cfo','accountant') or not public.cx_has_screen('acc_accounts') then raise exception 'forbidden_screen'; end if;
  end if;
 end if;
 return new;
end $$;
