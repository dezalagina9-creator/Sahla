create or replace function public.finance_daily_cost_report(p_from date,p_to date,p_branch_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path=public
as $function$
declare tid uuid:=public.cx_my_tenant(); r text:=public.cx_my_role(); v_has_branches boolean; result jsonb;
begin
 if auth.uid() is null or tid is null or r not in ('cfo','accountant') or not public.cx_has_screen('acc_profit_loss') then raise exception 'forbidden'; end if;
 if p_from is null or p_to is null or p_from>p_to or p_to-p_from>366 then raise exception 'bad_date_range'; end if;
 if p_branch_id is not null and not public.cx_can_branch(p_branch_id) then raise exception 'forbidden_branch'; end if;
 select has_branches into v_has_branches from public.tenants where id=tid;
 select coalesce(jsonb_agg(jsonb_build_object(
  'date',d.entry_day,'sales_revenue',d.sales_revenue,'cost_of_goods_sold',d.cogs,
  'maintenance_expenses',d.maintenance,'other_operating_expenses',d.other_expenses,
  'total_cost',d.cogs+d.maintenance+d.other_expenses,'inventory_purchases',d.purchases,
  'customer_debt_added',d.customer_debt_added,'customer_collections',d.customer_collections,
  'supplier_debt_added',d.supplier_debt_added,'supplier_payments',d.supplier_payments
 ) order by d.entry_day),'[]'::jsonb) into result
 from (
  select j.entry_date entry_day,
   coalesce(sum(case when a.account_type='revenue' then l.credit-l.debit else 0 end),0)::bigint sales_revenue,
   coalesce(sum(case when a.code='5100' then l.debit-l.credit else 0 end),0)::bigint cogs,
   coalesce(sum(case when a.code='6600' then l.debit-l.credit else 0 end),0)::bigint maintenance,
   coalesce(sum(case when a.account_type='expense' and a.code not in ('5100','6600') then l.debit-l.credit else 0 end),0)::bigint other_expenses,
   coalesce(sum(case when a.code='1200' then l.debit else 0 end),0)::bigint customer_debt_added,
   coalesce(sum(case when a.code='1200' then l.credit else 0 end),0)::bigint customer_collections,
   coalesce(sum(case when a.code='2100' then l.credit else 0 end),0)::bigint supplier_debt_added,
   coalesce(sum(case when a.code='2100' then l.debit else 0 end),0)::bigint supplier_payments,
   coalesce((select sum(jp.total_debit) from public.finance_journals jp where jp.tenant_id=tid and jp.status='posted' and jp.source_type='purchase' and jp.entry_date=j.entry_date and ((p_branch_id is not null and jp.branch_id=p_branch_id) or (p_branch_id is null and (public.cx_can_report_all() or not v_has_branches or (jp.branch_id is not null and public.cx_can_branch(jp.branch_id)))))),0)::bigint purchases
  from public.finance_journals j
  join public.finance_journal_lines l on l.journal_id=j.id and l.tenant_id=j.tenant_id
  join public.finance_accounts a on a.id=l.account_id and a.tenant_id=l.tenant_id
  where j.tenant_id=tid and j.status='posted' and j.entry_date between p_from and p_to
   and ((p_branch_id is not null and j.branch_id=p_branch_id) or (p_branch_id is null and (public.cx_can_report_all() or not v_has_branches or (j.branch_id is not null and public.cx_can_branch(j.branch_id)))))
  group by j.entry_date
 ) d;
 return result;
end $function$;
revoke all on function public.finance_daily_cost_report(date,date,uuid) from public,anon;
grant execute on function public.finance_daily_cost_report(date,date,uuid) to authenticated;
