-- patch-105: أنواع مخازن جديدة (بيع / خامات / صيانة / مستلزمات صيانة) — اختياري، الأنواع القديمة شغّالة زي ما هي
alter table warehouses drop constraint if exists warehouses_kind_check;
alter table warehouses add constraint warehouses_kind_check check (kind in ('main','branch','damaged','returns','transit','sales','raw','maintenance','maint_supplies'));
-- ===== ROLLBACK (شغّله لو عايز ترجع): =====
-- update warehouses set kind='main' where kind in ('raw','maintenance','maint_supplies'); update warehouses set kind='branch' where kind='sales';
-- alter table warehouses drop constraint warehouses_kind_check;
-- alter table warehouses add constraint warehouses_kind_check check (kind in ('main','branch','damaged','returns','transit'));
