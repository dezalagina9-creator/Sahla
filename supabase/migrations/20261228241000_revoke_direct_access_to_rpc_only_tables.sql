-- These records are only accessed through vetted SECURITY DEFINER RPCs.
-- RLS without policies already denies access; remove unnecessary table grants as defense in depth.
revoke all on table public.rest_customers from anon, authenticated;
revoke all on table public.tenant_counters from anon, authenticated;
