-- Enforce wholesale price <= effective retail price for products and branch overrides.
create or replace function public.store_validate_wholesale_price()
returns trigger
language plpgsql
security definer
set search_path=public
as $$
declare v_product_price bigint; v_product_wholesale bigint;
begin
  if tg_table_name='products' then
    if new.wholesale_price is not null and new.wholesale_price>new.price then
      raise exception 'wholesale_price_exceeds_retail';
    end if;
    if exists(
      select 1 from public.store_branch_products bp
      where bp.tenant_id=new.tenant_id and bp.product_id=new.id
        and coalesce(bp.wholesale_price,new.wholesale_price) is not null
        and coalesce(bp.wholesale_price,new.wholesale_price)>coalesce(bp.price,new.price)
    ) then
      raise exception 'wholesale_price_exceeds_branch_retail';
    end if;
    return new;
  end if;

  select p.price,p.wholesale_price into v_product_price,v_product_wholesale
  from public.products p where p.id=new.product_id and p.tenant_id=new.tenant_id;
  if not found then raise exception 'wholesale_product_not_found'; end if;
  if coalesce(new.wholesale_price,v_product_wholesale) is not null
     and coalesce(new.wholesale_price,v_product_wholesale)>coalesce(new.price,v_product_price) then
    raise exception 'wholesale_price_exceeds_retail';
  end if;
  return new;
end $$;

drop trigger if exists trg_products_validate_wholesale_price on public.products;
create trigger trg_products_validate_wholesale_price
before insert or update of price,wholesale_price,tenant_id
on public.products for each row execute function public.store_validate_wholesale_price();

drop trigger if exists trg_store_branch_products_validate_wholesale_price on public.store_branch_products;
create trigger trg_store_branch_products_validate_wholesale_price
before insert or update of price,wholesale_price,product_id,tenant_id
on public.store_branch_products for each row execute function public.store_validate_wholesale_price();

revoke all on function public.store_validate_wholesale_price() from public,anon,authenticated;
