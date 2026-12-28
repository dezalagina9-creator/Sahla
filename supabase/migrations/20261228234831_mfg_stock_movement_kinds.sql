-- Extend the immutable stock movement ledger with production consumption and finished-goods receipts.
alter table public.stock_movements drop constraint if exists stock_movements_kind_check;
alter table public.stock_movements add constraint stock_movements_kind_check
check (kind = any (array['purchase','sale','return','adjust','transfer_out','transfer_in','damage','opening','count','destroy','production_issue','production_output','production_return']::text[]));
