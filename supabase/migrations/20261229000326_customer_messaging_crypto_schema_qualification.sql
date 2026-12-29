do $$
declare sig regprocedure; def text;
begin
 foreach sig in array array[
  'public.customer_open_conversation(uuid,uuid,text,text,text,text,text,text)'::regprocedure,
  'public.customer_get_conversation(uuid,text)'::regprocedure,
  'public.customer_send_message(uuid,text,text)'::regprocedure
 ] loop
  select pg_get_functiondef(sig) into def;
  def:=replace(def,'extensions.digest(','digest(');
  def:=replace(def,'digest(','extensions.digest(');
  def:=replace(def,'extensions.gen_random_bytes(','gen_random_bytes(');
  def:=replace(def,'gen_random_bytes(','extensions.gen_random_bytes(');
  execute def;
 end loop;
end $$;