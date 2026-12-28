import { useEffect, useMemo, useState } from 'react';
import { db } from './cloud';
import './platform-dashboard.css';

type MetricResult = { count: number | null; error: { message?: string } | null };
type RecentTenant = { id: string; name: string; business_type: string; created_at: string; is_active: boolean; sub_status: string | null };

const ranges = [{ days: 7, label: 'آخر 7 أيام' }, { days: 30, label: 'آخر 30 يوم' }, { days: 90, label: 'آخر 90 يوم' }];
const dateText = (value?: string | null) => value ? new Date(value).toLocaleDateString('ar-EG', { day: 'numeric', month: 'short', year: 'numeric' }) : '—';
const numberText = (value: number) => new Intl.NumberFormat('ar-EG').format(value);

export default function PlatformDashboard() {
  const [days, setDays] = useState(30);
  const [busy, setBusy] = useState(true);
  const [updatedAt, setUpdatedAt] = useState('');
  const [metrics, setMetrics] = useState<Record<string, number | null>>({});
  const [recent, setRecent] = useState<RecentTenant[]>([]);
  const [dailyEvents, setDailyEvents] = useState<{ day: string; count: number }[]>([]);
  const [errors, setErrors] = useState<string[]>([]);

  const load = async () => {
    setBusy(true);
    const from = new Date(Date.now() - days * 86400000).toISOString();
    const count = (table: string, column = 'id') => db().from(table).select(column, { count: 'exact', head: true });
    const results = await Promise.all([
      count('tenants'),
      db().from('tenants').select('id', { count: 'exact', head: true }).eq('is_active', true).neq('sub_status', 'expired'),
      db().from('tenants').select('id', { count: 'exact', head: true }).eq('sub_status', 'trial'),
      db().from('tenants').select('id', { count: 'exact', head: true }).eq('sub_status', 'expired'),
      count('profiles'),
      db().from('profiles').select('user_id', { count: 'exact', head: true }).eq('is_active', true),
      count('store_customers'),
      count('rest_customers'),
      count('svc_clients'),
      db().from('store_orders').select('id', { count: 'exact', head: true }).gte('created_at', from),
      db().from('rest_orders').select('id', { count: 'exact', head: true }).gte('created_at', from),
      db().from('svc_bookings').select('id', { count: 'exact', head: true }).gte('created_at', from),
      db().from('store_events').select('id', { count: 'exact', head: true }).gte('created_at', from),
      db().from('payment_requests').select('id', { count: 'exact', head: true }).eq('status', 'pending'),
      db().from('tenants').select('id,name,business_type,created_at,is_active,sub_status').order('created_at', { ascending: false }).limit(6),
      db().from('store_events').select('created_at').gte('created_at', new Date(Date.now() - 7 * 86400000).toISOString()).limit(10000),
    ]);
    const keys = ['businesses', 'activeBusinesses', 'trialBusinesses', 'expiredBusinesses', 'users', 'activeUsers', 'storeCustomers', 'restaurantCustomers', 'serviceCustomers', 'storeOrders', 'restaurantOrders', 'serviceBookings', 'storeEvents', 'pendingPayments'];
    const failures: string[] = [];
    const next: Record<string, number | null> = {};
    results.slice(0, 14).forEach((r: any, i) => {
      next[keys[i]] = r.count ?? null;
      if (r.error) failures.push(keys[i] + ': ' + r.error.message);
    });
    const latest: any = results[14];
    if (latest.error) failures.push('recent_businesses: ' + latest.error.message);
    else setRecent((latest.data || []) as RecentTenant[]);
    const eventRows: any = results[15];
    if (eventRows.error) failures.push('event_chart: ' + eventRows.error.message);
    const buckets = new Map<string, number>();
    (eventRows.data || []).forEach((row: any) => {
      const key = String(row.created_at || '').slice(0, 10);
      if (key) buckets.set(key, (buckets.get(key) || 0) + 1);
    });
    const daysList = Array.from({ length: 7 }, (_, i) => {
      const d = new Date(); d.setHours(0, 0, 0, 0); d.setDate(d.getDate() - (6 - i));
      const key = d.toISOString().slice(0, 10);
      return { day: d.toLocaleDateString('ar-EG', { weekday: 'short' }), count: buckets.get(key) || 0 };
    });
    setDailyEvents(daysList);
    setMetrics(next);
    setErrors(failures);
    setUpdatedAt(new Date().toISOString());
    setBusy(false);
  };

  useEffect(() => { void load(); }, [days]);
  const totalCustomerRecords = (metrics.storeCustomers || 0) + (metrics.restaurantCustomers || 0) + (metrics.serviceCustomers || 0);
  const totalOrders = (metrics.storeOrders || 0) + (metrics.restaurantOrders || 0) + (metrics.serviceBookings || 0);
  const maxEvents = Math.max(1, ...dailyEvents.map(x => x.count));
  const cards = [
    { key: 'businesses', label: 'إجمالي الأنشطة', note: 'حسابات أصحاب الأنشطة', icon: '▦' },
    { key: 'activeBusinesses', label: 'أنشطة نشطة', note: 'نشطة وغير منتهية', icon: '✓' },
    { key: 'users', label: 'مستخدمو المنصة', note: 'حسابات فريق الأنشطة', icon: '♙' },
    { key: 'activeUsers', label: 'مستخدمون نشطون', note: 'حسابات مفعّلة', icon: '●' },
  ];
  const subCards = [
    { label: 'تجارب مجانية', value: metrics.trialBusinesses },
    { label: 'اشتراكات منتهية', value: metrics.expiredBusinesses },
    { label: 'سجلات العملاء والزوار', value: totalCustomerRecords },
    { label: 'طلبات دفع معلقة', value: metrics.pendingPayments },
  ];
  const recentRows = useMemo(() => recent, [recent]);

  return <div className="pos platform-dashboard">
    <header className="platform-head">
      <div><span className="platform-kicker">SAHLA · PLATFORM CONTROL</span><h2>لوحة تحكم المنصة</h2><p>نظرة تشغيلية على الأنشطة والمستخدمين وحركة العملاء.</p></div>
      <button type="button" className="platform-refresh" onClick={() => void load()} disabled={busy}>{busy ? 'جاري التحديث…' : '↻ تحديث البيانات'}</button>
    </header>
    <div className="platform-toolbar"><div className="platform-ranges">{ranges.map(x => <button key={x.days} type="button" className={days === x.days ? 'selected' : ''} onClick={() => setDays(x.days)}>{x.label}</button>)}</div><small>آخر تحديث: {dateText(updatedAt)}</small></div>
    {errors.length > 0 && <div className="platform-warning"><b>بعض المؤشرات لم يتم تحميلها</b><small>{errors.join(' · ')}</small></div>}
    <section className="platform-metric-grid">
      {cards.map(card => <article className="platform-metric" key={card.key}><div className="platform-metric-top"><span>{card.label}</span><i>{card.icon}</i></div><strong>{busy ? '—' : metrics[card.key] == null ? '—' : numberText(metrics[card.key]!)}</strong><small>{card.note}</small></article>)}
    </section>
    <section className="platform-secondary-grid">
      {subCards.map(card => <article className="platform-mini" key={card.label}><small>{card.label}</small><b>{busy ? '—' : card.value == null ? '—' : numberText(card.value)}</b></article>)}
    </section>
    <section className="platform-panels">
      <article className="platform-panel platform-chart">
        <div className="platform-panel-title"><div><h3>تفاعل الزوار مع المتاجر</h3><p>عدد أحداث التصفح المسجلة خلال آخر 7 أيام، وليس عدد الأشخاص الفريدين.</p></div><span>7 أيام</span></div>
        {busy ? <div className="platform-empty">جاري تحميل المؤشرات…</div> : <div className="platform-bars">{dailyEvents.map((x, i) => <div className="platform-bar-col" key={i}><b>{numberText(x.count)}</b><div className="platform-bar-track"><i style={{ height: (x.count / maxEvents * 100) + '%' }} /></div><small>{x.day}</small></div>)}</div>}
      </article>
      <article className="platform-panel platform-order-panel">
        <div className="platform-panel-title"><div><h3>حركة الطلبات</h3><p>حسب الفترة المختارة</p></div><span>{ranges.find(x => x.days === days)?.label}</span></div>
        <strong>{busy ? '—' : numberText(totalOrders)}</strong>
        <div className="platform-order-breakdown"><span>طلبات المتاجر <b>{busy ? '—' : numberText(metrics.storeOrders || 0)}</b></span><span>طلبات المطاعم <b>{busy ? '—' : numberText(metrics.restaurantOrders || 0)}</b></span><span>حجوزات الخدمات <b>{busy ? '—' : numberText(metrics.serviceBookings || 0)}</b></span></div>
      </article>
    </section>
    <section className="platform-panel platform-recent">
      <div className="platform-panel-title"><div><h3>أحدث الأنشطة المسجلة</h3><p>آخر حسابات الأنشطة التي تم إنشاؤها في Sahla.</p></div><span>{numberText(recentRows.length)} من أحدث الحسابات</span></div>
      {busy ? <div className="platform-empty">جاري تحميل الحسابات…</div> : recentRows.length ? <div className="platform-recent-list">{recentRows.map(t => <div className="platform-recent-row" key={t.id}><div><b>{t.name}</b><small>{t.business_type || 'نوع النشاط غير محدد'} · {dateText(t.created_at)}</small></div><span className={t.is_active && t.sub_status !== 'expired' ? 'is-active' : 'is-inactive'}>{!t.is_active ? 'موقوف' : t.sub_status === 'expired' ? 'منتهي' : t.sub_status === 'trial' ? 'تجربة' : 'نشط'}</span></div>)}</div> : <div className="platform-empty">لا توجد حسابات أنشطة مسجلة حتى الآن.</div>}
    </section>
    <footer className="platform-footnote">ملاحظة: سجلات العملاء قد تتكرر بين أنشطة مختلفة، ومؤشرات الطلبات تجمع طلبات المتاجر والمطاعم وحجوزات الخدمات. لا يتم جمعها مع إجمالي مبيعات الفواتير لتجنب احتساب العملية مرتين.</footer>
  </div>;
}
