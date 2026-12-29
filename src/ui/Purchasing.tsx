import { useEffect, useMemo, useState } from 'react';
import { fmt, toMinor } from '../core';
import { db } from './cloud';
import { useT, useLang } from './i18n';
import { downloadCsv } from './report';
import type { Ctx } from './session';
import PurchaseReturns from './PurchaseReturns';

type Low = { product_id: string; name: string; unit: string | null; reorder_level: number; qty: number };
type Line = { product_id: string; name: string; qty: string; cost: string };
type Po = { id: string; status: string; pay_kind: string; total: number; created_at: string; supplier_id: string | null; warehouse_id: string };

/** المشتريات: النواقص (حد التنبيه) → أمر شراء → استلام يزوّد المخزن ويسجّل دين المورد لو آجل */
export default function Purchasing({ ctx }: { ctx: Ctx }) {
  const t = useT(); const lang = useLang(); const tid = ctx.profile.tenant_id!;
  const [low, setLow] = useState<Low[]>([]); const [sup, setSup] = useState<{ id: string; name: string }[]>([]); const [whs, setWhs] = useState<{ id: string; name: string; kind: string; branch_id:string|null }[]>([]); const [allWhs,setAllWhs]=useState<{id:string;name:string;kind:string;branch_id:string|null}[]>([]); const [stockBranchId,setStockBranchId]=useState(ctx.profile.branch_ids?.[0]||ctx.branches[0]?.id||'');
  const [pos, setPos] = useState<Po[]>([]); const [lines, setLines] = useState<Line[]>([]); const [supplier, setSupplier] = useState(''); const [wh, setWh] = useState(ctx.warehouseId || '');
  const [pay, setPay] = useState<'cash' | 'bank' | 'credit'>('cash'); const [msg, setMsg] = useState(''); const [busy, setBusy] = useState(false); const [q, setQ] = useState(''); const [found, setFound] = useState<any[]>([]);
  const [costs, setCosts] = useState<Record<string, number>>({});
  const [requestKey, setRequestKey] = useState(() => crypto.randomUUID());

  const load = async () => {
    const [l, s, w, p, pr] = await Promise.all([db().rpc('nv_low_stock',{p_branch_id:stockBranchId||null}), db().from('suppliers').select('id,name').eq('tenant_id',tid).order('name').limit(500), db().from('warehouses').select('id,name,kind,branch_id').eq('tenant_id',tid).order('name'),
      db().from('purchase_orders').select('id,status,pay_kind,total,created_at,supplier_id,warehouse_id').eq('tenant_id',tid).order('created_at', { ascending: false }).limit(100), db().from('products').select('id,cost').eq('tenant_id',tid).limit(2000)]);
    const all=(w.data||[]) as {id:string;name:string;kind:string;branch_id:string|null}[];setAllWhs(all);const wl=all.filter(x=>x.kind==='branch'&&x.branch_id===stockBranchId);setWhs(wl);if(!wl.some(x=>x.id===wh))setWh(wl[0]?.id||'');
    setLow((l.data as Low[]) || []); setSup(s.data || []);setPos(((p.data as Po[])||[]).filter(po=>all.find(x=>x.id===po.warehouse_id)?.branch_id===stockBranchId));
    setCosts(Object.fromEntries((pr.data || []).map((r: any) => [r.id, Number(r.cost) || 0])));
  };
  useEffect(() => { load(); }, [stockBranchId,tid]);
  useEffect(() => { if (q.trim().length < 2) { setFound([]); return; } const id = setTimeout(async () => { const { data } = await db().from('products').select('id,name,cost,unit').eq('tenant_id',tid).ilike('name', `%${q.trim().replace(/[%_]/g, '')}%`).limit(8); setFound(data || []); }, 250); return () => clearTimeout(id); }, [q,tid]);

  const add = (id: string, name: string, qty: number, cost: number) => setLines((ls) => ls.some((x) => x.product_id === id) ? ls : [...ls, { product_id: id, name, qty: String(qty), cost: cost ? (cost / 100).toFixed(2) : '' }]);
  const addAllLow = () => low.forEach((r) => add(r.product_id, r.name, Math.max(1, Math.ceil(r.reorder_level * 2 - r.qty)), costs[r.product_id] || 0));
  const total = lines.reduce((s, l) => s + (Number(l.qty) || 0) * toMinor(l.cost || 0), 0);

  const save = async (receive: boolean) => {
    if (!lines.length || !wh || !whs.some(w=>w.id===wh&&w.branch_id===stockBranchId)) return setMsg(t('اختار مخزن الفرع الصحيح وأضف أصنافاً'));
    if (lines.some((l) => !(Number(l.qty) > 0) || !Number.isFinite(Number(l.qty)) || Number(l.qty)>1000000000)) return setMsg(t('راجع الكميات: لازم تكون أرقامًا أكبر من صفر'));
    if (lines.some((l) => !Number.isFinite(Number(l.cost)) || Number(l.cost)<0)) return setMsg(t('راجع تكلفة الشراء لكل صنف'));
    if (pay === 'credit' && !supplier) return setMsg(t('الشراء الآجل لازم يتحدد له مورد'));
    setBusy(true);
    const { data, error } = await db().rpc('nv_create_purchase_order', {
      p_supplier: supplier || null,
      p_warehouse: wh,
      p_pay_kind: pay,
      p_lines: lines.map((l) => ({ product_id: l.product_id, qty: Number(l.qty), unit_cost: toMinor(l.cost || 0) })),
      p_receive: receive,
      p_request_key: requestKey
    });
    setBusy(false);
    if (error) return setMsg(error.message);
    const result = data as any;
    setRequestKey(crypto.randomUUID());
    setLines([]);
    setMsg(result?.duplicate ? t('أمر الشراء ده اتسجل بالفعل.') : receive ? t('تم استلام أمر الشراء وترحيله للمخزون والمحاسبة.') : t('اتحفظ أمر الشراء كمسودة.'));
    await load();
  };
  const receive = async (id: string) => { setBusy(true); const { error } = await db().rpc('nv_receive_po', { p_po: id }); setBusy(false); setMsg(error ? error.message : t('تم الاستلام وزاد رصيد المخزن.')); load(); };
  const cancel = async (id: string) => { setBusy(true); const {error}=await db().rpc('nv_cancel_purchase_order',{p_po:id}); setBusy(false); setMsg(error?error.message:t('تم إلغاء أمر الشراء المسودة.')); await load(); };
  const st = (s: string) => s === 'draft' ? t('مسودة') : s === 'received' ? t('مستلم') : t('ملغي');
  const whName = (id: string) => {const w=allWhs.find(x=>x.id===id);return w ? w.name+(w.branch_id?' — '+(ctx.branches.find(b=>b.id===w.branch_id)?.name||'فرع'):'') : '';};
  const supName = (id: string | null) => sup.find((s) => s.id === id)?.name || '—';

  return (<div className="pos"><h3>{t('المشتريات والنواقص')}</h3>{msg && <div className="msg" onClick={() => setMsg('')}>{msg}</div>}{ctx.branches.length>1&&<div className="card"><label>فرع الشراء والمخزون<select value={stockBranchId} onChange={e=>{setStockBranchId(e.target.value);setWh('');}}>{ctx.branches.map(b=><option key={b.id} value={b.id}>{b.name}</option>)}</select></label></div>}{ctx.branches.length===1&&<small>المشتريات والأرصدة المعروضة تخص فرع: {ctx.branches[0].name}</small>}
    <div className="card"><div className="row"><b>{t('النواقص')} ({low.length})</b><span style={{ flex: 1 }} />
      <button disabled={!low.length} onClick={addAllLow}>{t('ضيف كل النواقص للأمر')}</button>
      <button disabled={!low.length} onClick={() => downloadCsv('low-stock.csv', [[t('الصنف'), t('الرصيد'), t('حد التنبيه')], ...low.map((r) => [r.name, r.qty, r.reorder_level])])}>CSV</button></div>
      {low.length === 0 ? <small>{t('مفيش نواقص. اضبط «حد التنبيه» لكل صنف من شاشة الأصناف.')}</small>
        : <table><thead><tr><th>{t('الصنف')}</th><th>{t('الرصيد')}</th><th>{t('حد التنبيه')}</th><th /></tr></thead><tbody>{low.map((r) => <tr key={r.product_id} style={{ color: Number(r.qty) <= 0 ? '#b3261e' : '#8a5a00' }}><td>{r.name}</td><td>{Number(r.qty)}</td><td>{Number(r.reorder_level)}</td><td><button onClick={() => add(r.product_id, r.name, Math.max(1, Math.ceil(Number(r.reorder_level) * 2 - Number(r.qty))), costs[r.product_id] || 0)}>{t('اطلب')}</button></td></tr>)}</tbody></table>}</div>
    <div className="card"><h4>{t('أمر شراء جديد')}</h4>
      <div className="row"><label>{t('المورد')} <select value={supplier} onChange={(e) => setSupplier(e.target.value)}><option value="">—</option>{sup.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}</select></label>
        <label>{t('مخزن الفرع')} <select value={wh} onChange={(e) => setWh(e.target.value)}><option value="">— اختار مخزن الفرع —</option>{whs.map((w) => <option key={w.id} value={w.id}>{w.name}</option>)}</select></label>
        <label>{t('الدفع')} <select value={pay} onChange={(e) => setPay(e.target.value as any)}><option value="cash">{t('نقدي')}</option><option value="bank">{t('تحويل بنكي')}</option><option value="credit">{t('آجل')}</option></select></label></div>
      <input placeholder={t('ابحث عن صنف لإضافته')} value={q} onChange={(e) => setQ(e.target.value)} />
      {found.map((p) => <div key={p.id} className="row"><span>{p.name}</span><button onClick={() => { add(p.id, p.name, 1, Number(p.cost) || 0); setQ(''); }}>{t('إضافة')}</button></div>)}
      {lines.length > 0 && <table><thead><tr><th>{t('الصنف')}</th><th>{t('الكمية')}</th><th>{t('التكلفة')}</th><th /></tr></thead><tbody>{lines.map((l, i) => <tr key={l.product_id}><td>{l.name}</td>
        <td><input style={{ width: 70 }} inputMode="decimal" value={l.qty} onChange={(e) => setLines(lines.map((x, j) => j === i ? { ...x, qty: e.target.value } : x))} /></td>
        <td><input style={{ width: 80 }} inputMode="decimal" value={l.cost} onChange={(e) => setLines(lines.map((x, j) => j === i ? { ...x, cost: e.target.value } : x))} /></td>
        <td><button onClick={() => setLines(lines.filter((_, j) => j !== i))}>×</button></td></tr>)}</tbody></table>}
      {lines.length > 0 && <div className="row"><b>{t('الإجمالي')}: {fmt(Math.round(total), ctx.currency)}</b><button disabled={busy} onClick={() => save(false)}>{t('حفظ كمسودة')}</button><button className="pay" disabled={busy} onClick={() => save(true)}>{t('حفظ واستلام الآن')}</button></div>}</div>
    <div className="card"><h4>{t('آخر أوامر الشراء')}</h4>{pos.length === 0 ? <small>{t('لا يوجد.')}</small> : <table><thead><tr><th>{t('التاريخ')}</th><th>{t('المورد')}</th><th>{t('المخزن')}</th><th>{t('الإجمالي')}</th><th>{t('الحالة')}</th><th /></tr></thead><tbody>{pos.map((p) => <tr key={p.id}><td>{new Date(p.created_at).toLocaleDateString(lang === 'en' ? 'en-GB' : 'ar-EG')}</td><td>{supName(p.supplier_id)}</td><td>{whName(p.warehouse_id)}</td><td>{fmt(Number(p.total), ctx.currency)}</td><td>{st(p.status)}</td>
      <td>{p.status === 'draft' && <><button disabled={busy} onClick={() => receive(p.id)}>{t('استلام')}</button><button onClick={() => cancel(p.id)}>{t('إلغاء')}</button></>}</td></tr>)}</tbody></table>}</div><PurchaseReturns ctx={ctx} /></div>);
}
