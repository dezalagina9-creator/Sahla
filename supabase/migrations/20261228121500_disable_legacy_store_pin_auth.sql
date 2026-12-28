-- Retail customer sign-in now uses the Google/Apple OAuth flow.
-- Disable the obsolete public PIN RPC (including its legacy NULL-PIN edge case).
revoke all on function public.store_customer_auth(uuid,text,text,text) from public,anon,authenticated;
