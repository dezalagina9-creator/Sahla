create table if not exists public.support_reports (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  branch_id uuid null references public.branches(id) on delete set null,
  reporter_user_id uuid null references auth.users(id) on delete set null,
  reporter_name text null,
  reporter_phone text null,
  report_scope text not null default 'activity' check (report_scope in ('activity','platform')),
  message text not null check (char_length(btrim(message)) between 10 and 3000),
  status text not null default 'new' check (status in ('new','in_progress','resolved','closed')),
  whatsapp_opened_at timestamptz null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists support_reports_tenant_created_idx on public.support_reports(tenant_id, created_at desc);
create index if not exists support_reports_status_created_idx on public.support_reports(status, created_at desc);
alter table public.support_reports enable row level security;
drop policy if exists support_reports_read on public.support_reports;
create policy support_reports_read on public.support_reports for select to authenticated using (cx_is_super() or (tenant_id = cx_my_tenant() and cx_my_role() = 'cfo'));
drop policy if exists support_reports_update on public.support_reports;
create policy support_reports_update on public.support_reports for update to authenticated using (cx_is_super() or (tenant_id = cx_my_tenant() and cx_my_role() = 'cfo')) with check (cx_is_super() or (tenant_id = cx_my_tenant() and cx_my_role() = 'cfo'));
create or replace function public.sahla_submit_support_report(p_tenant_id uuid,p_branch_id uuid,p_scope text,p_message text,p_reporter_name text default null,p_reporter_phone text default null)
returns uuid language plpgsql security definer set search_path=public,auth as $$
declare v_id uuid;
begin
 if p_scope not in ('activity','platform') then raise exception 'invalid_report_scope'; end if;
 if p_message is null or char_length(btrim(p_message))<10 or char_length(p_message)>3000 then raise exception 'invalid_report_message'; end if;
 if not exists(select 1 from public.tenants where id=p_tenant_id and is_active=true) then raise exception 'activity_unavailable'; end if;
 if p_branch_id is not null and not exists(select 1 from public.branches where id=p_branch_id and tenant_id=p_tenant_id) then raise exception 'invalid_report_branch'; end if;
 insert into public.support_reports(tenant_id,branch_id,reporter_user_id,reporter_name,reporter_phone,report_scope,message)
 values(p_tenant_id,p_branch_id,auth.uid(),nullif(left(btrim(coalesce(p_reporter_name,'')),80),''),nullif(left(regexp_replace(coalesce(p_reporter_phone,''),'[^0-9+]','','g'),20),''),p_scope,btrim(p_message)) returning id into v_id;
 return v_id;
end; $$;
revoke all on function public.sahla_submit_support_report(uuid,uuid,text,text,text,text) from public;
grant execute on function public.sahla_submit_support_report(uuid,uuid,text,text,text,text) to anon,authenticated;
