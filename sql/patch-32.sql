-- patch-32: supporting indexes for marketplace delivery and moderation foreign keys
create index if not exists store_events_branch_created_idx on public.store_events(branch_id,created_at desc) where branch_id is not null;
create index if not exists store_reviews_customer_created_idx on public.store_reviews(customer_id,created_at desc);
create index if not exists merchant_settlements_branch_status_idx on public.merchant_settlements(branch_id,status,created_at desc) where branch_id is not null;
create unique index if not exists rest_orders_delivery_qr_hash_uidx on public.rest_orders(delivery_qr_hash) where delivery_qr_hash is not null;
