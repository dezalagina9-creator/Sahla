-- patch-82: bind each online checkout callback to a single active store-order payment attempt
alter table public.store_orders add column if not exists payment_attempt_ref text;
alter table public.store_orders add column if not exists payment_attempt_reset_at timestamptz;
alter table public.store_orders add column if not exists payment_attempt_reset_by uuid references auth.users(id);
alter table public.store_orders add column if not exists payment_attempt_reset_verified boolean not null default false;

create or replace function public.store_reset_payment_attempt(p_order uuid,p_verified_no_charge boolean)
returns jsonb language plpgsql security definer set search_path=public as $$
declare o public.store_orders;
begin
 if auth.uid() is null or public.cx_my_role() not in ('cfo','branch_manager','cashier') then raise exception 'forbidden'; end if;
 if p_verified_no_charge is distinct from true then raise exception 'gateway_verification_required'; end if;
 select * into o from public.store_orders where id=p_order and tenant_id=public.cx_my_tenant() for update;
 if not found then raise exception 'not_found'; end if;
 if o.status in ('delivered','cancelled') or o.payment_status<>'unpaid' then raise exception 'payment_attempt_not_resettable'; end if;
 if o.payment_method not in ('kashier','paymob') or o.payment_attempt_ref is null then raise exception 'no_pending_payment_attempt'; end if;
 update public.store_orders set payment_method='cod',payment_attempt_ref=null,
  payment_attempt_reset_at=now(),payment_attempt_reset_by=auth.uid(),payment_attempt_reset_verified=true,updated_at=now()
 where id=o.id;
 return jsonb_build_object('ok',true,'payment_method','cod','reset_at',now());
end $$;
revoke all on function public.store_reset_payment_attempt(uuid,boolean) from public;
grant execute on function public.store_reset_payment_attempt(uuid,boolean) to authenticated;
