-- patch-51: automatically post POS and storefront invoices into the double-entry ledger
create or replace function public.finance_seed_chart_for_tenant(p_tid uuid)
returns void language plpgsql security definer set search_path=public as $$
begin
  if p_tid is null or not exists(select 1 from public.tenants where id=p_tid) then raise exception 'bad_tenant'; end if;
  insert into public.finance_accounts(tenant_id,code,name,name_en,account_type,normal_balance,is_group,allow_manual_entry)
  values
    (p_tid,'1000','الأصول','Assets','asset','debit',true,false),
    (p_tid,'2000','الالتزامات','Liabilities','liability','credit',true,false),
    (p_tid,'3000','حقوق الملكية','Equity','equity','credit',true,false),
    (p_tid,'4000','الإيرادات','Revenue','revenue','credit',true,false),
    (p_tid,'5000','تكلفة المبيعات','Cost of Sales','expense','debit',true,false),
    (p_tid,'6000','المصروفات','Expenses','expense','debit',true,false)
  on conflict(tenant_id,code) do nothing;
  insert into public.finance_accounts(tenant_id,parent_id,code,name,name_en,account_type,normal_balance,is_group,allow_manual_entry)
  select p_tid,p.id,'1100','النقدية والبنوك','Cash and banks','asset','debit',true,false
  from public.finance_accounts p where p.tenant_id=p_tid and p.code='1000'
  on conflict(tenant_id,code) do nothing;
  insert into public.finance_accounts(tenant_id,parent_id,code,name,name_en,account_type,normal_balance,is_group,allow_manual_entry)
  select p_tid,p.id,s.code,s.name,s.name_en,s.account_type,s.normal_balance,s.is_group,s.allow_manual_entry
  from (values
    ('1000','1200','العملاء وأوراق القبض','Accounts receivable','asset','debit',false,true),
    ('1000','1300','المخزون','Inventory','asset','debit',false,true),
    ('1000','1500','الأصول الثابتة','Fixed assets','asset','debit',false,true),
    ('1100','1110','الخزينة','Cash on hand','asset','debit',false,true),
    ('1100','1120','الحسابات البنكية','Bank accounts','asset','debit',false,true),
    ('2000','2100','الموردون','Accounts payable','liability','credit',false,true),
    ('2000','2200','ضريبة القيمة المضافة المستحقة','VAT payable','liability','credit',false,true),
    ('2000','2300','رواتب مستحقة','Payroll payable','liability','credit',false,true),
    ('3000','3100','رأس المال','Owner capital','equity','credit',false,true),
    ('3000','3200','الأرباح المحتجزة','Retained earnings','equity','credit',false,true),
    ('4000','4100','إيرادات المبيعات','Sales revenue','revenue','credit',false,true),
    ('4000','4200','إيرادات الخدمات','Service revenue','revenue','credit',false,true),
    ('4000','4300','إيرادات التوصيل','Delivery revenue','revenue','credit',false,true),
    ('4000','4900','مردودات وخصومات المبيعات','Sales returns and allowances','revenue','debit',false,true),
    ('5000','5100','تكلفة البضاعة المباعة','Cost of goods sold','expense','debit',false,true),
    ('6000','6100','الرواتب والأجور','Salaries and wages','expense','debit',false,true),
    ('6000','6200','الإيجارات','Rent','expense','debit',false,true),
    ('6000','6300','المرافق','Utilities','expense','debit',false,true),
    ('6000','6400','التسويق والإعلان','Marketing and advertising','expense','debit',false,true),
    ('6000','6500','مصروفات التوصيل','Delivery expenses','expense','debit',false,true),
    ('6000','6900','مصروفات أخرى','Other expenses','expense','debit',false,true)
  ) as s(parent_code,code,name,name_en,account_type,normal_balance,is_group,allow_manual_entry)
  join public.finance_accounts p on p.tenant_id=p_tid and p.code=s.parent_code
  on conflict(tenant_id,code) do nothing;
end $$;

create or replace function public.finance_post_invoice_internal(p_invoice_id uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare
  inv public.invoices; existing public.finance_journals; pay record;
  tid uuid; cash_id uuid; bank_id uuid; ar_id uuid; sales_id uuid; tax_id uuid;
  delivery_id uuid; returns_id uuid; cogs_id uuid; inventory_id uuid;
  lines jsonb:='[]'::jsonb; amt bigint; cash_change bigint; paid_total bigint:=0;
  revenue_amt bigint; tax_amt bigint; delivery_amt bigint; cost_amt bigint;
  total_d bigint:=0; total_c bigint:=0; due_amt bigint; seq bigint; jid uuid;
  store_method text; store_paid text; account_id uuid; entry_no text;
begin
  select * into inv from public.invoices where id=p_invoice_id for update;
  if not found then raise exception 'invoice_not_found'; end if;
  tid:=inv.tenant_id;
  perform pg_advisory_xact_lock(hashtext('finance-invoice:'||p_invoice_id::text));
  select * into existing from public.finance_journals where tenant_id=tid and source_type='invoice' and source_id=p_invoice_id;
  if found then return jsonb_build_object('ok',true,'duplicate',true,'journal_id',existing.id,'entry_no',existing.entry_no); end if;
  perform public.finance_seed_chart_for_tenant(tid);
  select id into cash_id from public.finance_accounts where tenant_id=tid and code='1110';
  select id into bank_id from public.finance_accounts where tenant_id=tid and code='1120';
  select id into ar_id from public.finance_accounts where tenant_id=tid and code='1200';
  select id into sales_id from public.finance_accounts where tenant_id=tid and code='4100';
  select id into tax_id from public.finance_accounts where tenant_id=tid and code='2200';
  select id into delivery_id from public.finance_accounts where tenant_id=tid and code='4300';
  select id into returns_id from public.finance_accounts where tenant_id=tid and code='4900';
  select id into cogs_id from public.finance_accounts where tenant_id=tid and code='5100';
  select id into inventory_id from public.finance_accounts where tenant_id=tid and code='1300';
  if cash_id is null or bank_id is null or ar_id is null or sales_id is null or tax_id is null or delivery_id is null or returns_id is null or cogs_id is null or inventory_id is null then
    raise exception 'account_chart_incomplete';
  end if;
  tax_amt:=coalesce(inv.tax,0); delivery_amt:=coalesce(inv.delivery_fee,0);
  revenue_amt:=coalesce(inv.total,0)-tax_amt-delivery_amt;
  if revenue_amt<0 then raise exception 'invoice_totals_invalid'; end if;
  select coalesce(sum(coalesce(ii.cost,0)*ii.qty),0)::bigint into cost_amt
  from public.invoice_items ii where ii.invoice_id=inv.id and ii.tenant_id=tid;
  cash_change:=coalesce(inv.change_given,0);
  if inv.channel='store' then
    select so.payment_method,so.payment_status into store_method,store_paid
    from public.store_orders so where so.id=inv.source_order_id and so.tenant_id=tid;
    if found and store_paid='paid' then
      account_id:=case when lower(coalesce(store_method,'')) in ('cash','cod','cash_on_delivery') then cash_id
                       when lower(coalesce(store_method,''))='credit' then ar_id else bank_id end;
      if inv.is_return then
        lines:=lines||jsonb_build_array(jsonb_build_object('account_id',account_id,'debit',0,'credit',inv.total,'description','تحصيل/تسوية طلب المتجر'));
      else
        lines:=lines||jsonb_build_array(jsonb_build_object('account_id',account_id,'debit',inv.total,'credit',0,'description','تحصيل طلب المتجر'));
      end if;
      paid_total:=inv.total;
    end if;
  else
    for pay in
      select lower(method) as method,coalesce(sum(amount),0)::bigint as amount
      from public.payments where invoice_id=inv.id and tenant_id=tid group by lower(method)
    loop
      amt:=pay.amount;
      if pay.method='cash' then
        amt:=greatest(0,amt-cash_change);
        cash_change:=greatest(0,cash_change-pay.amount);
        account_id:=cash_id;
      elsif pay.method='credit' then account_id:=ar_id;
      else account_id:=bank_id;
      end if;
      if amt>0 then
        if inv.is_return then
          lines:=lines||jsonb_build_array(jsonb_build_object('account_id',account_id,'debit',0,'credit',amt,'description','وسيلة رد المبلغ: '||pay.method));
        else
          lines:=lines||jsonb_build_array(jsonb_build_object('account_id',account_id,'debit',amt,'credit',0,'description','وسيلة تحصيل: '||pay.method));
        end if;
        paid_total:=paid_total+amt;
      end if;
    end loop;
  end if;
  due_amt:=coalesce(inv.total,0)-paid_total;
  if due_amt>0 then
    if inv.is_return then
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',ar_id,'debit',0,'credit',due_amt,'description','تسوية مرتجع على حساب العميل'));
    else
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',ar_id,'debit',due_amt,'credit',0,'description','مستحق على العميل'));
    end if;
  elsif due_amt<0 then raise exception 'invoice_payment_exceeds_total'; end if;
  if revenue_amt>0 then
    if inv.is_return then
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',returns_id,'debit',revenue_amt,'credit',0,'description','مردودات المبيعات'));
    else
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',sales_id,'debit',0,'credit',revenue_amt,'description','إيرادات المبيعات'));
    end if;
  end if;
  if tax_amt>0 then
    if inv.is_return then
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',tax_id,'debit',tax_amt,'credit',0,'description','تخفيض ضريبة المرتجع'));
    else
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',tax_id,'debit',0,'credit',tax_amt,'description','ضريبة المبيعات'));
    end if;
  end if;
  if delivery_amt>0 then
    if inv.is_return then
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',delivery_id,'debit',delivery_amt,'credit',0,'description','عكس إيراد التوصيل'));
    else
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',delivery_id,'debit',0,'credit',delivery_amt,'description','إيراد التوصيل'));
    end if;
  end if;
  if cost_amt>0 then
    if inv.is_return then
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',inventory_id,'debit',cost_amt,'credit',0,'description','إعادة تكلفة مخزون المرتجع'));
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',cogs_id,'debit',0,'credit',cost_amt,'description','عكس تكلفة البضاعة المباعة'));
    else
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',cogs_id,'debit',cost_amt,'credit',0,'description','تكلفة البضاعة المباعة'));
      lines:=lines||jsonb_build_array(jsonb_build_object('account_id',inventory_id,'debit',0,'credit',cost_amt,'description','تخفيض المخزون بالتكلفة'));
    end if;
  end if;
  select coalesce(sum((x->>'debit')::bigint),0),coalesce(sum((x->>'credit')::bigint),0)
  into total_d,total_c from jsonb_array_elements(lines) x;
  if total_d=0 and total_c=0 then return jsonb_build_object('ok',true,'skipped',true,'reason','zero_value_invoice'); end if;
  if total_d<>total_c then raise exception 'invoice_journal_not_balanced'; end if;
  insert into public.tenant_counters(tenant_id,name,value) values(tid,'finance_auto_journal',1)
    on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
  jid:=gen_random_uuid(); entry_no:='AUTO-'||lpad(seq::text,7,'0');
  insert into public.finance_journals(id,tenant_id,branch_id,entry_no,entry_date,description,source_type,source_id,idempotency_key,status,total_debit,total_credit,created_by,posted_by,posted_at)
  values(jid,tid,inv.branch_id,entry_no,inv.created_at::date,'ترحيل تلقائي للفاتورة '||inv.invoice_no,'invoice',inv.id,'invoice:'||inv.id::text,'posted',total_d,total_c,inv.created_by,inv.created_by,now());
  for pay in select * from jsonb_array_elements(lines) loop
    insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
    values(tid,jid,(pay.value->>'account_id')::uuid,coalesce((pay.value->>'debit')::bigint,0),coalesce((pay.value->>'credit')::bigint,0),nullif(pay.value->>'description',''));
  end loop;
  return jsonb_build_object('ok',true,'duplicate',false,'journal_id',jid,'entry_no',entry_no,'total_debit',total_d,'total_credit',total_c);
end $$;

create or replace function public.finance_post_invoice_for_pos(p_invoice_id uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare tid uuid:=public.cx_my_tenant();
begin
  if auth.uid() is null or tid is null or not public.cx_has_screen('pos') then raise exception 'forbidden'; end if;
  if not exists(select 1 from public.invoices where id=p_invoice_id and tenant_id=tid and created_by=auth.uid()) then raise exception 'invoice_not_found'; end if;
  return public.finance_post_invoice_internal(p_invoice_id);
end $$;
revoke all on function public.finance_seed_chart_for_tenant(uuid) from public,anon,authenticated;
revoke all on function public.finance_post_invoice_internal(uuid) from public,anon,authenticated;
revoke all on function public.finance_post_invoice_for_pos(uuid) from public,anon;
grant execute on function public.finance_post_invoice_for_pos(uuid) to authenticated;

-- Extend POS posting to include the accounting journal in the same transaction.
create or replace function public.cx_post_sale(p jsonb)
returns text language plpgsql set search_path to 'public' as $function$
declare v_id uuid := (p->>'id')::uuid; it jsonb; pay jsonb; mv jsonb; v_tenant uuid := cx_my_tenant();
begin
  if not cx_has_screen('pos') then raise exception 'لا توجد صلاحية شاشة الكاشير'; end if;
  if exists (select 1 from invoices where id = v_id) then return 'duplicate'; end if;
  insert into invoices(id,tenant_id,branch_id,shift_id,invoice_no,is_return,ref_invoice_id,subtotal,discount,tax,total,change_given,created_by,created_at)
  values (v_id, v_tenant, (p->>'branch_id')::uuid, nullif(p->>'shift_id','')::uuid, p->>'invoice_no', coalesce((p->>'is_return')::boolean,false),
          nullif(p->>'ref_invoice_id','')::uuid, (p->>'subtotal')::bigint, (p->>'discount')::bigint, (p->>'tax')::bigint, (p->>'total')::bigint,
          coalesce((p->>'change_given')::bigint,0), auth.uid(), coalesce((p->>'created_at')::timestamptz, now()));
  for it in select * from jsonb_array_elements(p->'items') loop
    insert into invoice_items(id,tenant_id,invoice_id,product_id,batch_id,name,qty,unit_price,discount,tax,cost)
    values ((it->>'id')::uuid, v_tenant, v_id, nullif(it->>'product_id','')::uuid, nullif(it->>'batch_id','')::uuid, it->>'name', (it->>'qty')::numeric,
            (it->>'unit_price')::bigint, (it->>'discount')::bigint, (it->>'tax')::bigint, nullif(it->>'cost','')::bigint);
  end loop;
  for pay in select * from jsonb_array_elements(p->'payments') loop
    insert into payments(id,tenant_id,invoice_id,method,amount,ref) values ((pay->>'id')::uuid, v_tenant, v_id, pay->>'method', (pay->>'amount')::bigint, nullif(pay->>'ref',''));
  end loop;
  for pay in select * from jsonb_array_elements(p->'payments') loop
    if pay->>'method' = 'credit' then
      if nullif(pay->>'ref','') is null or not exists (select 1 from customers c where c.id = (pay->>'ref')::uuid and c.tenant_id = v_tenant) then raise exception 'البيع الآجل لازم يتحدد له عميل'; end if;
      insert into party_ledger(tenant_id, party_kind, party_id, kind, delta, note)
      values (v_tenant, 'customer', (pay->>'ref')::uuid, case when coalesce((p->>'is_return')::boolean,false) then 'payment' else 'credit' end,
              case when coalesce((p->>'is_return')::boolean,false) then -(pay->>'amount')::bigint else (pay->>'amount')::bigint end, 'فاتورة ' || (p->>'invoice_no'));
    end if;
  end loop;
  for mv in select * from jsonb_array_elements(p->'movements') loop
    insert into stock_movements(id,tenant_id,warehouse_id,product_id,batch_id,qty,kind,ref_id,created_by)
    values ((mv->>'id')::uuid, v_tenant, (mv->>'warehouse_id')::uuid, (mv->>'product_id')::uuid, nullif(mv->>'batch_id','')::uuid, (mv->>'qty')::numeric, mv->>'kind', v_id, auth.uid());
  end loop;
  perform public.finance_post_invoice_for_pos(v_id);
  return 'ok';
end $function$;

-- Storefront orders are invoiced after delivery; post their invoice before finalization returns.
create or replace function public.store_finalize_order(p_order uuid)
returns jsonb language plpgsql security definer set search_path=public as $function$
declare o public.store_orders; cust uuid; inv uuid; wh uuid; seq bigint; tax_total bigint; missing_product boolean; enough boolean; item record; has_reservation boolean; accounting jsonb;
begin
  select * into o from public.store_orders where id=p_order for update;
  if not found then raise exception 'not_found'; end if;
  if o.status<>'delivered' then raise exception 'order_not_delivered'; end if;
  if o.invoice_id is not null then
    accounting:=public.finance_post_invoice_internal(o.invoice_id);
    return jsonb_build_object('ok',true,'invoice_id',o.invoice_id,'invoice_status',o.invoice_posting_status,'inventory_status',o.inventory_posting_status,'accounting',accounting);
  end if;
  if o.branch_id is null then
    update public.store_orders set invoice_posting_status='pending_branch',inventory_posting_status='no_warehouse' where id=o.id;
    return jsonb_build_object('ok',false,'reason','branch_required');
  end if;
  select exists(select 1 from public.store_order_items where order_id=o.id and product_id is null) into missing_product;
  if missing_product then
    update public.store_orders set invoice_posting_status='pending_product',inventory_posting_status='pending_product' where id=o.id;
    return jsonb_build_object('ok',false,'reason','product_reference_missing');
  end if;
  select id into cust from public.customers where tenant_id=o.tenant_id and phone=o.phone order by id limit 1;
  if cust is null then insert into public.customers(tenant_id,name,phone,address) values(o.tenant_id,o.customer_name,o.phone,o.address) returning id into cust; end if;
  insert into public.tenant_counters(tenant_id,name,value) values(o.tenant_id,'store_invoice',1)
    on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
  tax_total:=coalesce((select sum(tax) from public.store_order_items where order_id=o.id),0);
  inv:=gen_random_uuid();
  insert into public.invoices(id,tenant_id,branch_id,invoice_no,is_return,subtotal,discount,tax,total,change_given,customer_id,created_by,created_at,delivery_fee,channel,source_order_id)
  values(inv,o.tenant_id,o.branch_id,'WEB-'||lpad(seq::text,7,'0'),false,o.subtotal,0,tax_total,o.total,0,cust,null,now(),o.delivery_fee,'store',o.id);
  insert into public.invoice_items(id,tenant_id,invoice_id,product_id,name,qty,unit_price,discount,tax,cost)
  select gen_random_uuid(),i.tenant_id,inv,i.product_id,i.product_name,i.qty,i.unit_price,0,i.tax,i.cost
  from public.store_order_items i where i.order_id=o.id;
  accounting:=public.finance_post_invoice_internal(inv);
  select id into wh from public.warehouses where tenant_id=o.tenant_id and branch_id=o.branch_id and kind='branch' order by id limit 1;
  if wh is null then select id into wh from public.warehouses where tenant_id=o.tenant_id and kind='main' order by id limit 1; end if;
  if wh is null then
    update public.store_orders set invoice_id=inv,invoice_posting_status='posted',inventory_posting_status='no_warehouse' where id=o.id;
    return jsonb_build_object('ok',true,'invoice_id',inv,'invoice_status','posted','inventory_status','no_warehouse','accounting',accounting);
  end if;
  for item in select product_id from public.store_order_items where order_id=o.id group by product_id order by product_id loop
    perform pg_advisory_xact_lock(hashtext(wh::text||':'||item.product_id::text));
  end loop;
  select exists(select 1 from public.store_stock_reservations where order_id=o.id and status='reserved') into has_reservation;
  select not exists(
    select 1 from (select product_id,sum(qty) as qty from public.store_order_items where order_id=o.id group by product_id) i
    where coalesce((select sum(sm.qty) from public.stock_movements sm where sm.tenant_id=o.tenant_id and sm.warehouse_id=wh and sm.product_id=i.product_id),0)<i.qty
  ) into enough;
  if not enough then
    update public.store_orders set invoice_id=inv,invoice_posting_status='posted',inventory_posting_status='insufficient_stock' where id=o.id;
    return jsonb_build_object('ok',true,'invoice_id',inv,'invoice_status','posted','inventory_status','insufficient_stock','accounting',accounting);
  end if;
  for item in select product_id,sum(qty) as qty from public.store_order_items where order_id=o.id group by product_id loop
    insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by)
    values(gen_random_uuid(),o.tenant_id,wh,item.product_id,-item.qty,'sale','store_order',o.id,null);
  end loop;
  update public.store_stock_reservations set status='consumed',updated_at=now() where order_id=o.id and status='reserved';
  update public.store_orders set invoice_id=inv,invoice_posting_status='posted',inventory_posting_status='posted' where id=o.id;
  return jsonb_build_object('ok',true,'invoice_id',inv,'invoice_status','posted','inventory_status','posted','reservation_used',has_reservation,'accounting',accounting);
end $function$;
