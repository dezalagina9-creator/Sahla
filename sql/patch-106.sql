-- patch-106: ربط صنف المنيو ببنّاء (صفحة اختيار الحجم/الإضافات/إزالة المكونات)
alter table menu_items add column if not exists builder_id uuid references menu_builders(id) on delete set null;
create or replace function rs_item_builders(p_code text) returns jsonb language sql stable security definer set search_path=public as $$
  select coalesce(jsonb_object_agg(mi.id::text, mi.builder_id::text), '{}'::jsonb)
  from menu_items mi join tenants t on t.id = mi.tenant_id
  where t.code = lower(p_code) and t.is_active and mi.builder_id is not null and mi.is_available;
$$;
grant execute on function rs_item_builders(text) to anon, authenticated;
-- ===== ROLLBACK =====
-- drop function if exists rs_item_builders(text);
-- alter table menu_items drop column if exists builder_id;
