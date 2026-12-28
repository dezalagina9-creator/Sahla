-- SQL NULL does not satisfy a PL/pgSQL IF condition; explicitly reject missing PINs.
do $migration$
declare
  v_def text;
begin
  select pg_get_functiondef('public.rs_customer_auth(text,text,text,text)'::regprocedure) into v_def;
  if position($old$p_pin is null or length(regexp_replace(ph,'[^0-9]','','g'))<8$old$ in v_def)>0 then
    raise exception 'rs_customer_auth already has the null-PIN guard';
  end if;
  if position($old$length(regexp_replace(ph,'[^0-9]','','g'))<8 or length(ph)>16 or p_pin !~ '^[0-9]{4,8}'$old$ in v_def)=0 then
    raise exception 'rs_customer_auth validation signature changed';
  end if;
  v_def:=replace(v_def,
    $old$length(regexp_replace(ph,'[^0-9]','','g'))<8 or length(ph)>16 or p_pin !~ '^[0-9]{4,8}$'$old$,
    $new$p_pin is null or length(regexp_replace(ph,'[^0-9]','','g'))<8 or length(ph)>16 or p_pin !~ '^[0-9]{4,8}$'$new$);
  execute v_def;

  select pg_get_functiondef('public.rs_delete_customer_secure(uuid,text)'::regprocedure) into v_def;
  if position($old$p_customer is null or p_pin is null$old$ in v_def)>0 then
    raise exception 'rs_delete_customer_secure already has the null-PIN guard';
  end if;
  if position($old$p_customer is null or p_pin !~ '^[0-9]{4,8}$'$old$ in v_def)=0 then
    raise exception 'rs_delete_customer_secure validation signature changed';
  end if;
  v_def:=replace(v_def,
    $old$p_customer is null or p_pin !~ '^[0-9]{4,8}$'$old$,
    $new$p_customer is null or p_pin is null or p_pin !~ '^[0-9]{4,8}$'$new$);
  execute v_def;
end
$migration$;
