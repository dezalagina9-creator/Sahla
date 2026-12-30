import { useEffect, useMemo, useRef, useState } from 'react';
import { type Product } from '../core';
import { db } from './cloud';
import { localProducts, refreshProducts } from './store';
import { useWedge } from './useWedge';
import CameraScanner from './CameraScanner';
import { useT } from './i18n';
import type { Ctx } from './session';
interface Wh { id: string; name: string; kind: string; branch_id: string | null }
interface Loc { id: string; warehouse_id: string; code: string; label: string | null }
const KINDS: [string, string][] = [['main', 'مخزن رئيسي'], ['sales', 'مخزن بيع (اللي بيتعرض في المتجر والكاشير)'], ['raw', 'مخزن خامات (مطاعم / مصانع)'], ['maintenance', 'مخزن صيانة (الأجهزة والمعدات)'], ['maint_supplies', 'مخزن مستلزمات الصيانة'], ['branch', 'مخزن فرع'], ['returns', 'مرتجعات'], ['transit', 'تحت النقل'], ['damaged', 'هالك']];
/** المخازن: صاحب النشاط يسمّي كل مخزن زي ما يحب (ثلاجة، مخزن خامات…)، وينظّمه بأرفف وخانات، ويحدد مكان كل صنف بالمسح. */
export default function Warehouses({ ctx, onOpenProducts }: { ctx: Ctx; onOpenProducts?: () => void }) {
  const t = useT(); const owner = ctx.profile.role === 'cfo'; const tid = ctx.profile.tenant_id!;
  const [whs, setWhs] = useState<Wh[]>([]); const [locs, setLocs] = useState<Loc[]>([]); const [sel, setSel] = useState(''); const [msg, setMsg] = useState('');
  const [nw, setNw] = useState({ name: '', kind: 'main', branch: '' }); const [bulk, setBulk] = useState({ prefix: 'A', shelves: '4', slots: '5' }); const [one, setOne] = useState(''); const [stockRows,setStockRows]=useState<Array<{product_id:string;qty:number;name:string;sku:string;unit:string}>>([]);
  const load = async () => { const [a,b]=await Promise.all([
    db().from('warehouses').select('id,name,kind,branch_id').eq('tenant_id',tid).order('name'),
    db().from('warehouse_locations').select('id,warehouse_id,code,label').eq('tenant_id',tid).order('code').limit(2000)
  ]);
    if(a.error){setMsg('تعذر تحميل المخازن: '+a.error.message);setWhs([]);}else{const w=(a.data||[]) as Wh[];setWhs(w);setSel(current=>w.some(x=>x.id===current)?current:w[0]?.id||'');}
    if(b.error){setMsg('تعذر تحميل مواقع التخزين: '+b.error.message);setLocs([]);}else setLocs((b.data||[]) as Loc[]);
  };
  useEffect(() => { load(); }, []);
  const addWh = async () => { if (!nw.name.trim()) return setMsg(t('اكتب اسم المخزن')); if(nw.kind==='branch'&&ctx.branches.length>1&&!nw.branch)return setMsg(t('اختار الفرع الذي يتبع له المخزن')); const { error } = await db().from('warehouses').insert({ tenant_id: tid, name: nw.name.trim(), kind: nw.kind, branch_id: nw.branch || (nw.kind === 'main' ? null : ctx.branches[0]?.id || null) }); if (error) return setMsg(error.message); setNw({ ...nw, name: '' }); setMsg(''); load(); };
  const rename = async (w: Wh, name: string) => { const n = name.trim(); if (!n || n === w.name) return; const { error } = await db().from('warehouses').update({ name: n }).eq('tenant_id',tid).eq('id', w.id); setMsg(error ? error.message : t('اتغيّر الاسم')); load(); };
  const cur = whs.find((w) => w.id === sel); const mine = locs.filter((l) => l.warehouse_id === sel);
  useEffect(()=>{if(!sel){setStockRows([]);return;}let live=true;(async()=>{const {data,error}=await db().from('warehouse_stock').select('product_id,qty').eq('tenant_id',tid).eq('warehouse_id',sel).gt('qty',0).limit(5000);if(error){if(live)setMsg(error.message);return;}const rows=(data||[]) as Array<{product_id:string;qty:number}>;const ids=rows.map(x=>x.product_id);if(!ids.length){if(live)setStockRows([]);return;}const p=await db().from('products').select('id,name,sku,unit').eq('tenant_id',tid).in('id',ids);const map=new Map(((p.data||[]) as any[]).map(x=>[x.id,x]));if(live)setStockRows(rows.map(x=>({...x,...(map.get(x.product_id)||{name:'صنف غير متاح',sku:'',unit:''}),qty:Number(x.qty)})));})();return()=>{live=false;};},[sel]);
  const addLoc = async (codes: string[]) => { if (!sel || !codes.length) return; const rows = codes.filter((c) => !mine.some((m) => m.code === c)).map((code) => ({ tenant_id: tid, warehouse_id: sel, code })); if (!rows.length) return setMsg(t('الأكواد دي موجودة قبل كده')); const { error } = await db().from('warehouse_locations').insert(rows); setMsg(error ? error.message : `${t('اتضاف')} ${rows.length}`); setOne(''); load(); };
  const gen = () => { const s = Math.min(50, Math.max(1, Number(bulk.shelves) || 1)), c = Math.min(50, Math.max(1, Number(bulk.slots) || 1)); const p = bulk.prefix.trim().toUpperCase() || 'A'; const out: string[] = []; for (let i = 1; i <= s; i++) for (let j = 1; j <= c; j++) out.push(`${p}-${i}-${j}`); addLoc(out); };
  const delLoc = async (l: Loc) => { const { error } = await db().from('warehouse_locations').delete().eq('tenant_id',tid).eq('id', l.id); setMsg(error ? error.message : ''); load(); };
  return (<div className="pos"><div className="row"><h3>{t('المخازن ومواقعها')}</h3><span style={{flex:1}} />{onOpenProducts&&<button type="button" className="pay" onClick={onOpenProducts}>إدارة الأصناف</button>}</div>{msg && <div className="msg" onClick={() => setMsg('')}>{msg}</div>}
    <div className="cards">{whs.map((w) => <button key={w.id} type="button" className={`bigcard${sel === w.id ? ' on' : ''}`} onClick={() => setSel(w.id)}><b>{w.name}</b><small>{t(KINDS.find((k) => k[0] === w.kind)?.[1] || w.kind)}{w.branch_id?' · '+(ctx.branches.find(b=>b.id===w.branch_id)?.name||'فرع'):''}</small></button>)}</div>
    {owner && <div className="card"><b>{t('إضافة مخزن')}</b><div className="row"><input placeholder={t('اسم المخزن (مثال: ثلاجة، مخزن خامات)')} value={nw.name} onChange={(e) => setNw({ ...nw, name: e.target.value })} /><select value={nw.kind} onChange={(e) => setNw({ ...nw, kind: e.target.value })}>{KINDS.map(([k, n]) => <option key={k} value={k}>{t(n)}</option>)}</select>{ctx.branches.length > 1 && <select value={nw.branch} onChange={(e) => setNw({ ...nw, branch: e.target.value })}><option value="">{t('الفرع')}</option>{ctx.branches.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}</select>}<button className="pay" onClick={addWh}>{t('إضافة')}</button></div></div>}
    {cur && <div className="card"><div className="row"><b>{t('اسم المخزن')}:</b>{owner ? <input key={cur.id} defaultValue={cur.name} onBlur={(e) => rename(cur, e.target.value)} /> : <span>{cur.name}</span>}</div>
      <h4>{t('الأرفف والخانات')} ({mine.length})</h4>
      {owner && <><div className="row"><input style={{ width: 70 }} placeholder="A" value={bulk.prefix} onChange={(e) => setBulk({ ...bulk, prefix: e.target.value })} aria-label={t('حرف الممر')} /><label>{t('أرفف')} <input style={{ width: 60 }} inputMode="numeric" value={bulk.shelves} onChange={(e) => setBulk({ ...bulk, shelves: e.target.value })} /></label><label>{t('خانات في كل رف')} <input style={{ width: 60 }} inputMode="numeric" value={bulk.slots} onChange={(e) => setBulk({ ...bulk, slots: e.target.value })} /></label><button type="button" onClick={gen}>{t('توليد الأكواد')}</button></div>
        <div className="row"><input dir="ltr" placeholder={t('كود يدوي (مثال: ثلاجة-علوي)')} value={one} onChange={(e) => setOne(e.target.value)} /><button type="button" onClick={() => addLoc([one.trim()].filter(Boolean))}>{t('إضافة كود')}</button></div></>}
      <div className="row">{mine.map((l) => <span key={l.id} className="chip">{l.code}{owner && <button type="button" aria-label={t('حذف')} onClick={() => delLoc(l)} style={{ border: 0, background: 'none', padding: '0 0 0 4px' }}>×</button>}</span>)}{!mine.length && <small>{t('لسه مفيش أرفف. ولّدها أو ضيفها يدوي.')}</small>}</div></div>}
    {cur && <div className="card"><div className="row"><h4>أصناف المخزن: {cur.name}</h4><button type="button" onClick={()=>window.print()}>طباعة كشف الأصناف</button></div><small>عدد الأصناف ذات الرصيد: {stockRows.length}</small><table><thead><tr><th>الصنف</th><th>الكود</th><th>الرصيد</th><th>الوحدة</th></tr></thead><tbody>{stockRows.map(r=><tr key={r.product_id}><td>{r.name}</td><td dir="ltr">{r.sku}</td><td><b>{r.qty}</b></td><td>{r.unit}</td></tr>)}</tbody></table>{!stockRows.length&&<small>المخزن لا يحتوي حالياً على أرصدة أصناف.</small>}</div>}
    {cur && mine.length > 0 && <Placement wh={cur} locs={mine} tid={tid} />}</div>);
}
/** تحديد مكان الأصناف: اختار الخانة وامسح باركودات الأصناف اللي فيها */
function Placement({ wh, locs, tid }: { wh: Wh; locs: Loc[]; tid: string }) {
  const t = useT(); const [products, setProducts] = useState<Product[]>([]); const [loc, setLoc] = useState(''); const [code, setCode] = useState(''); const [cam, setCam] = useState(false); const [done, setDone] = useState<{ name: string; code: string }[]>([]); const [msg, setMsg] = useState(''); const [placed, setPlaced] = useState<Record<string, string>>({});
  const inp = useRef<HTMLInputElement>(null);
  useEffect(() => { (async () => { setProducts(await localProducts()); if (navigator.onLine) { await refreshProducts().catch(() => {}); setProducts(await localProducts()); } })(); }, []);
  useEffect(() => { db().from('product_locations').select('product_id,location_id').eq('tenant_id',tid).eq('warehouse_id', wh.id).limit(5000).then(({ data }) => setPlaced(Object.fromEntries(((data as any[]) || []).map((r) => [r.product_id, r.location_id])))); }, [wh.id]);
  const byCode = useMemo(() => { const m = new Map<string, Product>(); products.forEach((p) => p.barcodes.forEach((b) => m.set(b, p))); return m; }, [products]);
  const place = async (raw: string) => { if (!loc) return setMsg(t('اختار الخانة الأول')); const p = byCode.get(raw.trim()); if (!p) return setMsg(t('باركود غير معروف') + ': ' + raw); const { error } = await db().from('product_locations').upsert({ tenant_id: tid, warehouse_id: wh.id, product_id: p.id, location_id: loc }, { onConflict: 'warehouse_id,product_id' }); if (error) return setMsg(error.message); setMsg(''); setPlaced((x) => ({ ...x, [p.id]: loc })); setDone((d) => [{ name: p.name, code: locs.find((l) => l.id === loc)?.code || '' }, ...d].slice(0, 8)); };
  useWedge((r) => place(r), !!loc);
  return (<div className="card"><h4>{t('تحديد مكان الأصناف')}</h4><p>{t('اختار الخانة وامسح باركود كل صنف موجود فيها. الصنف بيتسجّل في المكان ده.')}</p>
    <select value={loc} onChange={(e) => setLoc(e.target.value)}><option value="">{t('الخانة…')}</option>{locs.map((l) => <option key={l.id} value={l.id}>{l.code}</option>)}</select>
    <input ref={inp} className="scan" placeholder={t('امسح الباركود أو اكتبه واضغط Enter')} value={code} onChange={(e) => setCode(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter') { place(code); setCode(''); } }} />
    <button type="button" onClick={() => setCam(!cam)}>{cam ? t('إغلاق الكاميرا') : t('مسح بالكاميرا')}</button>{cam && <CameraScanner onCode={place} onClose={() => setCam(false)} />}
    {msg && <div className="msg">{msg}</div>}{done.map((d, i) => <div key={i} className="prow"><span>{d.name}</span><b>{d.code}</b></div>)}<small>{Object.keys(placed).length} {t('صنف له مكان في المخزن ده')}</small></div>);
}
