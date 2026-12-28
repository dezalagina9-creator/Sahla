import { useEffect, useMemo, useState } from 'react';
import { fmt, ACTIVITIES, mergedProfile } from '../core';
import { db } from './cloud';
import { useT } from './i18n';
import type { Ctx } from './session';

type Inv = { branch_id: string; total: number; is_return: boolean; created_at: string };
const DAYS: [number, string][] = [[1, 'النهارده'], [7, 'آخر 7 أيام'], [30, 'آخر 30 يوم']];
const startOf = (d: number) => { const x = new Date(); x.setHours(0, 0, 0, 0); x.setDate(x.getDate() - (d - 1)); return x; };

/** لوحة المؤشرات: مبيعات ومشتريات ونواقص، لفرع واحد أو كل الفروع */
export default function Dashboard({ ctx }: { ctx: Ctx }) {
  const t = useT(); const multi = ctx.branches.length > 1; const [days, setDays] = useState(7); const [br, setBr] = useState('');
  const activityProfile=useMemo(()=>mergedProfile(ctx.activities||[]),[ctx.activities]);
  const activityNames=(ctx.activities||[]).map(k=>ACTIVITIES.find(a=>a.key===k)?.ar).filter(Boolean).join(' + ')||'نشاط عام';
  const [activity,setActivity]=useState({products:0,services:0,bookings:0,bookingPending:0,storeOrders:0,storePending:0,restaurantOrders:0,restaurantPending:0,menu:0});
  const [inv, setInv] = useState<Inv[]>([]); const [pur, setPur] = useState<{ total: number; warehouse_id: string }[]>([]); const [whBr, setWhBr] = useState<Record<string, string>>({}); const [low, setLow] = useState(0); const [busy, setBusy] = useState(true);
  useEffect(() => { (async () => {
    setBusy(true); const from = startOf(days).toISOString(); const tenant=ctx.profile.tenant_id;
    const [a,b,w,l,products,services,bookings,storeOrders,restaurantOrders,menu] = await Promise.all([
      db().from('invoices').select('branch_id,total,is_return,created_at').eq('tenant_id',tenant).gte('created_at',from).limit(20000),
      db().from('purchase_orders').select('total,warehouse_id').eq('tenant_id',tenant).eq('status','received').gte('received_at',from).limit(5000),
      db().from('warehouses').select('id,branch_id').eq('tenant_id',tenant),
      db().rpc('nv_low_stock'),
      db().from('products').select('id',{count:'exact',head:true}).eq('tenant_id',tenant).eq('is_active',true),
      db().from('svc_services').select('id',{count:'exact',head:true}).eq('tenant_id',tenant).eq('is_active',true),
      db().from('svc_bookings').select('id,status,price,paid,created_at').eq('tenant_id',tenant).gte('created_at',from).limit(5000),
      db().from('store_orders').select('id,status,total,created_at').eq('tenant_id',tenant).gte('created_at',from).limit(5000),
      db().from('rest_orders').select('id,status,total,created_at').eq('tenant_id',tenant).gte('created_at',from).limit(5000),
      db().from('menu_items').select('id',{count:'exact',head:true}).eq('tenant_id',tenant).eq('is_available',true)
    ]);
    const pending=(rows:any[])=>rows.filter(x=>!['completed','cancelled','delivered','closed','done'].includes(String(x.status||'').toLowerCase())).length;
    setInv((a.data as Inv[])||[]); setPur((b.data as any[])||[]); setWhBr(Object.fromEntries((w.data||[]).map((x:any)=>[x.id,x.branch_id||'']))); setLow(Array.isArray(l.data)?l.data.length:0);
    setActivity({products:products.count||0,services:services.count||0,bookings:bookings.data?.length||0,bookingPending:pending(bookings.data||[]),storeOrders:storeOrders.data?.length||0,storePending:pending(storeOrders.data||[]),restaurantOrders:restaurantOrders.data?.length||0,restaurantPending:pending(restaurantOrders.data||[]),menu:menu.count||0});
    setBusy(false);
  })(); }, [days,ctx.profile.tenant_id]);
  const f = useMemo(() => {
    const iv = inv.filter((x) => !br || x.branch_id === br); const sales = iv.filter((x) => !x.is_return).reduce((s, x) => s + Number(x.total), 0); const ret = iv.filter((x) => x.is_return).reduce((s, x) => s + Number(x.total), 0);
    const purch = pur.filter((x) => !br || whBr[x.warehouse_id] === br).reduce((s, x) => s + Number(x.total), 0);
    const byDay = new Map<string, number>(); iv.filter((x) => !x.is_return).forEach((x) => { const k = x.created_at.slice(0, 10); byDay.set(k, (byDay.get(k) || 0) + Number(x.total)); });
    const per = ctx.branches.map((b) => ({ name: b.name, sales: inv.filter((x) => x.branch_id === b.id && !x.is_return).reduce((s, x) => s + Number(x.total), 0), n: inv.filter((x) => x.branch_id === b.id && !x.is_return).length }));
    return { sales, ret, purch, count: iv.filter((x) => !x.is_return).length, byDay: [...byDay.entries()].sort(), per };
  }, [inv, pur, br, whBr]);
  const max = Math.max(1, ...f.byDay.map((d) => d[1]));
  const tile = (label: string, val: string, warn = false) => <div className="card" style={{ flex: '1 1 150px', minWidth: 0 }}><small>{label}</small><div style={{ fontSize: 22, fontWeight: 700, color: warn ? '#b3261e' : undefined }}>{val}</div></div>;
  return (<div className="pos"><h3>{t('لوحة المؤشرات')}</h3>
    <div className="row">{DAYS.map(([d, n]) => <button key={d} className={days === d ? 'on' : ''} onClick={() => setDays(d)}>{t(n)}</button>)}
      {multi && <select value={br} onChange={(e) => setBr(e.target.value)}><option value="">{t('كل الفروع')}</option>{ctx.branches.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}</select>}
      <button type="button" onClick={()=>window.print()}>طباعة لوحة النشاط</button></div>
    <div className="card"><div className="row"><b>لوحة نشاط: {activityNames}</b><small>{activityProfile.template}</small></div>
      <div className="row" style={{alignItems:'stretch'}}>
        {activityProfile.template==='resto'?<>{tile('أصناف المنيو المتاحة',String(activity.menu))}{tile('طلبات المطعم',String(activity.restaurantOrders))}{tile('طلبات قيد المتابعة',String(activity.restaurantPending),activity.restaurantPending>0)}</>
        :activityProfile.needs.booking?<>{tile('الخدمات النشطة',String(activity.services))}{tile('الحجوزات خلال الفترة',String(activity.bookings))}{tile('حجوزات قيد المتابعة',String(activity.bookingPending),activity.bookingPending>0)}</>
        :<>{tile('الأصناف النشطة',String(activity.products))}{tile('الخدمات النشطة',String(activity.services))}{tile('طلبات المتجر',String(activity.storeOrders))}{tile('طلبات قيد المتابعة',String(activity.storePending),activity.storePending>0)}</>}
      </div>
      {activityProfile.categories.length>0&&<div style={{marginTop:8}}><b>تصنيفات النشاط</b><div className="row">{activityProfile.categories.slice(0,10).map(x=><span className="pill" key={x}>{x}</span>)}</div></div>}
      {activityProfile.services.length>0&&<div style={{marginTop:8}}><b>الخدمات المعرفة</b><div className="row">{activityProfile.services.slice(0,6).map(x=><span className="pill" key={x.name}>{x.name}</span>)}</div></div>}
      {activityProfile.tips.length>0&&<div style={{marginTop:8}}><b>إرشادات تشغيل النشاط</b><ul>{activityProfile.tips.slice(0,3).map((x,i)=><li key={i}>{x}</li>)}</ul></div>}
    </div>
    {busy ? <div>{t('جاري التحميل…')}</div> : <>
      <div className="row" style={{ alignItems: 'stretch' }}>{tile(t('المبيعات'), fmt(f.sales, ctx.currency))}{tile(t('عدد الفواتير'), String(f.count))}{tile(t('المرتجعات'), fmt(f.ret, ctx.currency))}{tile(t('المشتريات'), fmt(f.purch, ctx.currency))}{tile(t('نواقص'), String(low), low > 0)}</div>
      <div className="card"><b>{t('المبيعات يوم بيوم')}</b>{f.byDay.length === 0 ? <div><small>{t('لا توجد مبيعات في الفترة.')}</small></div> : <div style={{ display: 'flex', alignItems: 'flex-end', gap: 4, height: 120, marginTop: 8 }}>{f.byDay.map(([d, v]) => <div key={d} title={`${d}: ${fmt(v, ctx.currency)}`} style={{ flex: 1, minWidth: 6, height: `${Math.max(4, (v / max) * 100)}%`, background: 'var(--brand, #124f5f)', borderRadius: '4px 4px 0 0' }} />)}</div>}</div>
      {multi && !br && <div className="card"><b>{t('مقارنة الفروع')}</b><table><thead><tr><th>{t('الفرع')}</th><th>{t('الفواتير')}</th><th>{t('المبيعات')}</th></tr></thead><tbody>{[...f.per].sort((a, b) => b.sales - a.sales).map((r) => <tr key={r.name}><td>{r.name}</td><td>{r.n}</td><td>{fmt(r.sales, ctx.currency)}</td></tr>)}</tbody></table></div>}</>}
  </div>);
}
