-- patch-84: never accept the same transfer reference twice, even after a rejected proof
drop index if exists public.store_payment_proofs_unique_reference;
create unique index store_payment_proofs_unique_reference
 on public.store_payment_proofs(tenant_id,method,reference);
