-- patch-92: prevent reusing the same external refund reference for multiple return requests
create unique index if not exists store_return_requests_unique_refund_reference
 on public.store_return_requests(tenant_id,lower(refund_reference))
 where refund_reference is not null;
