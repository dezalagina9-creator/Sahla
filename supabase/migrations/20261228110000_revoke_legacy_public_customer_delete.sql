-- The legacy customer-delete RPC has no caller in the current app and accepts only a customer token.
-- Disable direct API execution so a leaked/guessed token cannot be used to delete a restaurant customer.
revoke all on function public.rs_delete_customer(uuid) from public, anon, authenticated;
