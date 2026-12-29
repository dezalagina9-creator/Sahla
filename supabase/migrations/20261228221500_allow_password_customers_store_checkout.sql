-- Allow email/password checkout only for confirmed identities.
-- Existing phone-only customer records are never silently linked to a new Auth identity:
-- the phone number must be verified before historical orders can be attached.
create or replace function public.store_customer_oauth_auth(p_tenant_id uuid,p_phone text,p_name text default null)
returns jsonb language plpgsql security definer set search_path=public,extensions as $$
declare
 v_user uuid:=auth.uid();
 v_provider text:=lower(coalesce(auth.jwt()->'app_metadata'->>'provider',''));
 v_phone text:=regexp_replace(coalesce(p_phone,''),'[^0-9]','','g');
 v_email text:=left(lower(coalesce(auth.jwt()->>'email','')),254);
 v_avatar text:=left(coalesce(auth.jwt()->'user_metadata'->>'avatar_url',auth.jwt()->'user_metadata'->>'picture',''),1000);
 v_name text:=left(coalesce(nullif(trim(p_name),''),auth.jwt()->'user_metadata'->>'full_name',auth.jwt()->'user_metadata'->>'name','زائر'),80);
 v_customer public.store_customers;
 v_existing public.store_customers;
 v_email_confirmed boolean:=false;
begin
 if v_user is null then raise exception 'login_required'; end if;
 if v_provider not in ('google','apple','email') then raise exception 'unsupported_auth_provider'; end if;
 if v_provider='email' then
   select exists(select 1 from auth.users u where u.id=v_user and u.email_confirmed_at is not null) into v_email_confirmed;
   if not v_email_confirmed then raise exception 'email_not_verified'; end if;
 end if;
 if length(v_phone)<8 or length(v_phone)>16 then raise exception 'bad_phone'; end if;
 if v_avatar !~ '^https://[^[:space:]]+$' then v_avatar:=null; end if;
 if not exists(select 1 from public.tenants where id=p_tenant_id and is_active and sub_status<>'expired')
    or not exists(select 1 from public.public_profiles where tenant_id=p_tenant_id and listed and show_catalog) then
   raise exception 'store_unavailable';
 end if;
 select * into v_customer from public.store_customers
  where tenant_id=p_tenant_id and auth_user_id=v_user for update;
 if not found then
   select * into v_existing from public.store_customers
    where tenant_id=p_tenant_id and phone=v_phone for update;
   if found then
     if v_existing.auth_user_id is not null and v_existing.auth_user_id<>v_user then
       raise exception 'phone_already_linked';
     end if;
     -- A matching phone alone is not proof of ownership of an old customer profile.
     raise exception 'phone_verification_required';
   end if;
   insert into public.store_customers(tenant_id,phone,name,pin_hash,auth_user_id,email,avatar_url,auth_provider)
   values(p_tenant_id,v_phone,v_name,crypt(gen_random_uuid()::text,gen_salt('bf')),v_user,
     nullif(v_email,''),v_avatar,v_provider)
   returning * into v_customer;
 else
   if regexp_replace(coalesce(v_customer.phone,''),'[^0-9]','','g')<>v_phone then
     raise exception 'phone_verification_required';
   end if;
   select * into v_existing from public.store_customers
    where tenant_id=p_tenant_id and phone=v_phone and id<>v_customer.id limit 1;
   if found then raise exception 'phone_already_linked'; end if;
   update public.store_customers set phone=v_phone,name=v_name,email=nullif(v_email,''),
     avatar_url=v_avatar,auth_provider=v_provider,token=gen_random_uuid()
    where id=v_customer.id returning * into v_customer;
 end if;
 return jsonb_build_object('token',v_customer.token,'name',v_customer.name,'phone',v_customer.phone,
   'email',v_customer.email,'avatar_url',v_customer.avatar_url,'provider',v_customer.auth_provider);
end; $$;
revoke all on function public.store_customer_oauth_auth(uuid,text,text) from public,anon;
grant execute on function public.store_customer_oauth_auth(uuid,text,text) to authenticated;
