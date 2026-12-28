// يولّد رابط دفع مباشر من حساب التاجر نفسه (Kashier أو Paymob). مفاتيح التاجر بتتقرا هنا في السيرفر بس.
import { createClient } from 'jsr:@supabase/supabase-js@2';
const APP_ORIGIN = 'https://dezalagina9-creator.github.io';
const cors = { 'Access-Control-Allow-Origin': APP_ORIGIN, 'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type', 'Access-Control-Allow-Methods': 'POST, OPTIONS', 'Vary': 'Origin' };
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...cors, 'Content-Type': 'application/json' } });
const hex = (b: ArrayBuffer) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, '0')).join('');
const hmac256 = async (key: string, msg: string) => { const k = await crypto.subtle.importKey('raw', new TextEncoder().encode(key), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']); return hex(await crypto.subtle.sign('HMAC', k, new TextEncoder().encode(msg))); };
Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return json({ error: 'method' }, 405);
  try {
    const { track, gateway, return_url } = await req.json();
    if (typeof track !== 'string' || !/^[a-f0-9]{32}$/.test(track) || !['kashier', 'paymob'].includes(gateway)) return json({ error: 'bad_request' }, 400);
    if (typeof return_url !== 'string' || return_url.length > 500) return json({ error: 'bad_return_url' }, 400);
    const requestOrigin = req.headers.get('origin') || '';
    let redirect: URL;
    try { redirect = new URL(return_url); } catch { return json({ error: 'bad_return_url' }, 400); }
    if (requestOrigin !== APP_ORIGIN || redirect.origin !== APP_ORIGIN || !(redirect.pathname === '/Sahla' || redirect.pathname.startsWith('/Sahla/'))) return json({ error: 'bad_return_url' }, 400);
    const base = Deno.env.get('SUPABASE_URL')!; const sb = createClient(base, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
    // يدعم طلب المتجر العام وطلبات المطاعم والحجوزات. بيانات مفاتيح التاجر لا تغادر السيرفر.
    let o: { id: string; tenant_id: string; total: number; payment_status: string; phone: string | null; customer_name: string | null; status?: string; payment_method?: string | null; payment_attempt_ref?: string | null } | null = null; let kind: 'order' | 'store_order' | 'booking' = 'order';
    const { data: so } = await sb.from('store_orders').select('id,tenant_id,total,payment_status,phone,customer_name,status,payment_method,payment_attempt_ref').eq('track_token', track).maybeSingle();
    if (so) { o = so as any; kind = 'store_order'; }
    else {
      const { data: ro } = await sb.from('rest_orders').select('id,tenant_id,total,payment_status,phone,customer_name,status').eq('track_token', track).maybeSingle();
      if (ro) o = ro as any;
      else {
      const { data: b } = await sb.from('svc_bookings').select('id,tenant_id,amount_due,pay_status,request_phone,status,svc_clients(name)').eq('track', track).maybeSingle();
      if (b) { if ((b as any).status === 'cancelled') return json({ error: 'cancelled' }, 409); if (!(Number((b as any).amount_due) > 0)) return json({ error: 'no_deposit' }, 400); kind = 'booking'; o = { id: b.id, tenant_id: b.tenant_id, total: Number((b as any).amount_due), payment_status: (b as any).pay_status === 'paid' ? 'paid' : 'unpaid', phone: (b as any).request_phone, customer_name: (b as any).svc_clients?.name ?? null }; }
      }
    }
    if (!o) return json({ error: 'order_not_found' }, 404);
    if (o.payment_status === 'paid' || o.payment_status === 'refunded') return json({ error: 'already_paid' }, 409);
    if (kind !== 'booking' && o.status === 'cancelled') return json({ error: 'cancelled' }, 409);
    if (kind === 'store_order' && (o.payment_status !== 'unpaid' || o.status === 'delivered')) return json({ error: 'order_not_payable' }, 409);
    if (kind === 'store_order' && o.payment_method && o.payment_method !== 'cod') return json({ error: 'checkout_already_started' }, 409);
    const { data: s } = await sb.from('store_payment_settings').select('*').eq('tenant_id', o.tenant_id).maybeSingle();
    // متجر الزائر لا يقبل دفعاً مباشراً للتاجر؛ يلزم موفر ضمان وتسوية فعلي حتى لا تُحوّل الأموال قبل تأكيد العميل.
    if (kind === 'store_order') return json({ error: 'escrow_adapter_not_configured' }, 503);
    if (!s || !s.is_prepaid_enabled || !(s.active_gateway === gateway || s.active_gateway === 'both')) return json({ error: 'gateway_not_enabled' }, 400);
    // الدفع المباشر لحساب التاجر مدعوم؛ وضع الضمان لا يُفعّل قبل اعتماد موفر تسوية حقيقي.
    if (s.escrow_enabled) return json({ error: 'escrow_adapter_not_configured' }, 503);
    const ref = `${o.id}_${Date.now().toString(36)}`; const egp = (Number(o.total) / 100).toFixed(2); const hook = `${base}/functions/v1/payment-webhook`;
    let url = '';
    if (gateway === 'kashier') {
      if (!s.kashier_merchant_id || !s.kashier_api_key) return json({ error: 'gateway_not_configured' }, 400);
      const hash = await hmac256(s.kashier_api_key, `/?payment=${s.kashier_merchant_id}.${ref}.${egp}.EGP`);
      const q = new URLSearchParams({ merchantId: s.kashier_merchant_id, orderId: ref, amount: egp, currency: 'EGP', hash, mode: s.kashier_mode, merchantRedirect: return_url, serverWebhook: `${hook}?g=kashier`, display: 'ar' });
      url = `https://checkout.kashier.io/?${q.toString()}`;
    } else {
      if (!s.paymob_api_key || !s.paymob_integration_id || !s.paymob_iframe_id) return json({ error: 'gateway_not_configured' }, 400);
      const cents = Math.round(Number(o.total)); const P = 'https://accept.paymob.com/api';
      const post = async (path: string, body: unknown) => { const r = await fetch(`${P}${path}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) }); if (!r.ok) throw new Error(`paymob_${path}_${r.status}`); return r.json(); };
      const auth = await post('/auth/tokens', { api_key: s.paymob_api_key });
      const ord = await post('/ecommerce/orders', { auth_token: auth.token, delivery_needed: false, amount_cents: cents, currency: 'EGP', merchant_order_id: ref, items: [] });
      const nm = String(o.customer_name || 'Customer').split(' ');
      const pk = await post('/acceptance/payment_keys', { auth_token: auth.token, amount_cents: cents, expiration: 3600, order_id: ord.id, currency: 'EGP', integration_id: Number(s.paymob_integration_id),
        billing_data: { apartment: 'NA', email: 'customer@nodeva.app', floor: 'NA', first_name: nm[0] || 'Customer', street: 'NA', building: 'NA', phone_number: o.phone || '01000000000', shipping_method: 'NA', postal_code: 'NA', city: 'NA', country: 'EG', last_name: nm.slice(1).join(' ') || 'NA', state: 'NA' } });
      url = `https://accept.paymob.com/api/acceptance/iframes/${encodeURIComponent(s.paymob_iframe_id)}?payment_token=${encodeURIComponent(pk.token)}`;
    }
    if (kind === 'order') await sb.from('rest_orders').update({ payment_method: gateway, updated_at: new Date().toISOString() }).eq('id', o.id).neq('payment_status', 'paid');
    else if (kind === 'store_order') { const { data: updated, error: updateError } = await sb.from('store_orders').update({ payment_method: gateway, payment_attempt_ref: ref, payment_attempt_reset_verified: false, updated_at: new Date().toISOString() }).eq('id', o.id).eq('payment_status', 'unpaid').eq('payment_method', 'cod').is('payment_attempt_ref', null).neq('status', 'cancelled').neq('status', 'delivered').select('id').maybeSingle(); if (updateError || !updated) return json({ error: 'checkout_already_started_or_order_changed' }, 409); }
    else await sb.from('svc_bookings').update({ pay_method: gateway }).eq('id', o.id).neq('pay_status', 'paid');
    return json({ url });
  } catch (e) { console.error('checkout_error', String((e as Error).message)); return json({ error: 'checkout_failed' }, 502); }
});
