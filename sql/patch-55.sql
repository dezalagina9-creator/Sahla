-- patch-55: recipe-based restaurant ingredient inventory and cost posting
create unique index if not exists menu_items_tenant_id_uidx on public.menu_items(tenant_id,id);
create unique index if not exists products_tenant_id_uidx on public.products(tenant_id,id);

create table if not exists public.restaurant_recipe_items (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  menu_item_id uuid not null,
  product_id uuid not null,
  qty numeric not null check (qty>0),
  waste_pct numeric not null default 0 check (waste_pct>=0 and waste_pct<=100),
  created_at timestamptz not null default now(),
  unique (tenant_id,menu_item_id,product_id),
  foreign key (tenant_id,menu_item_id) references public.menu_items(tenant_id,id) on delete cascade,
  foreign key (tenant_id,product_id) references public.products(tenant_id,id) on delete restrict
);
create index if not exists restaurant_recipe_items_menu_idx on public.restaurant_recipe_items(tenant_id,menu_item_id);
create index if not exists restaurant_recipe_items_product_idx on public.restaurant_recipe_items(tenant_id,product_id);
alter table public.restaurant_recipe_items enable row level security;
revoke all on public.restaurant_recipe_items from anon,authenticated;
grant select,insert,update,delete on public.restaurant_recipe_items to authenticated;
drop policy if exists restaurant_recipe_items_manage on public.restaurant_recipe_items;
create policy restaurant_recipe_items_manage on public.restaurant_recipe_items
for all to authenticated
using (tenant_id=public.cx_my_tenant() and public.cx_my_role() in ('cfo','branch_manager'))
with check (tenant_id=public.cx_my_tenant() and public.cx_my_role() in ('cfo','branch_manager'));

alter table public.rest_orders drop constraint if exists rest_orders_inventory_posting_status_check;
alter table public.rest_orders add constraint rest_orders_inventory_posting_status_check
check (inventory_posting_status in ('not_configured','pending_recipe','no_warehouse','insufficient_stock','posted'));

create or replace function public.rs_finalize_order(p_order uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare
  o public.rest_orders; cust uuid; inv uuid; seq bigint; tax_total bigint;
  customer_name text; customer_phone text; customer_name_from_auth text; customer_phone_from_auth text;
  method text; accounting jsonb; wh uuid; missing_recipe boolean; enough boolean:=true;
  inventory_status text:='pending_recipe'; item record; available numeric;
begin
  select * into o from public.rest_orders where id=p_order for update;
  if not found then raise exception 'not_found'; end if;
  if o.status<>'delivered' then raise exception 'order_not_delivered'; end if;
  if o.invoice_id is not null then
    accounting:=public.finance_post_invoice_internal(o.invoice_id);
    return jsonb_build_object('ok',true,'invoice_id',o.invoice_id,'invoice_status',o.invoice_posting_status,'inventory_status',o.inventory_posting_status,'accounting',accounting);
  end if;
  if o.branch_id is null then
    update public.rest_orders set invoice_posting_status='pending_branch' where id=o.id;
    return jsonb_build_object('ok',false,'reason','branch_required');
  end if;

  select id into wh from public.warehouses
  where tenant_id=o.tenant_id and branch_id=o.branch_id and kind='branch' order by id limit 1;
  if wh is null then
    select id into wh from public.warehouses where tenant_id=o.tenant_id and kind='main' order by id limit 1;
  end if;

  select exists(
    select 1 from public.rest_order_items oi
    where oi.order_id=o.id and (
      oi.item_id is null or not exists(
        select 1 from public.restaurant_recipe_items ri
        where ri.tenant_id=o.tenant_id and ri.menu_item_id=oi.item_id
      )
    )
  ) into missing_recipe;

  update public.rest_order_items oi
  set cost=(
    select round(coalesce(sum(ri.qty*(1+ri.waste_pct/100)*coalesce(p.cost,0)),0))::bigint
    from public.restaurant_recipe_items ri
    join public.products p on p.id=ri.product_id and p.tenant_id=ri.tenant_id
    where ri.tenant_id=o.tenant_id and ri.menu_item_id=oi.item_id
  )
  where oi.order_id=o.id and oi.item_id is not null
    and exists(select 1 from public.restaurant_recipe_items ri where ri.tenant_id=o.tenant_id and ri.menu_item_id=oi.item_id);

  if missing_recipe then
    inventory_status:='pending_recipe';
  elsif wh is null then
    inventory_status:='no_warehouse';
  else
    for item in
      select ri.product_id,sum(oi.qty*ri.qty*(1+ri.waste_pct/100)) as required_qty
      from public.rest_order_items oi
      join public.restaurant_recipe_items ri on ri.tenant_id=o.tenant_id and ri.menu_item_id=oi.item_id
      where oi.order_id=o.id
      group by ri.product_id order by ri.product_id
    loop
      perform pg_advisory_xact_lock(hashtext(wh::text||':'||item.product_id::text));
      select coalesce(sum(sm.qty),0)-coalesce((
        select sum(r.qty) from public.store_stock_reservations r
        where r.tenant_id=o.tenant_id and r.warehouse_id=wh and r.product_id=item.product_id and r.status='reserved'
      ),0)
      into available
      from public.stock_movements sm
      where sm.tenant_id=o.tenant_id and sm.warehouse_id=wh and sm.product_id=item.product_id;
      if available<item.required_qty then enough:=false; end if;
    end loop;
    if enough then
      for item in
        select ri.product_id,sum(oi.qty*ri.qty*(1+ri.waste_pct/100)) as required_qty
        from public.rest_order_items oi
        join public.restaurant_recipe_items ri on ri.tenant_id=o.tenant_id and ri.menu_item_id=oi.item_id
        where oi.order_id=o.id
        group by ri.product_id order by ri.product_id
      loop
        insert into public.stock_movements(id,tenant_id,warehouse_id,product_id,qty,kind,reason,ref_id,created_by)
        values(gen_random_uuid(),o.tenant_id,wh,item.product_id,-item.required_qty,'sale','restaurant_recipe',o.id,null);
      end loop;
      inventory_status:='posted';
    else
      inventory_status:='insufficient_stock';
    end if;
  end if;

  customer_name:=coalesce(nullif(trim(o.customer_name),''),'عميل المطعم');
  customer_phone:=nullif(trim(o.phone),'');
  if o.customer_id is not null then
    select c.name,c.phone into customer_name_from_auth,customer_phone_from_auth
    from public.rest_customers c where c.id=o.customer_id and c.tenant_id=o.tenant_id;
    customer_name:=coalesce(customer_name_from_auth,customer_name);
    customer_phone:=coalesce(customer_phone,customer_phone_from_auth);
  end if;
  if customer_phone is not null then
    select id into cust from public.customers where tenant_id=o.tenant_id and phone=customer_phone order by id limit 1;
    if cust is null then
      insert into public.customers(tenant_id,name,phone,address)
      values(o.tenant_id,customer_name,customer_phone,o.address) returning id into cust;
    end if;
  end if;

  insert into public.tenant_counters(tenant_id,name,value) values(o.tenant_id,'restaurant_invoice',1)
    on conflict(tenant_id,name) do update set value=public.tenant_counters.value+1 returning value into seq;
  tax_total:=coalesce((select sum(tax) from public.rest_order_items where order_id=o.id),0);
  inv:=gen_random_uuid();
  insert into public.invoices(id,tenant_id,branch_id,invoice_no,is_return,subtotal,discount,tax,total,change_given,customer_id,created_by,created_at,delivery_fee,channel,source_order_id)
  values(inv,o.tenant_id,o.branch_id,'RST-'||lpad(seq::text,7,'0'),false,o.subtotal,0,tax_total,o.total,0,cust,null,o.created_at,o.delivery_fee,'restaurant',o.id);

  insert into public.invoice_items(id,tenant_id,invoice_id,product_id,name,qty,unit_price,discount,tax,cost)
  select gen_random_uuid(),i.tenant_id,inv,null,i.name,i.qty,i.price,0,i.tax,i.cost
  from public.rest_order_items i where i.order_id=o.id;

  if o.payment_status='paid' then
    method:=coalesce(nullif(o.payment_method,''),'cash');
    insert into public.payments(id,tenant_id,invoice_id,method,amount,ref)
    values(gen_random_uuid(),o.tenant_id,inv,method,o.total,case when method='credit' then cust::text else null end);
  end if;
  accounting:=public.finance_post_invoice_internal(inv);
  update public.rest_orders set invoice_id=inv,invoice_posting_status='posted',inventory_posting_status=inventory_status where id=o.id;
  return jsonb_build_object('ok',true,'invoice_id',inv,'invoice_no','RST-'||lpad(seq::text,7,'0'),
    'invoice_status','posted','inventory_status',inventory_status,'accounting',accounting);
end $$;
