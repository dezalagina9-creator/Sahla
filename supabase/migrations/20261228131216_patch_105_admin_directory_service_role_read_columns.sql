-- Minimal column-level read access for the server-side admin-directory Edge Function.
-- RLS stays enabled. No privileges are granted to anon or authenticated.
grant select (id, name, business_type, created_at, is_active, sub_status)
  on public.tenants to service_role;
grant select (user_id, is_active)
  on public.profiles to service_role;
grant select (id, tenant_id, phone, name, created_at, auth_user_id, email, avatar_url, auth_provider)
  on public.store_customers to service_role;
grant select (id, tenant_id, phone, name, created_at)
  on public.rest_customers to service_role;
grant select (id, tenant_id, name, phone, created_at)
  on public.svc_clients to service_role;
grant select (id, tenant_id, customer_id, total, created_at, status)
  on public.store_orders to service_role;
grant select (id, tenant_id, customer_id, total, created_at, status)
  on public.rest_orders to service_role;
grant select (id, tenant_id, client_id, price, paid, starts_at, created_at, status)
  on public.svc_bookings to service_role;
grant select (id, created_at)
  on public.store_events to service_role;
grant select (id, status)
  on public.payment_requests to service_role;
