import { useEffect, useState } from 'react';
import { db } from './cloud';
import type { Ctx } from './session';
import Qr from './Qr';
import { GI } from './icons';

interface Sum { visits: number; unique_visitors: number; product_views: number; add_to_cart: number; checkout_started: number; orders: number; paid_orders: number; revenue: number; average_order_value: number; conversion_rate: number; repeat_customers: number; contact_clicks: number; top_products: { product_name: string; qty: number; revenue: number }[]; sources: { source: string; visits: number }[] }
const RANGES: [string, number][] = [['اليوم', 1], ['7 أيام', 7], ['30 يوم', 30]];
const n = (v: number | undefined) => Number(v || 0).toLocaleString('ar-EG');
const egp = (v: number | undefined) => new Intl.NumberFormat('ar-EG', { style: 'currency', currency: 'EGP', maximumFractionDigits: 0 }).format(Number(v || 0) / 100);
/** لوحة تحكم المتجر: أرقام الزيارات والطلبات، رابط المتجر وQR، واختصارات لكل ما يخص المتجر */
export default function StoreDashboard({ ctx, allowed, onGo }: { ctx: Ctx; allowed: string[]; onGo: (tab: string) => void }) {
  const [days, setDays] = useState(30); const [s, setS] = useState<Sum | null>(null); const [err, setErr] = useState(''); const [busy, setBusy] = useState(true); const [copied, setCopied] = useState(false);
  const url = `${location.origin}${location.pathname.replace(/index\.html$/, '')}?store=${ctx.profile.tenant_id}`;
  useEffect(() => {
    let live = true; setBusy(true); setErr('');
    const to = new Date(Date.now() + 60_000); const from = new Date(Date.now() - days * 86400_000);
    Promise.resolve(db().rpc('store_analytics_summary', { p_from: from.toISOString(), p_to: to.toISOString() })).then(({ data, error }) => { if (!live) return; setBusy(false); if (error) { setErr('تعذّر تحميل أرقام المتجر. اتأكد من الإنترنت أو من صلاحيتك.'); setS(null); } else setS(data as Sum); });
    return () => { live = false; };
  }, [days]);
  const copy = async () => { try { await navigator.clipboard.writeText(url); setCopied(true); setTimeout(() => setCopied(false), 1800); } catch { window.prompt('انسخ الرابط', url); } };
  const share = () => { const t = `تسوّق من متجرنا: ${url}`; window.open(`https://wa.me/?text=${encodeURIComponent(t)}`, '_blank', 'noopener'); };
  const go: [string, string, string][] = ([['store_orders', 'الطلبات', 'bag'], ['products', 'المنتجات والتصنيفات', 'package'], ['store_designer', 'تصميم المتجر', 'store'], ['public_profile', 'بيانات النشاط ومواعيده', 'pin'], ['pay_settings', 'الدفع', 'bank'], ['customer_messages', 'رسائل العملاء', 'phone']] as [string, string, string][]).filter((x) => allowed.includes(x[0]));
  const funnel = s ? [['زيارات', s.visits], ['مشاهدة منتج', s.product_views], ['إضافة للسلة', s.add_to_cart], ['بدء الدفع', s.checkout_started], ['طلبات', s.orders]] as [string, number][] : [];
  const top = Math.max(1, ...funnel.map((f) => f[1]));
  return (<div className="sdash">
    <div className="card sdash-link"><div className="sdash-qr"><Qr text={url} size={104} /></div><div className="sdash-linkb"><h3>رابط متجرك</h3><p>أي حد يفتحه يدخل متجرك على طول ويشوف المنتجات.</p><code dir="ltr">{url}</code>
      <div className="row"><button type="button" className="pay" onClick={copy}>{copied ? 'اتنسخ ✓' : 'انسخ الرابط'}</button><button type="button" onClick={share}>ابعته واتساب</button><a className="btnlink" href={url} target="_blank" rel="noreferrer">افتح المتجر</a></div></div></div>
    <div className="row sdash-range">{RANGES.map(([l, d]) => <button key={d} type="button" className={days === d ? 'on' : ''} onClick={() => setDays(d)}>{l}</button>)}</div>
    {err && <div className="msg">{err}</div>}
    {busy && !s ? <div className="skel"><i /><i /><i /></div> : s && (<>
      <div className="sdash-kpis">
        <div><small>الزوار</small><b>{n(s.unique_visitors)}</b></div>
        <div><small>الطلبات</small><b>{n(s.orders)}</b></div>
        <div><small>المبيعات</small><b>{egp(s.revenue)}</b></div>
        <div><small>متوسط الطلب</small><b>{egp(s.average_order_value)}</b></div>
        <div><small>نسبة الشراء</small><b>{n(s.conversion_rate)}٪</b></div>
        <div><small>عملاء متكررين</small><b>{n(s.repeat_customers)}</b></div>
      </div>
      <div className="card"><h3>من الزيارة للطلب</h3><div className="sdash-fun">{funnel.map(([l, v]) => <div key={l}><span>{l}</span><i style={{ width: `${Math.max(4, (v / top) * 100)}%` }} /><b>{n(v)}</b></div>)}</div></div>
      <div className="card"><h3>الأكثر مبيعاً</h3>{s.top_products?.length ? s.top_products.slice(0, 6).map((p) => <div className="sdash-row" key={p.product_name}><span>{p.product_name}</span><small>{n(p.qty)} وحدة</small><b>{egp(p.revenue)}</b></div>) : <p>لسه مفيش مبيعات من المتجر في المدة دي.</p>}</div>
      {s.sources?.length > 0 && <div className="card"><h3>الزوار جايين منين</h3>{s.sources.slice(0, 5).map((x) => <div className="sdash-row" key={x.source || 'direct'}><span>{x.source || 'مباشر'}</span><b>{n(x.visits)}</b></div>)}</div>}</>)}
    {go.length > 0 && <div className="card"><h3>إدارة المتجر</h3><div className="sdash-go">{go.map(([k, l, ic]) => <button key={k} type="button" onClick={() => onGo(k)}><GI k={ic as any} size={22} duo /><span>{l}</span></button>)}</div></div>}
  </div>);
}
