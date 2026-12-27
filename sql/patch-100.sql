-- patch-100: supplier credit notes must reduce the supplier balance in the subledger
do $$
declare
 definition text;
 old_fragment text := '''payment'',total_amount,''إشعار خصم مرتجع مشتريات ''';
 new_fragment text := '''payment'',-total_amount,''إشعار خصم مرتجع مشتريات ''';
begin
 definition:=pg_get_functiondef('public.nv_return_purchase(uuid,jsonb,text,uuid)'::regprocedure);
 if position(old_fragment in definition)=0 then
  raise exception 'expected supplier return ledger posting fragment was not found; refusing unsafe replacement';
 end if;
 definition:=replace(definition,old_fragment,new_fragment);
 execute definition;
end $$;
revoke all on function public.nv_return_purchase(uuid,jsonb,text,uuid) from public;
grant execute on function public.nv_return_purchase(uuid,jsonb,text,uuid) to authenticated;
