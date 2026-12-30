-- patch-108: نوع «تأمينات» ضمن خصومات الموظفين
alter table public.hr_financial_items drop constraint if exists hr_financial_items_item_type_check;
alter table public.hr_financial_items add constraint hr_financial_items_item_type_check check (item_type in ('advance','loan','bonus','penalty','absence_deduction','late_deduction','other_deduction','insurance'));
-- ===== ROLLBACK =====
-- update public.hr_financial_items set item_type='other_deduction' where item_type='insurance';
-- alter table public.hr_financial_items drop constraint hr_financial_items_item_type_check;
-- alter table public.hr_financial_items add constraint hr_financial_items_item_type_check check (item_type in ('advance','loan','bonus','penalty','absence_deduction','late_deduction','other_deduction'));
