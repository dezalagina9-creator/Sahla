-- patch-80: expose only configured direct-to-merchant gateways to public storefronts
create or replace function public.get_store_public_payment_methods(p_store_id uuid)
returns jsonb language sql stable security definer set search_path=public as $$
 select coalesce((
  select jsonb_build_object(
   'is_prepaid_enabled',s.is_prepaid_enabled,
   'active_gateway',s.active_gateway,
   'escrow_enabled',false,
   'paymob',s.is_prepaid_enabled and not s.escrow_enabled
     and s.active_gateway in ('paymob','both')
     and s.paymob_api_key is not null and s.paymob_integration_id is not null
     and s.paymob_iframe_id is not null and s.paymob_hmac_secret is not null,
   'kashier',s.is_prepaid_enabled and not s.escrow_enabled
     and s.active_gateway in ('kashier','both')
     and s.kashier_merchant_id is not null and s.kashier_api_key is not null,
   'instapay_address',s.instapay_address,
   'mobile_wallet_number',s.mobile_wallet_number
  )
  from public.store_payment_settings s join public.tenants t on t.id=s.tenant_id
  where s.tenant_id=p_store_id and t.is_active and t.sub_status<>'expired'
 ),jsonb_build_object('is_prepaid_enabled',false,'escrow_enabled',false,'paymob',false,'kashier',false))
$$;
revoke all on function public.get_store_public_payment_methods(uuid) from public;
grant execute on function public.get_store_public_payment_methods(uuid) to anon,authenticated;
