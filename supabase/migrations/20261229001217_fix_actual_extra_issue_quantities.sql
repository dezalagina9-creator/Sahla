do $$
declare sig regprocedure; def text; old_fragment text:='set qty_used=used_qty,qty_returned=greatest(0,i.qty_issued-used_qty),line_cost=round(used_qty*i.unit_cost)::bigint where id=i.id;';
new_fragment text:='set qty_issued=greatest(i.qty_issued,used_qty),qty_used=used_qty,qty_returned=greatest(0,greatest(i.qty_issued,used_qty)-used_qty),line_cost=round(used_qty*i.unit_cost)::bigint where id=i.id;';
begin
 foreach sig in array array[
  'public.mtn_complete_order(uuid,jsonb,bigint,bigint,uuid)'::regprocedure,
  'public.mfg_complete_order(uuid,jsonb,numeric,bigint,bigint,uuid)'::regprocedure
 ] loop
  select pg_get_functiondef(sig) into def;
  if position(old_fragment in def)=0 then
   if position(new_fragment in def)>0 then continue; end if;
   raise exception 'actual_issue_qty_update_shape_changed:%',sig;
  end if;
  def:=replace(def,old_fragment,new_fragment);
  execute def;
 end loop;
end $$;