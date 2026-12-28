import { createClient } from 'jsr:@supabase/supabase-js@2';

const cors = {
  'access-control-allow-origin': '*',
  'access-control-allow-headers': 'authorization, x-client-info, apikey, content-type',
  'access-control-allow-methods': 'POST, OPTIONS',
};
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status,
  headers: { ...cors, 'content-type': 'application/json', 'cache-control': 'no-store' },
});

async function readAll(client: any, table: string, columns: string) {
  const rows: any[] = [];
  for (let offset = 0; offset < 50000; offset += 1000) {
    const { data, error } = await client.from(table).select(columns).order('created_at', { ascending: false }).range(offset, offset + 999);
    if (error) throw error;
    rows.push(...(data || []));
    if (!data || data.length < 1000) break;
  }
  return rows;
}
async function readAuthUsers(client: any) {
  const users: any[] = [];
  for (let page = 1; page <= 50; page++) {
    const { data, error } = await client.auth.admin.listUsers({ page, perPage: 1000 });
    if (error) throw error;
    users.push(...(data?.users || []));
    if (!data?.users || data.users.length < 1000) break;
  }
  return users;
}
function orderStats(rows: any[]) {
  const map = new Map<string, { count: number; total: number; last: string | null }>();
  for (const row of rows) {
    if (!row.customer_id) continue;
    const stats = map.get(row.customer_id) || { count: 0, total: 0, last: null };
    stats.count += 1;
    stats.total += Number(row.total || 0);
    if (!stats.last || String(row.created_at || '') > stats.last) stats.last = row.created_at || null;
    map.set(row.customer_id, stats);
  }
  return map;
}

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);

  const url = Deno.env.get('SUPABASE_URL');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !serviceKey) return json({ error: 'server_configuration_missing' }, 500);

  const token = (req.headers.get('authorization') || '').replace(/^Bearer\\s+/i, '');
  if (!token) return json({ error: 'غير مسموح' }, 401);
  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: auth, error: authError } = await admin.auth.getUser(token);
  if (authError || !auth.user) return json({ error: 'غير مسموح' }, 401);

  const { data: profile } = await admin.from('profiles')
    .select('role,is_active')
    .eq('user_id', auth.user.id)
    .maybeSingle();
  if (profile?.role !== 'super_admin' || !profile.is_active) return json({ error: 'للسوبر أدمن فقط' }, 403);

  let body: any;
  try { body = await req.json(); } catch { return json({ error: 'invalid_json' }, 400); }
  if (body?.action !== 'list_visitors') return json({ error: 'أمر غير معروف' }, 400);

  try {
    const [stores, restaurants, tenants, storeOrders, restOrders, users] = await Promise.all([
      readAll(admin, 'store_customers', 'id,tenant_id,phone,name,created_at,auth_user_id,email,avatar_url,auth_provider'),
      readAll(admin, 'rest_customers', 'id,tenant_id,phone,name,created_at'),
      readAll(admin, 'tenants', 'id,name,business_type'),
      readAll(admin, 'store_orders', 'id,tenant_id,customer_id,total,created_at,status'),
      readAll(admin, 'rest_orders', 'id,tenant_id,customer_id,total,created_at,status'),
      readAuthUsers(admin),
    ]);

    const tenantMap = new Map(tenants.map((t: any) => [t.id, t]));
    const userMap = new Map(users.map((u: any) => [u.id, u]));
    const storeMap = orderStats(storeOrders);
    const restaurantMap = orderStats(restOrders);

    const storeVisitors = stores.map((customer: any) => {
      const tenant: any = tenantMap.get(customer.tenant_id) || {};
      const user: any = userMap.get(customer.auth_user_id);
      const stats = storeMap.get(customer.id) || { count: 0, total: 0, last: null };
      return {
        id: customer.id,
        kind: 'store',
        name: customer.name || 'زائر متجر',
        email: customer.email || user?.email || null,
        phone: customer.phone || '',
        provider: customer.auth_provider || user?.app_metadata?.provider || 'هاتف',
        avatar_url: customer.avatar_url || null,
        tenant_id: customer.tenant_id,
        tenant_name: tenant.name || 'نشاط غير معروف',
        business_type: tenant.business_type || '',
        created_at: customer.created_at,
        order_count: stats.count,
        total_spent: stats.total,
        last_order_at: stats.last,
      };
    });

    const restaurantVisitors = restaurants.map((customer: any) => {
      const tenant: any = tenantMap.get(customer.tenant_id) || {};
      const stats = restaurantMap.get(customer.id) || { count: 0, total: 0, last: null };
      return {
        id: customer.id,
        kind: 'restaurant',
        name: customer.name || 'زائر مطعم',
        email: null,
        phone: customer.phone || '',
        provider: 'هاتف / PIN',
        avatar_url: null,
        tenant_id: customer.tenant_id,
        tenant_name: tenant.name || 'مطعم غير معروف',
        business_type: tenant.business_type || 'restaurant',
        created_at: customer.created_at,
        order_count: stats.count,
        total_spent: stats.total,
        last_order_at: stats.last,
      };
    });

    const visitors = [...storeVisitors, ...restaurantVisitors]
      .sort((a: any, b: any) => String(b.created_at || '').localeCompare(String(a.created_at || '')));
    return json({
      visitors,
      counts: { total: visitors.length, stores: storeVisitors.length, restaurants: restaurantVisitors.length },
    });
  } catch (error: any) {
    return json({ error: error?.message || 'تعذر تحميل حسابات الزوار' }, 500);
  }
});
