do $fix$
declare def text;
begin
 select pg_get_functiondef('public.store_set_status(uuid,text)'::regprocedure) into def;
 if position($old$  else
    if r<>'cfo'$old$ in def)=0 then raise exception 'store_set_status branch guard not found'; end if;
 def:=replace(def,$old$  else
    if r<>'cfo'$old$,$new$  else
    if not public.cx_has_screen('store_orders') then raise exception 'forbidden_screen'; end if;
    if r<>'cfo'$new$);
 execute def;
end $fix$;
