-- patch-48: pin search_path for trigger and tenant validation functions
alter function public.cx_audit_immutable() set search_path = pg_catalog, public;
alter function public.cx_invoice_immutable() set search_path = pg_catalog, public;
alter function public.cx_tenant_ok(public.tenants) set search_path = pg_catalog, public;
alter function public.tenants_fix_engines() set search_path = pg_catalog, public;
