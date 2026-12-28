import { useEffect, useState } from 'react';
import { db } from './cloud';
import { fmt, can } from '../core';
import type { Ctx } from './session';
type Row = Record<string, any>;
const day = (d: Date) => d.toISOString().slice(0, 10);
export default function Reports({ ctx, allowed }: { ctx: Ctx; allowed: string[] }) {
  const isAll = can(ctx.profile.role, 'reports_all') && ctx.hasBranches;
  const [from, setFrom] = useState(day(new Date(Date.now() - 6 * 864e5))); const [to, setTo] = useState(day(new Date()));
  const [tab, setTab] = useState<'sales' | 'damage' | 'destroy' | 'stock' | 'returns' | 'shifts' | 'store'>('sales'); const [rows, setRows] = useState<Row[]>([]); const [storeSummary, setStoreSummary] = useState<Row | null>(null); const [pendingReviews, setPendingReviews] = useState<Row[]>([]); const [err, setErr] = useState(''); const [busy, setBusy] = useState(false);
  const range = { p_from: from + 'T00:00:00', p_to: day(new Date(new Date(to).getTime() + 864e5)) + 'T00:00:00' };
  const names: Record<string, [string, Record<string, any>?]> = { sales: ['cx_sales_report', range], damage: ['cx_damage_report', range], destroy: ['cx_destroy_report', range], stock: ['cx_stock_report'], returns: ['cx_returns_report', range], shifts: ['cx_shifts_report', range] };
  const load = async () => { setBusy(true); setErr(''); if (tab === 'store') { const [{ data, error }, reviews] = await Promise.all([db().rpc('store_analytics_summary', { p_from: range.p_from, p_to: range.p_to }), db().rpc('store_pending_reviews')]); if (error) setErr(error.message); setStoreSummary((data || null) as Row | null); setPendingReviews((reviews.data || []) as Row[]); setRows([]); setBusy(false); return; } const [fn, args] = names[tab]; const { data, error } = await db().rpc(fn, args || {}); if (error) setErr(error.message); setRows(data || []); setBusy(false); };
  useEffect(() => { load(); }, [tab, from, to]);
  const money = (v: any) => fmt(Number(v || 0), ctx.currency);
  const sum = (k: string) => rows.reduce((s, r) => s + Number(r[k] || 0), 0);
  const csv = () => { if (!rows.length) return; const h = Object.keys(rows[0]); const body = [h.join(','), ...rows.map((r) => h.map((k) => JSON.stringify(r[k] ?? '')).join(','))].join('\n'); const a = document.createElement('a'); a.href = URL.createObjectURL(new Blob(['\ufeff' + body], { type: 'text/csv' })); a.download = `${tab}-${from}-${to}.csv`; a.click(); };
  return (<div className="pos"><h3>{isAll ? 'لوحة المدير المالي العام — كل الفروع' : 'تقارير الفرع'}</h3>
    <div className="row">{([['sales', 'المبيعات', 'rep_sales'], ['returns', 'المرتجعات', 'rep_returns'], ['damage', 'الهالك', 'rep_damage'], ['destroy', 'الإعدام', 'rep_damage'], ['stock', 'المخزون', 'rep_stock'], ['shifts', 'الورديات', 'rep_shifts'], ['store', 'إحصائيات المتجر', 'rep_sales']] as const).filter((t) => allowed.includes(t[2])).map(([k, n]) => [k, n] as const).map(([k, n]) => <button key={k} className={tab === k ? 'on' : ''} onClick={() => setTab(k)}>{n}</button>)}</div>
    {tab !== 'stock' && <div className="row"><label>من <input type="date" value={from} onChange={(e) => setFrom(e.target.value)} /></label><label>إلى <input type="date" value={to} onChange={(e) => setTo(e.target.value)} /></label></div>}
    {err && <div className="msg">{err}</div>}{busy && <div>جاري التحميل…</div>}
    {tab === 'store' && <><h4>أداء المتجر العام</h4><div className="card"><h4>مراجعات العملاء الموثقة - بانتظار المراجعة</h4>{pendingReviews.length ? pendingReviews.map((r) => <div className="tile" key={r.id}><b>{r.customer_name || 'عميل'} · {r.rating} ★ · طلب #{r.order_no}</b>{r.branch_name&&<span className="chip">{r.branch_name}</span>}{r.body && <p>{r.body}</p>}<div className="row"><button className="pay" onClick={async () => { const { error } = await db().rpc('store_manage_review', { p_review: r.id, p_status: 'published', p_reply: null }); if (error) setErr(error.message); else load(); }}>نشر التقييم</button><button className="danger" onClick={async () => { const { error } = await db().rpc('store_manage_review', { p_review: r.id, p_status: 'rejected', p_reply: null }); if (error) setErr(error.message); else load(); }}>رفض</button></div></div>) : <small>لا توجد مراجعات معلقة، أو أن صلاحية المراجعة غير متاحة لهذا الدور.</small>}</div>{storeSummary ? <>
      <div className="grid">
        <div className="card"><small>زيارات المتجر</small><h3>{storeSummary.visits || 0}</h3></div>
        <div className="card"><small>زوار فريدون</small><h3>{storeSummary.unique_visitors || 0}</h3></div>
        <div className="card"><small>جلسات التصفح</small><h3>{storeSummary.sessions || 0}</h3></div>
        <div className="card"><small>زوار متكررون</small><h3>{storeSummary.returning_visitors || 0}</h3></div>
        <div className="card"><small>مشاهدات المنتجات</small><h3>{storeSummary.product_views || 0}</h3></div>
        <div className="card"><small>نقرات المنتجات</small><h3>{storeSummary.product_clicks || 0}</h3></div>
        <div className="card"><small>نقرات التواصل</small><h3>{storeSummary.contact_clicks || 0}</h3></div>
        <div className="card"><small>إضافات للسلة</small><h3>{storeSummary.add_to_cart || 0}</h3></div>
        <div className="card"><small>بدء إتمام الشراء</small><h3>{storeSummary.checkout_started || 0}</h3></div>
        <div className="card"><small>الطلبات</small><h3>{storeSummary.orders || 0}</h3></div>
        <div className="card"><small>طلبات مدفوعة</small><h3>{storeSummary.paid_orders || 0}</h3></div>
        <div className="card"><small>عملاء متكررون</small><h3>{storeSummary.repeat_customers || 0}</h3></div>
        <div className="card"><small>إجمالي المبيعات المدفوعة</small><h3>{money(storeSummary.revenue)}</h3></div>
        <div className="card"><small>متوسط قيمة الطلب المدفوع</small><h3>{money(storeSummary.average_order_value)}</h3></div>
        <div className="card"><small>معدل التحويل من الزوار</small><h3>{Number(storeSummary.conversion_rate || 0).toFixed(2)}%</h3></div>
        <div className="card"><small>تحويل إتمام الشراء</small><h3>{Number(storeSummary.checkout_conversion_rate || 0).toFixed(2)}%</h3></div>
        <div className="card"><small>تحويل السلة إلى شراء</small><h3>{Number(storeSummary.cart_conversion_rate || 0).toFixed(2)}%</h3></div>
      </div>
      <div className="grid">
        <div className="card"><h4>أكثر المنتجات مبيعاً</h4><table><thead><tr><th>المنتج</th><th>الكمية</th><th>المبيعات</th></tr></thead><tbody>{(storeSummary.top_products || []).map((p: Row, i: number) => <tr key={i}><td>{p.product_name}</td><td>{p.qty}</td><td>{money(p.revenue)}</td></tr>)}</tbody></table>{!(storeSummary.top_products || []).length && <small>لا توجد مبيعات مدفوعة في الفترة.</small>}</div>
        <div className="card"><h4>أكثر المنتجات مشاهدة</h4><table><thead><tr><th>معرّف المنتج</th><th>المشاهدات</th></tr></thead><tbody>{(storeSummary.top_viewed_products || []).map((p: Row, i: number) => <tr key={i}><td dir="ltr">{p.product_ref}</td><td>{p.views}</td></tr>)}</tbody></table></div>
      </div>
      <div className="grid">
        <div className="card"><h4>مصادر الزيارات</h4><table><thead><tr><th>المصدر</th><th>الزيارات</th></tr></thead><tbody>{(storeSummary.sources || []).map((p: Row, i: number) => <tr key={i}><td>{p.source}</td><td>{p.visits}</td></tr>)}</tbody></table></div>
        <div className="card"><h4>الأجهزة</h4><table><thead><tr><th>نوع الجهاز</th><th>الزيارات</th></tr></thead><tbody>{(storeSummary.devices || []).map((p: Row, i: number) => <tr key={i}><td>{p.device}</td><td>{p.visits}</td></tr>)}</tbody></table></div>
        <div className="card"><h4>الحملات التسويقية</h4><table><thead><tr><th>الحملة</th><th>الزيارات</th></tr></thead><tbody>{(storeSummary.campaigns || []).map((p: Row, i: number) => <tr key={i}><td>{p.campaign}</td><td>{p.visits}</td></tr>)}</tbody></table></div>
      </div>
      <div className="card"><h4>مقارنة الفروع</h4><table><thead><tr><th>الفرع</th><th>الطلبات</th><th>المدفوعة</th><th>المبيعات</th></tr></thead><tbody>{(storeSummary.branches || []).map((p: Row, i: number) => <tr key={i}><td>{p.branch_name}</td><td>{p.orders}</td><td>{p.paid_orders}</td><td>{money(p.revenue)}</td></tr>)}</tbody></table></div>
    </> : <div className="card">لا توجد بيانات متاحة أو لا تملك صلاحية عرض إحصائيات المتجر.</div>}</>}{tab === 'sales' && <><div className="card total">المبيعات {money(sum('sales'))} — المرتجعات {money(sum('returns'))}</div><table><thead><tr><th>الفرع</th><th>الفواتير</th><th>المبيعات</th><th>المرتجع</th><th>الخصم</th><th>الضريبة</th></tr></thead><tbody>{rows.map((r) => <tr key={r.branch_id}><td>{r.branch_name}</td><td>{r.invoices}</td><td>{money(r.sales)}</td><td>{money(r.returns)}</td><td>{money(r.discount)}</td><td>{money(r.tax)}</td></tr>)}</tbody></table></>}
    {tab === 'returns' && <table><thead><tr><th>الفرع</th><th>العدد</th><th>الإجمالي</th></tr></thead><tbody>{rows.map((r) => <tr key={r.branch_id}><td>{r.branch_name}</td><td>{r.returns_count}</td><td>{money(r.returns_total)}</td></tr>)}</tbody></table>}
    {tab === 'damage' && <table><thead><tr><th>المخزن</th><th>الصنف</th><th>الكمية</th></tr></thead><tbody>{rows.map((r, i) => <tr key={i}><td>{r.warehouse_name}</td><td>{r.product_name}</td><td>{r.qty}</td></tr>)}</tbody></table>}
    {tab === 'destroy' && <table><thead><tr><th>المخزن</th><th>الصنف</th><th>الكمية المعدومة</th></tr></thead><tbody>{rows.map((r, i) => <tr key={i}><td>{r.warehouse_name}</td><td>{r.product_name}</td><td>{r.qty}</td></tr>)}</tbody></table>}
    {tab === 'stock' && <table><thead><tr><th>المخزن</th><th>الصنف</th><th>الرصيد</th></tr></thead><tbody>{rows.map((r, i) => <tr key={i}><td>{r.warehouse_name}</td><td>{r.product_name}</td><td>{r.qty}</td></tr>)}</tbody></table>}
    {tab === 'shifts' && <table><thead><tr><th>الفرع</th><th>فتح</th><th>متوقع</th><th>معدود</th><th>الفرق</th></tr></thead><tbody>{rows.map((r, i) => <tr key={i}><td>{r.branch_name}</td><td>{new Date(r.opened_at).toLocaleString('ar-EG')}</td><td>{r.expected_cash == null ? '—' : money(r.expected_cash)}</td><td>{r.counted_cash == null ? '—' : money(r.counted_cash)}</td><td>{r.variance == null ? '—' : money(r.variance)}</td></tr>)}</tbody></table>}
    {tab !== 'store' && !busy && !rows.length && !err && <div>مفيش بيانات في الفترة دي.</div>}
    {tab !== 'store' && <button onClick={csv}>تصدير Excel (CSV)</button>}</div>);
}
