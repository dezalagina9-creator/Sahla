do $$
declare def text;
begin
 select pg_get_functiondef('public.mtn_complete_order(uuid,jsonb,bigint,bigint,uuid)'::regprocedure) into def;
 if position('left join public.maintenance_order_items i on i.order_id=v.id and i.product_id=(x->>''product_id'')::uuid where i.id is null' in def)=0 then raise exception 'mtn_complete_order_shape_changed'; end if;
 def:=replace(def,'left join public.maintenance_order_items i on i.order_id=v.id and i.product_id=(x->>''product_id'')::uuid where i.id is null','left join public.maintenance_order_items mi on mi.order_id=v.id and mi.product_id=(x->>''product_id'')::uuid where mi.id is null');
 execute def;
end $$;