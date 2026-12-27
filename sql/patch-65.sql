-- patch-65: normalize restaurant COD and gateway payment methods before GL posting
create or replace function public.finance_normalize_restaurant_payment_method()
returns trigger language plpgsql security definer set search_path=public as $$
declare invoice_channel text;
begin
  select channel into invoice_channel from public.invoices where id=new.invoice_id and tenant_id=new.tenant_id;
  if invoice_channel='restaurant' then
    if lower(coalesce(new.method,'')) in ('cod','cash_on_delivery','cash') then
      new.method:='cash';
    elsif lower(coalesce(new.method,'')) in ('paymob','kashier','card','bank') then
      new.method:='card';
    elsif lower(coalesce(new.method,''))='credit' then
      new.method:='credit';
    else
      raise exception 'unsupported_restaurant_payment_method';
    end if;
  end if;
  return new;
end $$;
revoke all on function public.finance_normalize_restaurant_payment_method() from public,anon,authenticated;
drop trigger if exists a_normalize_restaurant_payment_method on public.payments;
create trigger a_normalize_restaurant_payment_method
before insert on public.payments
for each row execute function public.finance_normalize_restaurant_payment_method();
