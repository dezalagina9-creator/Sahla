create table if not exists public.customer_conversations (
 id uuid primary key default gen_random_uuid(), tenant_id uuid not null references public.tenants(id) on delete cascade,
 branch_id uuid references public.branches(id), channel text not null default 'general' check(channel in ('store','restaurant','service','general')),
 customer_name text not null, customer_phone text not null, customer_email text, subject text,
 status text not null default 'open' check(status in ('open','closed')), access_token_hash text not null,
 last_message_preview text, last_message_at timestamptz not null default now(), created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(), created_by uuid references auth.users(id)
);
create index if not exists customer_conversations_tenant_branch_status_idx on public.customer_conversations(tenant_id,branch_id,status,last_message_at desc);
create index if not exists customer_conversations_tenant_phone_idx on public.customer_conversations(tenant_id,customer_phone,created_at desc);
create table if not exists public.customer_messages (
 id uuid primary key default gen_random_uuid(), tenant_id uuid not null references public.tenants(id) on delete cascade,
 conversation_id uuid not null references public.customer_conversations(id) on delete cascade,
 sender_type text not null check(sender_type in ('customer','business')), sender_id uuid references auth.users(id),
 body text not null check(length(trim(body)) between 1 and 4000), created_at timestamptz not null default now(), read_at timestamptz
);
create index if not exists customer_messages_conversation_idx on public.customer_messages(tenant_id,conversation_id,created_at);
create index if not exists customer_messages_unread_idx on public.customer_messages(tenant_id,conversation_id,sender_type,read_at);
create table if not exists public.customer_conversation_limits (
 tenant_id uuid not null references public.tenants(id) on delete cascade, contact_hash text not null,
 window_started_at timestamptz not null default now(), open_count integer not null default 0, updated_at timestamptz not null default now(),
 primary key(tenant_id,contact_hash)
);
alter table public.customer_conversations enable row level security;
alter table public.customer_messages enable row level security;
alter table public.customer_conversation_limits enable row level security;
revoke all on public.customer_conversations,public.customer_messages,public.customer_conversation_limits from public,anon,authenticated;

create or replace function public.customer_messaging_enabled(p_tenant_id uuid)
returns boolean language sql stable security definer set search_path=public
as $$ select exists(select 1 from public.tenants t where t.id=p_tenant_id and t.is_active and t.sub_status<>'expired' and (t.modules is null or 'messaging'=any(t.modules))); $$;

create or replace function public.customer_open_conversation(p_tenant_id uuid,p_branch_id uuid,p_channel text,p_customer_name text,p_customer_phone text,p_customer_email text,p_subject text,p_message text)
returns jsonb language plpgsql security definer set search_path=public
as $$
declare t public.tenants; v_phone text; v_hash text; v_count integer; v_token text; v_conv public.customer_conversations;
begin
 select * into t from public.tenants where id=p_tenant_id and is_active and sub_status<>'expired';
 if not found or not public.customer_messaging_enabled(p_tenant_id) then raise exception 'messaging_not_enabled'; end if;
 if p_channel not in ('store','restaurant','service','general') then raise exception 'invalid_channel'; end if;
 if length(trim(coalesce(p_customer_name,''))) not between 2 and 80 then raise exception 'invalid_customer_name'; end if;
 v_phone:=regexp_replace(coalesce(p_customer_phone,''),'[^0-9]','','g');
 if length(v_phone) not between 8 and 18 then raise exception 'invalid_customer_phone'; end if;
 if length(trim(coalesce(p_message,''))) not between 1 and 4000 then raise exception 'invalid_message'; end if;
 if p_branch_id is not null and not exists(select 1 from public.branches b where b.id=p_branch_id and b.tenant_id=p_tenant_id and b.is_active) then raise exception 'invalid_branch'; end if;
 if length(trim(coalesce(p_customer_email,'')))>180 or length(trim(coalesce(p_subject,'')))>120 then raise exception 'invalid_contact_or_subject'; end if;
 v_hash:=encode(digest(v_phone,'sha256'),'hex');
 insert into public.customer_conversation_limits(tenant_id,contact_hash,window_started_at,open_count) values(p_tenant_id,v_hash,now(),1)
 on conflict(tenant_id,contact_hash) do update set open_count=case when public.customer_conversation_limits.window_started_at<now()-interval '1 hour' then 1 else public.customer_conversation_limits.open_count+1 end,
 window_started_at=case when public.customer_conversation_limits.window_started_at<now()-interval '1 hour' then now() else public.customer_conversation_limits.window_started_at end,updated_at=now()
 returning open_count into v_count;
 if v_count>5 then raise exception 'conversation_rate_limited'; end if;
 v_token:=encode(gen_random_bytes(32),'hex');
 insert into public.customer_conversations(tenant_id,branch_id,channel,customer_name,customer_phone,customer_email,subject,status,access_token_hash,last_message_preview,last_message_at,created_by)
 values(p_tenant_id,p_branch_id,p_channel,trim(p_customer_name),v_phone,nullif(trim(coalesce(p_customer_email,'')),''),nullif(trim(coalesce(p_subject,'')),''),'open',encode(digest(v_token,'sha256'),'hex'),left(trim(p_message),180),now(),auth.uid()) returning * into v_conv;
 insert into public.customer_messages(tenant_id,conversation_id,sender_type,sender_id,body) values(p_tenant_id,v_conv.id,'customer',auth.uid(),trim(p_message));
 return jsonb_build_object('conversation_id',v_conv.id,'access_token',v_token,'status',v_conv.status);
end $$;

create or replace function public.customer_get_conversation(p_conversation_id uuid,p_access_token text)
returns jsonb language plpgsql security definer set search_path=public
as $$
declare c public.customer_conversations;
begin
 select * into c from public.customer_conversations where id=p_conversation_id and access_token_hash=encode(digest(coalesce(p_access_token,''),'sha256'),'hex');
 if not found then raise exception 'conversation_not_found'; end if;
 update public.customer_messages set read_at=now() where tenant_id=c.tenant_id and conversation_id=c.id and sender_type='business' and read_at is null;
 return jsonb_build_object('conversation',jsonb_build_object('id',c.id,'customer_name',c.customer_name,'subject',c.subject,'status',c.status,'channel',c.channel,'last_message_at',c.last_message_at),
 'messages',(select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'sender_type',m.sender_type,'body',m.body,'created_at',m.created_at,'read_at',m.read_at) order by m.created_at),'[]'::jsonb) from public.customer_messages m where m.tenant_id=c.tenant_id and m.conversation_id=c.id));
end $$;

create or replace function public.customer_send_message(p_conversation_id uuid,p_access_token text,p_message text)
returns jsonb language plpgsql security definer set search_path=public
as $$
declare c public.customer_conversations; n integer; mid uuid;
begin
 if length(trim(coalesce(p_message,''))) not between 1 and 4000 then raise exception 'invalid_message'; end if;
 select * into c from public.customer_conversations where id=p_conversation_id and access_token_hash=encode(digest(coalesce(p_access_token,''),'sha256'),'hex') for update;
 if not found then raise exception 'conversation_not_found'; end if;
 select count(*) into n from public.customer_messages where conversation_id=c.id and sender_type='customer' and created_at>now()-interval '1 minute';
 if n>=10 then raise exception 'message_rate_limited'; end if;
 insert into public.customer_messages(tenant_id,conversation_id,sender_type,sender_id,body) values(c.tenant_id,c.id,'customer',auth.uid(),trim(p_message)) returning id into mid;
 update public.customer_conversations set status='open',last_message_preview=left(trim(p_message),180),last_message_at=now(),updated_at=now() where id=c.id;
 return jsonb_build_object('message_id',mid,'status','open');
end $$;

create or replace function public.customer_message_guard()
returns uuid language plpgsql stable security definer set search_path=public
as $$
declare tid uuid:=public.cx_my_tenant(); r text:=public.cx_my_role();
begin
 if auth.uid() is null or tid is null or r not in ('cfo','branch_manager') or not public.cx_has_screen('customer_messages') then raise exception 'forbidden'; end if;
 if not public.customer_messaging_enabled(tid) then raise exception 'messaging_not_enabled'; end if;
 return tid;
end $$;

create or replace function public.customer_list_conversations(p_status text default 'open')
returns jsonb language plpgsql stable security definer set search_path=public
as $$
declare tid uuid:=public.customer_message_guard(); r text:=public.cx_my_role();
begin
 if p_status not in ('open','closed','all') then raise exception 'invalid_status_filter'; end if;
 return (select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'branch_id',c.branch_id,'branch_name',b.name,'channel',c.channel,'customer_name',c.customer_name,'customer_phone',c.customer_phone,'customer_email',c.customer_email,'subject',c.subject,'status',c.status,'last_message_preview',c.last_message_preview,'last_message_at',c.last_message_at,'created_at',c.created_at,'unread_count',(select count(*) from public.customer_messages m where m.tenant_id=tid and m.conversation_id=c.id and m.sender_type='customer' and m.read_at is null)) order by c.last_message_at desc),'[]'::jsonb)
 from public.customer_conversations c left join public.branches b on b.id=c.branch_id where c.tenant_id=tid and (p_status='all' or c.status=p_status) and (r='cfo' or public.cx_can_branch(c.branch_id)));
end $$;

create or replace function public.customer_get_business_conversation(p_conversation_id uuid)
returns jsonb language plpgsql stable security definer set search_path=public
as $$
declare tid uuid:=public.customer_message_guard(); r text:=public.cx_my_role(); c public.customer_conversations;
begin
 select * into c from public.customer_conversations where id=p_conversation_id and tenant_id=tid and (r='cfo' or public.cx_can_branch(branch_id));
 if not found then raise exception 'conversation_not_found'; end if;
 return jsonb_build_object('conversation',jsonb_build_object('id',c.id,'branch_id',c.branch_id,'channel',c.channel,'customer_name',c.customer_name,'customer_phone',c.customer_phone,'customer_email',c.customer_email,'subject',c.subject,'status',c.status,'created_at',c.created_at),
 'messages',(select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'sender_type',m.sender_type,'body',m.body,'created_at',m.created_at,'read_at',m.read_at) order by m.created_at),'[]'::jsonb) from public.customer_messages m where m.tenant_id=tid and m.conversation_id=c.id));
end $$;

create or replace function public.customer_reply(p_conversation_id uuid,p_message text)
returns jsonb language plpgsql security definer set search_path=public
as $$
declare tid uuid:=public.customer_message_guard(); r text:=public.cx_my_role(); c public.customer_conversations; mid uuid;
begin
 if length(trim(coalesce(p_message,''))) not between 1 and 4000 then raise exception 'invalid_message'; end if;
 select * into c from public.customer_conversations where id=p_conversation_id and tenant_id=tid and (r='cfo' or public.cx_can_branch(branch_id)) for update;
 if not found then raise exception 'conversation_not_found'; end if;
 insert into public.customer_messages(tenant_id,conversation_id,sender_type,sender_id,body) values(tid,c.id,'business',auth.uid(),trim(p_message)) returning id into mid;
 update public.customer_conversations set status='open',last_message_preview=left(trim(p_message),180),last_message_at=now(),updated_at=now() where id=c.id;
 return jsonb_build_object('message_id',mid,'status','open');
end $$;

create or replace function public.customer_mark_conversation_read(p_conversation_id uuid)
returns jsonb language plpgsql security definer set search_path=public
as $$
declare tid uuid:=public.customer_message_guard(); r text:=public.cx_my_role(); c public.customer_conversations; n integer;
begin
 select * into c from public.customer_conversations where id=p_conversation_id and tenant_id=tid and (r='cfo' or public.cx_can_branch(branch_id));
 if not found then raise exception 'conversation_not_found'; end if;
 update public.customer_messages set read_at=now() where tenant_id=tid and conversation_id=c.id and sender_type='customer' and read_at is null;
 get diagnostics n=row_count;
 return jsonb_build_object('marked_read',n);
end $$;

create or replace function public.customer_close_conversation(p_conversation_id uuid)
returns jsonb language plpgsql security definer set search_path=public
as $$
declare tid uuid:=public.customer_message_guard(); r text:=public.cx_my_role(); c public.customer_conversations;
begin
 update public.customer_conversations set status='closed',updated_at=now() where id=p_conversation_id and tenant_id=tid and (r='cfo' or public.cx_can_branch(branch_id)) returning * into c;
 if not found then raise exception 'conversation_not_found'; end if;
 return jsonb_build_object('id',c.id,'status',c.status);
end $$;

revoke all on function public.customer_messaging_enabled(uuid) from public;
revoke all on function public.customer_open_conversation(uuid,uuid,text,text,text,text,text,text) from public;
revoke all on function public.customer_get_conversation(uuid,text) from public;
revoke all on function public.customer_send_message(uuid,text,text) from public;
revoke all on function public.customer_message_guard() from public,anon;
revoke all on function public.customer_list_conversations(text) from public,anon;
revoke all on function public.customer_get_business_conversation(uuid) from public,anon;
revoke all on function public.customer_reply(uuid,text) from public,anon;
revoke all on function public.customer_mark_conversation_read(uuid) from public,anon;
revoke all on function public.customer_close_conversation(uuid) from public,anon;
grant execute on function public.customer_messaging_enabled(uuid) to anon,authenticated;
grant execute on function public.customer_open_conversation(uuid,uuid,text,text,text,text,text,text) to anon,authenticated;
grant execute on function public.customer_get_conversation(uuid,text) to anon,authenticated;
grant execute on function public.customer_send_message(uuid,text,text) to anon,authenticated;
grant execute on function public.customer_message_guard() to authenticated;
grant execute on function public.customer_list_conversations(text) to authenticated;
grant execute on function public.customer_get_business_conversation(uuid) to authenticated;
grant execute on function public.customer_reply(uuid,text) to authenticated;
grant execute on function public.customer_mark_conversation_read(uuid) to authenticated;
grant execute on function public.customer_close_conversation(uuid) to authenticated;
