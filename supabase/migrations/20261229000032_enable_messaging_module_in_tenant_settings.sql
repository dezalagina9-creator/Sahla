do $$
declare def text;
begin
 select pg_get_functiondef('public.nv_set_modules(text[])'::regprocedure) into def;
 if position('''maintenance'')' in def)=0 then raise exception 'nv_set_modules_shape_changed'; end if;
 if position('''messaging''' in def)=0 then
  def:=replace(def,'''maintenance''))','''maintenance'',''messaging''))');
  execute def;
 end if;
end $$;