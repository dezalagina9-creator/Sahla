CREATE OR REPLACE FUNCTION public.svc_record_booking_payment(p_booking uuid, p_amount bigint, p_method text, p_request_key uuid, p_reference text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  tid uuid:=public.cx_my_tenant();
  role_name text:=public.cx_my_role();
  b public.svc_bookings;
  existing public.svc_booking_payments;
  payment_id uuid:=gen_random_uuid();
  cash_account uuid;
  bank_account uuid;
  advances_account uuid;
  receivable_account uuid;
  credit_account uuid;
  seq bigint;
  journal_id uuid:=gen_random_uuid();
  entry_no text;
  new_paid bigint;
begin
  if auth.uid() is null or tid is null
     or role_name not in ('cfo','branch_manager','cashier','accountant')
     or not public.cx_has_screen('svc_bookings') then
    raise exception 'forbidden';
  end if;
  if p_request_key is null or p_amount is null or p_amount<=0
     or lower(coalesce(p_method,'')) not in ('cash','bank','wallet') then
    raise exception 'bad_service_booking_payment';
  end if;
  perform pg_advisory_xact_lock(hashtext('svc-booking-payment:'||tid::text||':'||p_request_key::text));
  select * into existing from public.svc_booking_payments
  where tenant_id=tid and request_key=p_request_key;
  if found then
    if existing.booking_id is distinct from p_booking
       or existing.amount is distinct from p_amount
       or existing.method is distinct from lower(p_method) then
      raise exception 'service_payment_request_key_reused';
    end if;
    return jsonb_build_object('ok',true,'duplicate',true,'payment_id',existing.id,'amount',existing.amount);
  end if;
  select * into b from public.svc_bookings
  where id=p_booking and tenant_id=tid for update;
  if not found or b.status not in ('booked','done') then raise exception 'service_booking_not_payable'; end if;
  if p_amount>b.price-b.paid then raise exception 'payment_exceeds_booking_balance'; end if;
  new_paid:=b.paid+p_amount;
  insert into public.svc_booking_payments(id,tenant_id,booking_id,amount,method,reference,request_key,created_by)
  values(payment_id,tid,b.id,p_amount,lower(p_method),left(nullif(btrim(p_reference),''),160),p_request_key,auth.uid());

  perform public.finance_seed_chart_for_tenant(tid);
  select id into cash_account from public.finance_accounts where tenant_id=tid and code='1110';
  select id into bank_account from public.finance_accounts where tenant_id=tid and code='1120';
  select id into advances_account from public.finance_accounts where tenant_id=tid and code='2400';
  select id into receivable_account from public.finance_accounts where tenant_id=tid and code='1200';
  credit_account:=case when b.status='done' then receivable_account else advances_account end;
  if cash_account is null or bank_account is null or credit_account is null then raise exception 'account_chart_incomplete'; end if;

  insert into public.tenant_counters(tenant_id,name,value) values(tid,'finance_auto_journal',1)
  on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
  entry_no:='SVC-PAY-'||lpad(seq::text,7,'0');
  insert into public.finance_journals(
    id,tenant_id,branch_id,entry_no,entry_date,description,source_type,source_id,idempotency_key,
    status,total_debit,total_credit,created_by,posted_by,posted_at
  ) values(
    journal_id,tid,null,entry_no,now()::date,'تحصيل دفعة حجز خدمة '||b.title,
    'svc_booking_payment',payment_id,'svc_booking_payment:'||payment_id::text,
    'posted',p_amount,p_amount,auth.uid(),auth.uid(),now()
  );
  insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
  values(tid,journal_id,case when lower(p_method)='cash' then cash_account else bank_account end,p_amount,0,'تحصيل نقدي / بنكي لخدمة');
  insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
  values(tid,journal_id,credit_account,0,p_amount,
    case when b.status='done' then 'تخفيض مستحقات العميل عن خدمة منفذة' else 'دفعة مقدمة لحجز خدمة' end);

  update public.svc_bookings
  set paid=new_paid,
      pay_method=lower(p_method),
      pay_ref=left(nullif(btrim(p_reference),''),160),
      pay_status=case when amount_due>0 and new_paid>=amount_due then 'paid' else pay_status end
  where id=b.id and tenant_id=tid;
  return jsonb_build_object('ok',true,'duplicate',false,'payment_id',payment_id,'amount',p_amount,'paid',new_paid,'remaining',b.price-new_paid,'journal_id',journal_id,'entry_no',entry_no);
end
$function$
;

CREATE OR REPLACE FUNCTION public.svc_create_booking(p_client uuid, p_service uuid, p_starts_at timestamp with time zone, p_notes text, p_initial_paid bigint, p_method text, p_request_key uuid, p_payment_request_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  tid uuid:=public.cx_my_tenant();
  role_name text:=public.cx_my_role();
  s public.svc_services;
  c public.svc_clients;
  existing public.svc_bookings;
  booking_id uuid:=gen_random_uuid();
  initial_paid bigint:=coalesce(p_initial_paid,0);
  payment_result jsonb;
begin
  if auth.uid() is null or tid is null
     or role_name not in ('cfo','branch_manager','cashier','accountant')
     or not public.cx_has_screen('svc_bookings') then
    raise exception 'forbidden';
  end if;
  if p_request_key is null then raise exception 'booking_request_key_required'; end if;
  perform pg_advisory_xact_lock(hashtext('svc-booking-create:'||tid::text||':'||p_request_key::text));
  select * into existing from public.svc_bookings where tenant_id=tid and request_key=p_request_key;
  if found then
    if existing.client_id is distinct from p_client
       or existing.service_id is distinct from p_service
       or existing.starts_at is distinct from p_starts_at
       or (initial_paid>0 and existing.paid<initial_paid) then
      raise exception 'service_booking_request_key_reused';
    end if;
    return jsonb_build_object('ok',true,'duplicate',true,'id',existing.id,'price',existing.price,'paid',existing.paid,'status',existing.status);
  end if;
  if p_starts_at is null or p_starts_at<now()-interval '1 hour' or p_starts_at>now()+interval '1 year' then
    raise exception 'bad_booking_time';
  end if;
  if initial_paid<0 then raise exception 'bad_initial_payment'; end if;
  select * into c from public.svc_clients where id=p_client and tenant_id=tid;
  if not found then raise exception 'service_client_not_found'; end if;
  select * into s from public.svc_services where id=p_service and tenant_id=tid and is_active;
  if not found then raise exception 'service_not_found_or_inactive'; end if;
  if initial_paid>s.price then raise exception 'initial_payment_exceeds_service_price'; end if;
  if initial_paid>0 and (p_payment_request_key is null or lower(coalesce(p_method,'')) not in ('cash','bank','wallet')) then
    raise exception 'initial_payment_method_required';
  end if;
  insert into public.svc_bookings(
    id,tenant_id,client_id,service_id,title,starts_at,duration_min,price,paid,status,notes,request_key
  ) values(
    booking_id,tid,c.id,s.id,s.name,p_starts_at,greatest(5,s.duration_min),s.price,0,'booked',
    left(nullif(btrim(p_notes),''),500),p_request_key
  );
  if initial_paid>0 then
    payment_result:=public.svc_record_booking_payment(
      booking_id,initial_paid,lower(p_method),p_payment_request_key,null
    );
  end if;
  return jsonb_build_object('ok',true,'duplicate',false,'id',booking_id,'price',s.price,'paid',initial_paid,'status','booked');
end
$function$
;

CREATE OR REPLACE FUNCTION public.svc_update_booking_status(p_booking uuid, p_status text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  tid uuid:=public.cx_my_tenant();
  role_name text:=public.cx_my_role();
  b public.svc_bookings;
  advances_account uuid;
  receivable_account uuid;
  revenue_account uuid;
  seq bigint;
  jid uuid:=gen_random_uuid();
  entry_no text;
  due_amount bigint;
begin
  if auth.uid() is null or tid is null
     or role_name not in ('cfo','branch_manager','cashier','accountant')
     or not public.cx_has_screen('svc_bookings') then
    raise exception 'forbidden';
  end if;
  if p_status not in ('booked','done','cancelled','no_show') then raise exception 'bad_booking_status'; end if;
  select * into b from public.svc_bookings where id=p_booking and tenant_id=tid for update;
  if not found then raise exception 'service_booking_not_found'; end if;
  if b.status=p_status then return jsonb_build_object('ok',true,'duplicate',true,'status',b.status); end if;
  if b.status in ('done','cancelled','no_show') then
    if b.status=p_status then return jsonb_build_object('ok',true,'duplicate',true,'status',b.status); end if;
    raise exception 'service_booking_is_terminal';
  end if;
  if b.status='requested' and p_status not in ('booked','cancelled') then raise exception 'invalid_booking_transition'; end if;
  if b.status='booked' and p_status not in ('done','cancelled','no_show') then raise exception 'invalid_booking_transition'; end if;
  if p_status='cancelled' and b.paid>0 then raise exception 'booking_refund_required_before_cancellation'; end if;

  if p_status='done' and b.price>0 then
    perform public.finance_seed_chart_for_tenant(tid);
    select id into advances_account from public.finance_accounts where tenant_id=tid and code='2400';
    select id into receivable_account from public.finance_accounts where tenant_id=tid and code='1200';
    select id into revenue_account from public.finance_accounts where tenant_id=tid and code='4200';
    if advances_account is null or receivable_account is null or revenue_account is null then raise exception 'account_chart_incomplete'; end if;
    due_amount:=greatest(0,b.price-b.paid);
    insert into public.tenant_counters(tenant_id,name,value) values(tid,'finance_auto_journal',1)
    on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
    entry_no:='SVC-DONE-'||lpad(seq::text,7,'0');
    insert into public.finance_journals(
      id,tenant_id,branch_id,entry_no,entry_date,description,source_type,source_id,idempotency_key,
      status,total_debit,total_credit,created_by,posted_by,posted_at
    ) values(
      jid,tid,null,entry_no,now()::date,'إثبات إيراد خدمة منفذة '||b.title,
      'svc_booking_complete',b.id,'svc_booking_complete:'||b.id::text,
      'posted',b.price,b.price,auth.uid(),auth.uid(),now()
    );
    if b.paid>0 then
      insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
      values(tid,jid,advances_account,b.paid,0,'تسوية الدفعات المقدمة للحجز');
    end if;
    if due_amount>0 then
      insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
      values(tid,jid,receivable_account,due_amount,0,'مستحق على العميل عن الخدمة المنفذة');
    end if;
    insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
    values(tid,jid,revenue_account,0,b.price,'إيراد خدمة منفذة');
  end if;
  update public.svc_bookings set status=p_status where id=b.id and tenant_id=tid;
  return jsonb_build_object('ok',true,'duplicate',false,'status',p_status);
end
$function$
;

CREATE OR REPLACE FUNCTION public.nv_create_purchase_order(p_supplier uuid, p_warehouse uuid, p_pay_kind text, p_lines jsonb, p_receive boolean, p_request_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  tid uuid:=public.cx_my_tenant();
  role_name text:=public.cx_my_role();
  w public.warehouses;
  l jsonb;
  v_product public.products;
  v_id uuid:=gen_random_uuid();
  v_qty numeric;
  v_cost bigint;
  v_total bigint:=0;
  v_status text:='draft';
  v_receive_result text;
  v_existing public.purchase_orders;
begin
  if auth.uid() is null or tid is null
     or role_name not in ('cfo','branch_manager','storekeeper','accountant')
     or not public.cx_has_screen('pur_orders') then
    raise exception 'forbidden';
  end if;
  if p_request_key is null then raise exception 'purchase_request_key_required'; end if;
  if lower(coalesce(p_pay_kind,'')) not in ('cash','bank','credit') then raise exception 'purchase_pay_kind_invalid'; end if;
  if lower(p_pay_kind)='credit' and p_supplier is null then raise exception 'purchase_supplier_required'; end if;
  if p_supplier is not null and not exists(select 1 from public.suppliers s where s.id=p_supplier and s.tenant_id=tid) then
    raise exception 'purchase_supplier_not_found';
  end if;
  if coalesce(jsonb_typeof(p_lines),'')<>'array'
     or jsonb_array_length(coalesce(p_lines,'[]'::jsonb))<1
     or jsonb_array_length(coalesce(p_lines,'[]'::jsonb))>500 then
    raise exception 'purchase_lines_required';
  end if;
  if exists(
    select 1 from jsonb_array_elements(p_lines) x
    group by (x->>'product_id') having count(*)>1
  ) then raise exception 'duplicate_purchase_product_line'; end if;

  perform pg_advisory_xact_lock(hashtext('purchase-order-request:'||tid::text||':'||p_request_key::text));
  select * into v_existing from public.purchase_orders
  where tenant_id=tid and request_key=p_request_key;
  if found then
    if v_existing.supplier_id is distinct from p_supplier
       or v_existing.warehouse_id is distinct from p_warehouse
       or v_existing.pay_kind is distinct from lower(p_pay_kind)
       or (select count(*) from public.purchase_lines pl where pl.po_id=v_existing.id and pl.tenant_id=tid) <> jsonb_array_length(p_lines)
       or exists(
         select 1 from jsonb_array_elements(p_lines) x
         left join public.purchase_lines pl on pl.po_id=v_existing.id and pl.tenant_id=tid
           and pl.product_id=(x->>'product_id')::uuid
         where pl.id is null or pl.qty<>(x->>'qty')::numeric or pl.unit_cost<>(x->>'unit_cost')::bigint
       ) then
      raise exception 'purchase_request_key_reused';
    end if;
    return jsonb_build_object('ok',true,'duplicate',true,'id',v_existing.id,'status',v_existing.status,'total',v_existing.total);
  end if;

  select * into w from public.warehouses
  where id=p_warehouse and tenant_id=tid and kind='branch';
  if not found or w.branch_id is null then raise exception 'purchase_warehouse_not_found'; end if;
  if not public.cx_can_branch(w.branch_id) then raise exception 'forbidden_branch'; end if;

  for l in select value from jsonb_array_elements(p_lines)
  loop
    if nullif(l->>'product_id','') is null or nullif(l->>'qty','') is null or nullif(l->>'unit_cost','') is null then
      raise exception 'bad_purchase_line';
    end if;
    v_qty:=(l->>'qty')::numeric;
    v_cost:=(l->>'unit_cost')::bigint;
    if v_qty<=0 or v_qty>1000000000 or v_cost<0 then raise exception 'purchase_qty_or_cost_invalid'; end if;
    select * into v_product from public.products
    where id=(l->>'product_id')::uuid and tenant_id=tid and is_active=true
    for share;
    if not found then raise exception 'purchase_product_not_found_or_inactive'; end if;
    v_total:=v_total+round(v_qty*v_cost)::bigint;
  end loop;

  insert into public.purchase_orders(
    id,tenant_id,supplier_id,warehouse_id,status,pay_kind,total,created_by,request_key
  ) values(v_id,tid,p_supplier,p_warehouse,'draft',lower(p_pay_kind),v_total,auth.uid(),p_request_key);
  for l in select value from jsonb_array_elements(p_lines)
  loop
    insert into public.purchase_lines(tenant_id,po_id,product_id,qty,unit_cost)
    values(tid,v_id,(l->>'product_id')::uuid,(l->>'qty')::numeric,(l->>'unit_cost')::bigint);
  end loop;

  if coalesce(p_receive,false) then
    v_receive_result:=public.nv_receive_po(v_id);
    v_status:='received';
    select total into v_total from public.purchase_orders where id=v_id and tenant_id=tid;
  end if;
  return jsonb_build_object('ok',true,'duplicate',false,'id',v_id,'status',v_status,'total',v_total,'receive_result',v_receive_result);
end
$function$
;

CREATE OR REPLACE FUNCTION public.nv_return_purchase(p_po uuid, p_lines jsonb, p_note text DEFAULT NULL::text, p_request_key uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
 tid uuid:=public.cx_my_tenant(); role_name text:=public.cx_my_role();
 o public.purchase_orders; w public.warehouses; pl public.purchase_lines; mov record;
 it jsonb; line_id uuid; q numeric; returned_qty numeric; line_total bigint;
 total_amount bigint:=0; seq bigint; rid uuid; return_no text; existing public.purchase_returns;
 inventory_id uuid; payable_id uuid; jid uuid; entry_no text;
begin
 if auth.uid() is null or tid is null or role_name not in ('cfo','branch_manager','storekeeper','accountant') or not public.cx_has_screen('pur_orders') then raise exception 'forbidden'; end if;
 if p_lines is null or jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)=0 then raise exception 'purchase_return_lines_required'; end if;
 if p_request_key is not null then
  select * into existing from public.purchase_returns where tenant_id=tid and request_key=p_request_key;
  if found then
   if existing.purchase_order_id is distinct from p_po
      or (select count(*) from public.purchase_return_lines rl where rl.return_id=existing.id and rl.tenant_id=tid) <> jsonb_array_length(p_lines)
      or exists(
        select 1 from jsonb_array_elements(p_lines) x
        left join public.purchase_return_lines rl on rl.return_id=existing.id and rl.tenant_id=tid
          and rl.purchase_line_id=(x->>'purchase_line_id')::uuid
        where rl.purchase_line_id is null or rl.qty<>(x->>'qty')::numeric
      ) then raise exception 'purchase_return_request_key_reused'; end if;
   return jsonb_build_object('ok',true,'duplicate',true,'return_id',existing.id,'return_no',existing.return_no,'total',existing.total);
  end if;
 end if;
 select * into o from public.purchase_orders where id=p_po and tenant_id=tid for update;
 if not found or o.status<>'received' then raise exception 'purchase_order_not_received'; end if;
 if not exists(select 1 from public.suppliers s where s.id=o.supplier_id and s.tenant_id=tid) then raise exception 'purchase_supplier_not_found'; end if;
 if o.supplier_id is null then raise exception 'purchase_supplier_required'; end if;
 select * into w from public.warehouses where id=o.warehouse_id and tenant_id=tid;
 if not found or w.kind<>'branch' then raise exception 'purchase_warehouse_not_found'; end if;
 if w.branch_id is not null and not public.cx_can_branch(w.branch_id) then raise exception 'forbidden_branch'; end if;
 if role_name='branch_manager' and w.branch_id is null then raise exception 'branch_warehouse_required'; end if;
 perform pg_advisory_xact_lock(hashtext('purchase-return:'||p_po::text));
 if p_request_key is not null then
  select * into existing from public.purchase_returns where tenant_id=tid and request_key=p_request_key;
  if found then
   if existing.purchase_order_id is distinct from p_po
      or (select count(*) from public.purchase_return_lines rl where rl.return_id=existing.id and rl.tenant_id=tid) <> jsonb_array_length(p_lines)
      or exists(
        select 1 from jsonb_array_elements(p_lines) x
        left join public.purchase_return_lines rl on rl.return_id=existing.id and rl.tenant_id=tid
          and rl.purchase_line_id=(x->>'purchase_line_id')::uuid
        where rl.purchase_line_id is null or rl.qty<>(x->>'qty')::numeric
      ) then raise exception 'purchase_return_request_key_reused'; end if;
   return jsonb_build_object('ok',true,'duplicate',true,'return_id',existing.id,'return_no',existing.return_no,'total',existing.total);
  end if;
 end if;
 insert into public.tenant_counters(tenant_id,name,value) values(tid,'purchase_return',1)
 on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
 return_no:='PRT-'||lpad(seq::text,7,'0'); rid:=gen_random_uuid();
 insert into public.purchase_returns(id,tenant_id,purchase_order_id,supplier_id,warehouse_id,return_no,request_key,status,total,note,created_by)
 values(rid,tid,o.id,o.supplier_id,o.warehouse_id,return_no,p_request_key,'posted',1,left(nullif(trim(p_note),''),500),auth.uid());
 for it in select value from jsonb_array_elements(p_lines) loop
  if nullif(it->>'purchase_line_id','') is null or nullif(it->>'qty','') is null then raise exception 'bad_purchase_return_line'; end if;
  line_id:=(it->>'purchase_line_id')::uuid; q:=(it->>'qty')::numeric;
  if q<=0 then raise exception 'purchase_return_qty_must_be_positive'; end if;
  select * into pl from public.purchase_lines where id=line_id and po_id=o.id and tenant_id=tid for update;
  if not found then raise exception 'purchase_line_not_in_order'; end if;
  if not exists(select 1 from public.products p where p.id=pl.product_id and p.tenant_id=tid and p.is_active) then raise exception 'purchase_product_not_found'; end if;
  select coalesce(sum(rl.qty),0) into returned_qty
  from public.purchase_return_lines rl join public.purchase_returns rr on rr.id=rl.return_id
  where rl.purchase_line_id=pl.id and rl.tenant_id=tid and rr.status='posted';
  if returned_qty+q>pl.qty then raise exception 'purchase_return_exceeds_received_qty'; end if;
  line_total:=round(q*pl.unit_cost)::bigint;
  insert into public.purchase_return_lines(tenant_id,return_id,purchase_line_id,product_id,qty,unit_cost,line_total)
  values(tid,rid,pl.id,pl.product_id,q,pl.unit_cost,line_total);
  total_amount:=total_amount+line_total;
 end loop;
 if total_amount<=0 then raise exception 'purchase_return_total_must_be_positive'; end if;
 -- Match the stock lock used by store_place_order so reservations and supplier returns cannot race.
 for mov in select distinct rl.product_id from public.purchase_return_lines rl
  where rl.return_id=rid and rl.tenant_id=tid order by rl.product_id loop
  perform pg_advisory_xact_lock(hashtext(coalesce(w.branch_id::text,o.warehouse_id::text)||':'||mov.product_id::text));
 end loop;
 -- Never return units already reserved for a pending customer order.
 if exists (
  select 1 from (
   select product_id,sum(qty) qty from public.purchase_return_lines
   where return_id=rid and tenant_id=tid group by product_id
  ) x
  where x.qty > (
   select coalesce((select sum(sm.qty) from public.stock_movements sm
     where sm.tenant_id=tid and sm.warehouse_id=o.warehouse_id and sm.product_id=x.product_id),0)
    -coalesce((select sum(sr.qty) from public.store_stock_reservations sr
     where sr.tenant_id=tid and sr.warehouse_id=o.warehouse_id and sr.product_id=x.product_id and sr.status='reserved'),0)
  )
 ) then raise exception 'purchase_return_exceeds_available_unreserved_stock'; end if;
 update public.purchase_returns set total=total_amount where id=rid and tenant_id=tid;
 for mov in select rl.product_id,rl.qty from public.purchase_return_lines rl
  where rl.return_id=rid and rl.tenant_id=tid loop
  insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by)
  values(gen_random_uuid(),tid,o.warehouse_id,mov.product_id,-mov.qty,'return','Purchase return '||return_no,rid,auth.uid());
 end loop;
 perform public.finance_seed_chart_for_tenant(tid);
 select id into inventory_id from public.finance_accounts where tenant_id=tid and code='1300';
 select id into payable_id from public.finance_accounts where tenant_id=tid and code='2100';
 if inventory_id is null or payable_id is null then raise exception 'account_chart_incomplete'; end if;
 select id into jid from public.finance_journals where tenant_id=tid and source_type='purchase_return' and source_id=rid;
 if jid is null then
  insert into public.tenant_counters(tenant_id,name,value) values(tid,'finance_auto_journal',1)
  on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
  entry_no:='PRT-'||lpad(seq::text,7,'0'); jid:=gen_random_uuid();
  insert into public.finance_journals(id,tenant_id,branch_id,entry_no,entry_date,description,source_type,source_id,idempotency_key,status,total_debit,total_credit,created_by,posted_by,posted_at)
  values(jid,tid,w.branch_id,entry_no,now()::date,'إشعار خصم مرتجع مشتريات '||return_no,'purchase_return',rid,'purchase_return:'||rid::text,'posted',total_amount,total_amount,auth.uid(),auth.uid(),now());
  insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description,party_kind,party_id)
  values(tid,jid,payable_id,total_amount,0,'تخفيض مستحقات المورد بإشعار خصم','supplier',o.supplier_id);
  insert into public.finance_journal_lines(tenant_id,journal_id,account_id,debit,credit,description)
  values(tid,jid,inventory_id,0,total_amount,'تخفيض قيمة المخزون المرتجع للمورد');
 end if;
 insert into public.party_ledger(tenant_id,party_kind,party_id,kind,delta,note,created_by)
 values(tid,'supplier',o.supplier_id,'payment',-total_amount,'إشعار خصم مرتجع مشتريات '||return_no,auth.uid());
 return jsonb_build_object('ok',true,'duplicate',false,'return_id',rid,'return_no',return_no,'total',total_amount,'journal_id',jid,'stock_reversed',true,'supplier_credit_note',true);
end $function$
;
