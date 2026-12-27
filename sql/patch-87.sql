-- patch-87: allow bank-paid purchase orders in the database constraint
alter table public.purchase_orders drop constraint if exists purchase_orders_pay_kind_check;
alter table public.purchase_orders add constraint purchase_orders_pay_kind_check
 check(pay_kind in ('cash','bank','credit'));
