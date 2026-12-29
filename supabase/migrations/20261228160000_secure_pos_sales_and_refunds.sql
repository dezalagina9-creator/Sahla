
alter table public.invoice_items
  add column if not exists ref_invoice_item_id uuid
  references public.invoice_items(id);

create index if not exists ii_ref_invoice_item_idx
  on public.invoice_items(ref_invoice_item_id)
  where ref_invoice_item_id is not null;

create unique index if not exists ii_return_original_line_uidx
  on public.invoice_items(invoice_id, ref_invoice_item_id)
  where ref_invoice_item_id is not null;

create or replace function public.cx_post_sale(p jsonb)
returns text
language plpgsql
security invoker
set search_path = public
as $function$
declare
  v_id uuid := nullif(p->>'id','')::uuid;
  v_branch uuid := nullif(p->>'branch_id','')::uuid;
  v_shift uuid := nullif(p->>'shift_id','')::uuid;
  v_tenant uuid := public.cx_my_tenant();
  v_is_return boolean := coalesce((p->>'is_return')::boolean,false);
  v_ref_invoice uuid := nullif(p->>'ref_invoice_id','')::uuid;
  v_original public.invoices;
  v_existing_tenant uuid;
  v_product public.products;
  v_original_item public.invoice_items;
  v_customer uuid;
  v_item jsonb;
  v_pay jsonb;
  v_mv jsonb;
  v_lines jsonb := '[]'::jsonb;
  v_qty numeric;
  v_prev_qty numeric;
  v_remaining numeric;
  v_prev_discount bigint;
  v_prev_tax bigint;
  v_line_gross bigint;
  v_line_discount bigint;
  v_line_tax bigint;
  v_line_cost bigint;
  v_expected_subtotal bigint := 0;
  v_expected_discount bigint := 0;
  v_expected_tax bigint := 0;
  v_expected_total bigint := 0;
  v_paid bigint := 0;
  v_cash bigint := 0;
  v_non_cash bigint := 0;
  v_change bigint := coalesce(nullif(p->>'change_given','')::bigint,0);
  v_available numeric;
  v_warehouse uuid;
  v_product_id uuid;
  v_expected_qty numeric;
  v_actual_qty numeric;
  v_original_method_paid bigint;
  v_previous_method_refund bigint;
  v_current_method_refund bigint;
  v_item_count integer;
  v_movement_count integer;
begin
  if auth.uid() is null or v_tenant is null then raise exception 'not_authenticated'; end if;
  if not public.cx_has_screen('pos') then raise exception 'لا توجد صلاحية شاشة الكاشير'; end if;
  if v_id is null or nullif(p->>'invoice_no','') is null then raise exception 'بيانات الفاتورة ناقصة'; end if;
  if coalesce(jsonb_typeof(p->'items'),'') <> 'array'
     or jsonb_array_length(coalesce(p->'items','[]'::jsonb)) < 1
     or jsonb_array_length(coalesce(p->'items','[]'::jsonb)) > 500 then
    raise exception 'قائمة أصناف الفاتورة غير صالحة';
  end if;
  if coalesce(jsonb_typeof(p->'payments'),'') <> 'array'
     or coalesce(jsonb_typeof(p->'movements'),'') <> 'array' then
    raise exception 'بيانات الدفع أو حركة المخزون غير صالحة';
  end if;

  select tenant_id into v_existing_tenant from public.invoices where id=v_id;
  if found then
    if v_existing_tenant=v_tenant then return 'duplicate'; end if;
    raise exception 'invoice_id_conflict';
  end if;

  if v_branch is null or not exists(
    select 1 from public.branches b
    where b.id=v_branch and b.tenant_id=v_tenant and b.is_active
  ) or not public.cx_can_branch(v_branch) then
    raise exception 'فرع الفاتورة غير مسموح';
  end if;
  if v_shift is null or not exists(
    select 1 from public.shifts sh
    where sh.id=v_shift and sh.tenant_id=v_tenant
      and sh.branch_id=v_branch and sh.cashier_id=auth.uid() and sh.closed_at is null
  ) then raise exception 'الوردية لا تتبع الفرع المختار أو مغلقة'; end if;

  if v_is_return then
    if v_ref_invoice is null then raise exception 'اختار الفاتورة الأصلية قبل تسجيل المرتجع'; end if;
    select * into v_original from public.invoices
    where id=v_ref_invoice and tenant_id=v_tenant for update;
    if not found or v_original.is_return or v_original.branch_id is distinct from v_branch then
      raise exception 'الفاتورة الأصلية غير صالحة لهذا الفرع';
    end if;
    if v_original.channel <> 'pos' then raise exception 'مرتجع نقطة البيع يجب أن يرتبط بفاتورة نقطة بيع'; end if;
    v_customer := v_original.customer_id;
    if v_change <> 0 then raise exception 'لا يسمح بباقي نقدي في عملية المرتجع'; end if;
  else
    if v_ref_invoice is not null then raise exception 'لا يجوز ربط فاتورة بيع عادية بفاتورة أصلية'; end if;
    if v_change < 0 then raise exception 'قيمة الباقي غير صالحة'; end if;
  end if;

  v_item_count := jsonb_array_length(p->'items');
  v_movement_count := jsonb_array_length(p->'movements');
  if v_movement_count <> v_item_count then raise exception 'حركات المخزون لا تطابق أصناف الفاتورة'; end if;

  for v_item in select value from jsonb_array_elements(p->'items')
  loop
    v_qty := nullif(v_item->>'qty','')::numeric;
    if v_qty is null or v_qty <= 0 or v_qty > 1000000000 then raise exception 'كمية صنف غير صالحة'; end if;

    if v_is_return then
      if nullif(v_item->>'ref_invoice_item_id','') is null then
        raise exception 'كل صنف مرتجع يجب ربطه ببند من الفاتورة الأصلية';
      end if;
      select * into v_original_item
      from public.invoice_items
      where id=(v_item->>'ref_invoice_item_id')::uuid
        and invoice_id=v_original.id and tenant_id=v_tenant
      for update;
      if not found or v_original_item.qty <= 0 then raise exception 'بند المرتجع لا يتبع الفاتورة الأصلية'; end if;
      if nullif(v_item->>'product_id','')::uuid is distinct from v_original_item.product_id then
        raise exception 'الصنف المرتجع لا يطابق بند الفاتورة الأصلية';
      end if;
      if nullif(v_item->>'unit_price','')::bigint is distinct from v_original_item.unit_price then
        raise exception 'سعر المرتجع يجب أن يطابق سعر الفاتورة الأصلية';
      end if;

      select coalesce(sum(ri.qty),0),coalesce(sum(ri.discount),0),coalesce(sum(ri.tax),0)
      into v_prev_qty,v_prev_discount,v_prev_tax
      from public.invoice_items ri
      join public.invoices rh on rh.id=ri.invoice_id and rh.tenant_id=v_tenant
      where rh.is_return=true and rh.ref_invoice_id=v_original.id
        and ri.ref_invoice_item_id=v_original_item.id;

      v_remaining := v_original_item.qty-v_prev_qty;
      if v_qty > v_remaining then raise exception 'الكمية المرتجعة أكبر من الكمية المتبقية من الفاتورة'; end if;
      v_line_gross := round(v_original_item.unit_price*v_qty)::bigint;
      v_line_discount := round(v_original_item.discount*((v_prev_qty+v_qty)/v_original_item.qty))::bigint-v_prev_discount;
      v_line_tax := round(v_original_item.tax*((v_prev_qty+v_qty)/v_original_item.qty))::bigint-v_prev_tax;
      if v_line_discount < 0 or v_line_tax < 0 or v_line_discount > v_line_gross then
        raise exception 'قيم خصم أو ضريبة المرتجع غير صالحة';
      end if;
      if coalesce(nullif(v_item->>'discount','')::bigint,0) <> v_line_discount
         or coalesce(nullif(v_item->>'tax','')::bigint,0) <> v_line_tax then
        raise exception 'قيمة الخصم أو الضريبة لا تطابق الجزء المرتجع من الفاتورة الأصلية';
      end if;
      v_line_cost := coalesce(v_original_item.cost,0);
      v_lines := v_lines || jsonb_build_array(jsonb_build_object(
        'id',nullif(v_item->>'id','')::uuid,
        'product_id',v_original_item.product_id,
        'name',v_original_item.name,
        'qty',v_qty,
        'unit_price',v_original_item.unit_price,
        'discount',v_line_discount,
        'tax',v_line_tax,
        'cost',v_line_cost,
        'ref_invoice_item_id',v_original_item.id
      ));
    else
      if nullif(v_item->>'ref_invoice_item_id','') is not null then
        raise exception 'بند البيع لا يمكن ربطه ببند مرتجع';
      end if;
      select * into v_product
      from public.products
      where id=(v_item->>'product_id')::uuid
        and tenant_id=v_tenant and is_active=true
      for share;
      if not found then raise exception 'الصنف غير موجود أو غير نشط في هذا النشاط'; end if;
      if nullif(v_item->>'unit_price','')::bigint is distinct from v_product.price then
        raise exception 'سعر الصنف تغير؛ حدّث قائمة المنتجات قبل البيع';
      end if;
      v_line_gross := round(v_product.price*v_qty)::bigint;
      v_line_discount := coalesce(nullif(v_item->>'discount','')::bigint,0);
      if v_line_discount <> 0 then raise exception 'الخصم غير متاح قبل اعتماد صلاحيات الخصم والعروض'; end if;
      v_line_tax := v_line_gross-round(v_line_gross/(1+(v_product.tax_rate/100)))::bigint;
      if coalesce(nullif(v_item->>'tax','')::bigint,0) <> v_line_tax then
        raise exception 'قيمة الضريبة لا تطابق نسبة الضريبة المسجلة للصنف';
      end if;
      v_line_cost := coalesce(v_product.cost,0);
      v_lines := v_lines || jsonb_build_array(jsonb_build_object(
        'id',nullif(v_item->>'id','')::uuid,
        'product_id',v_product.id,
        'name',v_product.name,
        'qty',v_qty,
        'unit_price',v_product.price,
        'discount',0,
        'tax',v_line_tax,
        'cost',v_line_cost,
        'ref_invoice_item_id',null
      ));
    end if;

    v_expected_subtotal := v_expected_subtotal+v_line_gross;
    v_expected_discount := v_expected_discount+v_line_discount;
    v_expected_tax := v_expected_tax+v_line_tax;
  end loop;

  v_expected_total := v_expected_subtotal-v_expected_discount;
  if v_expected_total < 0
     or coalesce(nullif(p->>'subtotal','')::bigint,-1) <> v_expected_subtotal
     or coalesce(nullif(p->>'discount','')::bigint,-1) <> v_expected_discount
     or coalesce(nullif(p->>'tax','')::bigint,-1) <> v_expected_tax
     or coalesce(nullif(p->>'total','')::bigint,-1) <> v_expected_total then
    raise exception 'إجماليات الفاتورة لا تطابق الأسعار والخصومات والضرائب المحسوبة من قاعدة البيانات';
  end if;

  for v_pay in select value from jsonb_array_elements(p->'payments')
  loop
    if coalesce(nullif(v_pay->>'amount','')::bigint,0) <= 0 then raise exception 'مبلغ دفعة غير صالح'; end if;
    if lower(coalesce(v_pay->>'method','')) not in ('cash','card','wallet','credit') then
      raise exception 'وسيلة دفع غير معتمدة';
    end if;
    v_paid := v_paid+(v_pay->>'amount')::bigint;
    if lower(v_pay->>'method')='cash' then
      v_cash := v_cash+(v_pay->>'amount')::bigint;
    else
      v_non_cash := v_non_cash+(v_pay->>'amount')::bigint;
    end if;
    if lower(v_pay->>'method')='credit' then
      if nullif(v_pay->>'ref','') is null then raise exception 'البيع الآجل لازم يتحدد له عميل'; end if;
      if not exists(select 1 from public.customers c where c.id=(v_pay->>'ref')::uuid and c.tenant_id=v_tenant) then
        raise exception 'العميل المحدد غير موجود في هذا النشاط';
      end if;
      if v_is_return and (v_original.customer_id is null or v_original.customer_id is distinct from (v_pay->>'ref')::uuid) then
        raise exception 'لا يمكن رد رصيد آجل إلا لنفس عميل الفاتورة الأصلية';
      end if;
      if v_customer is null then v_customer := (v_pay->>'ref')::uuid;
      elsif v_customer is distinct from (v_pay->>'ref')::uuid then raise exception 'لا يمكن توزيع الآجل على أكثر من عميل في الفاتورة'; end if;
    end if;

    if v_is_return then
      select greatest(0,coalesce(sum(op.amount),0)-case when lower(v_pay->>'method')='cash' then v_original.change_given else 0 end)
      into v_original_method_paid
      from public.payments op
      where op.invoice_id=v_original.id and op.tenant_id=v_tenant
        and lower(op.method)=lower(v_pay->>'method');
      select coalesce(sum(rp.amount),0) into v_previous_method_refund
      from public.payments rp
      join public.invoices rh on rh.id=rp.invoice_id and rh.tenant_id=v_tenant
      where rh.is_return=true and rh.ref_invoice_id=v_original.id
        and lower(rp.method)=lower(v_pay->>'method');
      select coalesce(sum((x->>'amount')::bigint),0) into v_current_method_refund
      from jsonb_array_elements(p->'payments') x
      where lower(x->>'method')=lower(v_pay->>'method');
      if v_previous_method_refund+v_current_method_refund > v_original_method_paid then
        raise exception 'مبلغ الرد يتجاوز المبلغ المحصل أصلاً بنفس وسيلة الدفع';
      end if;
    end if;
  end loop;

  if v_non_cash > v_expected_total or v_cash < v_change or v_paid-v_change <> v_expected_total then
    raise exception 'الدفعات أو الباقي لا تطابق إجمالي الفاتورة';
  end if;
  if v_is_return and v_change <> 0 then raise exception 'لا يسمح بباقي نقدي في عملية المرتجع'; end if;

  insert into public.invoices(
    id,tenant_id,branch_id,shift_id,invoice_no,is_return,ref_invoice_id,
    subtotal,discount,tax,total,change_given,customer_id,created_by,created_at
  ) values (
    v_id,v_tenant,v_branch,v_shift,p->>'invoice_no',v_is_return,v_ref_invoice,
    v_expected_subtotal,v_expected_discount,v_expected_tax,v_expected_total,v_change,
    v_customer,auth.uid(),now()
  );

  insert into public.invoice_items(
    id,tenant_id,invoice_id,product_id,name,qty,unit_price,discount,tax,cost,ref_invoice_item_id
  )
  select (x->>'id')::uuid,v_tenant,v_id,(x->>'product_id')::uuid,
         x->>'name',(x->>'qty')::numeric,(x->>'unit_price')::bigint,
         (x->>'discount')::bigint,(x->>'tax')::bigint,
         (x->>'cost')::bigint,nullif(x->>'ref_invoice_item_id','')::uuid
  from jsonb_array_elements(v_lines) x;

  for v_pay in select value from jsonb_array_elements(p->'payments')
  loop
    insert into public.payments(id,tenant_id,invoice_id,method,amount,ref)
    values ((v_pay->>'id')::uuid,v_tenant,v_id,lower(v_pay->>'method'),
            (v_pay->>'amount')::bigint,nullif(v_pay->>'ref',''));
    if lower(v_pay->>'method')='credit' then
      insert into public.party_ledger(tenant_id,party_kind,party_id,kind,delta,note)
      values(v_tenant,'customer',(v_pay->>'ref')::uuid,
        case when v_is_return then 'payment' else 'credit' end,
        case when v_is_return then -(v_pay->>'amount')::bigint else (v_pay->>'amount')::bigint end,
        'فاتورة '||(p->>'invoice_no'));
    end if;
  end loop;

  for v_mv in
    select value from jsonb_array_elements(p->'movements')
    order by value->>'product_id',value->>'warehouse_id'
  loop
    v_warehouse := (v_mv->>'warehouse_id')::uuid;
    v_product_id := (v_mv->>'product_id')::uuid;
    v_qty := (v_mv->>'qty')::numeric;
    if v_qty=0 then raise exception 'كمية حركة المخزون غير صالحة'; end if;
    select coalesce(sum((x->>'qty')::numeric),0) into v_expected_qty
    from jsonb_array_elements(v_lines) x where (x->>'product_id')::uuid=v_product_id;
    if not v_is_return then v_expected_qty := -v_expected_qty; end if;
    select coalesce(sum((x->>'qty')::numeric),0) into v_actual_qty
    from jsonb_array_elements(p->'movements') x where (x->>'product_id')::uuid=v_product_id;
    if v_actual_qty <> v_expected_qty then raise exception 'حركة المخزون لا تطابق كمية الفاتورة'; end if;
    if (v_is_return and v_qty<0) or (not v_is_return and v_qty>0) then
      raise exception 'اتجاه حركة المخزون لا يطابق نوع الفاتورة';
    end if;
    if not exists(
      select 1 from public.warehouses w
      where w.id=v_warehouse and w.tenant_id=v_tenant and w.branch_id=v_branch and w.kind='branch'
    ) then raise exception 'مخزن الحركة لا يتبع فرع الفاتورة'; end if;
    perform pg_advisory_xact_lock(hashtext(v_branch::text||':'||v_product_id::text));
    if v_qty<0 then
      select coalesce(sum(sm.qty),0)-coalesce((
        select sum(sr.qty) from public.store_stock_reservations sr
        where sr.tenant_id=v_tenant and sr.warehouse_id=v_warehouse
          and sr.product_id=v_product_id and sr.status='reserved'
      ),0) into v_available
      from public.stock_movements sm
      where sm.tenant_id=v_tenant and sm.warehouse_id=v_warehouse and sm.product_id=v_product_id;
      if -v_qty>greatest(v_available,0) then raise exception 'رصيد الفرع غير كافٍ للصنف'; end if;
    end if;
    insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,ref_id,created_by)
    values ((v_mv->>'id')::uuid,v_tenant,v_warehouse,v_product_id,v_qty,
      case when v_is_return then 'return' else 'sale' end,v_id,auth.uid());
  end loop;

  perform public.finance_post_invoice_for_pos(v_id);
  return 'ok';
end
$function$;
