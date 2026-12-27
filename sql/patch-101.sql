-- patch-101: remove the stale 8-argument overload; the 9-argument function keeps p_sort defaulted for legacy callers
drop function public.pub_search2(text,text[],double precision,double precision,text,integer,integer,double precision);
revoke all on function public.pub_search2(text,text[],double precision,double precision,text,integer,integer,double precision,text) from public;
grant execute on function public.pub_search2(text,text[],double precision,double precision,text,integer,integer,double precision,text) to anon,authenticated;
notify pgrst,'reload schema';
