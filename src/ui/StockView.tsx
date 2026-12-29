import { useEffect, useMemo, useState } from 'react';
import CameraScanner from './CameraScanner';
import { useWedge } from './useWedge';
import { db } from './cloud';
import { useT } from './i18n';
import { downloadCsv } from './report';
import type { Ctx } from './session';
interface Wh { id: string; name: string; kind: string; branch_id: string | null }
interface Pr { id: string; name: string; unit: string; sku: string; reorder_level: number }
interface Row { product_id: string; qty: number }
/** أرصدة المخزون لكل مخزن: بحث، النواقص، مكان الصنف (رف/خانة)، وإجراءات فورية: نقل لهالك أو إعدام (الرصيد بيتحدّث في نفس اللحظة). */
export default function StockView({ ctx }: { ctx: Ctx }) {
  const t = useT(); const canAct = ['cfo', 'branch_manager', 'storekeeper'].includes(ctx.profile.role as string);
  const [whs, setWhs] = useState<Wh[]>([]); const [wh, setWh] = useState(''); const [prods, setProds] = useState<Record<string, Pr>>({}); const [rows, setRows] = useState<Row[]>([]); const [locs, setLocs] = useState<Record<string, string>>({});
  const [q, setQ] = useState(''); const [low, setLow] = useState(false); const [err, setErr] = useState(''); const [showAudit,setShowAudit]=useState(false); const [auditRows,setAuditRows]=useState<any[]>([]); const [act, setAct] = useState<{ id: string; kind: 'damage' | 'destroy'; barcode?: string } | null>(null); const [aq, setAq] = useState(''); const [ar, setAr] = useState(''); const [busy, setBusy] = useState(false); const [scanCode,setScanCode]=useState(''); const [scanCam,setScanCam]=useState(false);
  const [transfers,setTransfers]=useState<any[]>([]);const [sourceBranch,setSourceBranch]=useState(ctx.branches[0]?.id||'');const [destinationBranch,setDestinationBranch]=useState(ctx.branches[1]?.id||'');const [transferProduct,setTransferProduct]=useState('');const [transferQty,setTransferQty]=useState('1');const [transferLines,setTransferLines]=useState<Array<{product_id:string;qty:number}>>([]);const [transferNote,setTransferNote]=useState('');const [transferBusy,setTransferBusy]=useState(false);
  useEffect(() => { let live=true; (async () => {
    const [wr,pr] = await Promise.all([
      db().from('warehouses').select('id,name,kind,branch_id').eq('tenant_id',ctx.profile.tenant_id).order('name'),
      db().from('products').select('id,name,unit,sku,reorder_level').eq('tenant_id',ctx.profile.tenant_id).limit(10000)
    ]);
    if(!live)return;
    if(wr.error){setErr('تعذر تحميل المخازن: '+wr.error.message);setWhs([]);} else {
      const w=(wr.data||[]) as Wh[];setWhs(w);
      const first=w.find(x=>x.id===ctx.warehouseId)||w.find(x=>x.kind!=='damaged')||w[0];
      setWh(current=>w.some(x=>x.id===current)?current:first?.id||'');
    }
    if(pr.error){setErr('تعذر تحميل الأصناف: '+pr.error.message);setProds({});} else {
      const p=(pr.data||[]) as any[];setProds(Object.fromEntries(p.map(x=>[x.id,{...x,reorder_level:Number(x.reorder_level||0)}])));
    }
  })(); return()=>{live=false;}; }, [ctx.profile.tenant_id,ctx.warehouseId]);
  const loadTransfers=async()=>{if(ctx.branches.length<2)return;const {data,error}=await db().rpc('nv_stock_transfers',{p_limit:50});if(error)setErr(error.message);else setTransfers((data||[]) as any[]);};
  useEffect(()=>{void loadTransfers();},[ctx.profile.tenant_id,ctx.branches.length]);
  const addTransferLine=()=>{const qty=Number(transferQty);if(!transferProduct||!(qty>0))return setErr('اختار الصنف واكتب كمية صحيحة.');setTransferLines(v=>{const old=v.find(x=>x.product_id===transferProduct);return old?v.map(x=>x.product_id===transferProduct?{...x,qty:x.qty+qty}:x):[...v,{product_id:transferProduct,qty}];});setTransferProduct('');setTransferQty('1');};
  const createTransfer=async()=>{if(!sourceBranch||!destinationBranch||sourceBranch===destinationBranch||!transferLines.length)return setErr('حدد فرع الإرسال والاستلام وأضف صنفاً واحداً على الأقل.');setTransferBusy(true);const {data,error}=await db().rpc('nv_create_stock_transfer',{p_source_branch:sourceBranch,p_destination_branch:destinationBranch,p_items:transferLines,p_notes:transferNote||null});setTransferBusy(false);if(error)return setErr(error.message.includes('insufficient_branch_stock')?'رصيد الفرع المرسل غير كافٍ لإتمام التحويل.':error.message);setErr('تم شحن التحويل رقم '+(data as any)?.transfer_no+'؛ الكمية الآن في مخزن البضاعة تحت التحويل حتى يستلمها الفرع الآخر.');setTransferLines([]);setTransferNote('');await Promise.all([loadTransfers(),load()]);};
  const receiveTransfer=async(id:string)=>{setTransferBusy(true);const {error}=await db().rpc('nv_receive_stock_transfer',{p_transfer:id});setTransferBusy(false);if(error)return setErr(error.message);setErr('تم استلام التحويل وإضافة الكميات إلى مخزون الفرع المستلم.');await Promise.all([loadTransfers(),load()]);};
  const loadAudit=async()=>{const {data,error}=await db().from('stock_disposal_events').select('id,event_type,source_warehouse_id,damaged_warehouse_id,quantity,barcode,reason,product_snapshot,created_at').eq('tenant_id',ctx.profile.tenant_id).order('created_at',{ascending:false}).limit(500);if(error)setErr(error.message);else setAuditRows((data||[]) as any[]);};
  useEffect(()=>{if(showAudit)void loadAudit();},[showAudit,ctx.profile.tenant_id]);
  const whName=(id:string|null)=>whs.find(w=>w.id===id)?.name||'—';
  const load = async () => { if (!wh) {setRows([]);setLocs({});return;} setErr('');
    const [a,b]=await Promise.all([
      db().from('warehouse_stock').select('product_id,qty').eq('tenant_id',ctx.profile.tenant_id).eq('warehouse_id',wh).limit(5000),
      db().from('product_locations').select('product_id,warehouse_locations(code)').eq('tenant_id',ctx.profile.tenant_id).eq('warehouse_id',wh).limit(5000)
    ]);
    if(a.error){setErr('تعذر تحميل رصيد المخزن: '+a.error.message);setRows([]);}else setRows(((a.data as any[])||[]).map(r=>({product_id:r.product_id,qty:Number(r.qty)})));
    if(b.error){setErr('تعذر تحميل مواقع الأصناف: '+b.error.message);setLocs({});}else setLocs(Object.fromEntries(((b.data as any[])||[]).map(r=>[r.product_id,r.warehouse_locations?.code||''])));
  };
  useEffect(() => { load(); }, [wh]);
  const list = useMemo(() => rows.map((r) => ({ ...r, p: prods[r.product_id] })).filter((r) => r.p && (!q || r.p.name.includes(q) || r.p.sku.includes(q) || (locs[r.product_id] || '').includes(q)) && (!low || (r.p.reorder_level > 0 && r.qty <= r.p.reorder_level))).sort((a, b) => a.p.name.localeCompare(b.p.name, 'ar')), [rows, prods, q, low, locs]);
  const cur = whs.find((w) => w.id === wh);
  const run = async () => {
    if (!act || !cur) return;
    const n = Number(aq); if (!(n > 0)) return setErr(t('اكتب كمية صحيحة'));
    const row = rows.find((r) => r.product_id === act.id); if (!row || n > row.qty) return setErr(t('الكمية أكبر من الرصيد'));
    setBusy(true); setErr('');
    const result = act.kind === 'damage'
      ? await db().rpc('nv_move_to_damaged',{p_product:act.id,p_source_warehouse:wh,p_qty:n,p_reason:ar.trim()||'نقل إلى مخزن الهالك',p_barcode:act.barcode||null})
      : await db().rpc('nv_destroy_damaged',{p_product:act.id,p_damaged_warehouse:wh,p_qty:n,p_reason:ar.trim()||'إعدام نهائي للهالك',p_barcode:act.barcode||null});
    setBusy(false);
    if (result.error) return setErr(result.error.message.includes('insufficient_stock')||result.error.message.includes('insufficient_damaged_stock')?'الكمية المطلوبة أكبر من الرصيد المتاح.':result.error.message);
    setAct(null); setAq(''); setAr(''); setScanCode('');
    setErr(act.kind==='damage'?'تم نقل الكمية فعلياً إلى مخزن الهالك وتسجيل الحركة.':'تم الإعدام النهائي وتسجيل مواصفات الهالك في سجل التخلص.');
    await load(); setShowAudit(true); await loadAudit();
  };
  const scanForDisposal = async (raw:string) => {
    const code=raw.trim(); if(!code)return;
    const {data,error}=await db().from('product_barcodes').select('product_id').eq('tenant_id',ctx.profile.tenant_id).eq('barcode',code).maybeSingle();
    let productId=(data as any)?.product_id as string|undefined;
    if(error)return setErr(error.message);
    if(!productId){const hit=Object.values(prods).find(p=>p.sku===code);productId=hit?.id;}
    if(!productId)return setErr('الباركود غير مسجل لصنف في هذا النشاط.');
    const product=prods[productId];
    if(!product)return setErr('الباركود غير مسجل لصنف في هذا النشاط.');
    const row=rows.find(r=>r.product_id===productId);
    if(!row||row.qty<=0)return setErr('الصنف لا يملك رصيداً في المخزن المحدد.');
    setAct({id:productId,kind:cur?.kind==='damaged'?'destroy':'damage',barcode:code});
    setAq('1');setAr('');setErr('تم التعرف على '+product.name+' — راجع الكمية والسبب ثم أكد العملية.');
  };
  useWedge((code)=>{void scanForDisposal(code);},canAct);
  const csv = () => downloadCsv('stock.csv', [[t('الصنف'), t('الكود'), t('الرصيد'), t('حد الطلب'), t('المكان')], ...list.map((r) => [r.p.name, r.p.sku, r.qty, r.p.reorder_level || '', locs[r.product_id] || ''])]);
  return (<div className="pos"><h3>{t('أرصدة المخزون')}</h3>{err && <div className="msg" onClick={() => setErr('')}>{err}</div>}
    <div className="cards">{whs.map(w=><button key={w.id} type="button" className={wh===w.id?'bigcard on':'bigcard'} onClick={()=>setWh(w.id)}><b>{w.name}</b><small>{w.kind==='damaged'?'مخزن الهالك':w.kind==='main'?'مخزن رئيسي':w.kind==='returns'?'مرتجعات':w.kind==='transit'?'تحت النقل':'مخزن فرع'}</small></button>)}</div>
    <div className="row"><input placeholder={t('بحث بالاسم أو الكود أو المكان')} value={q} onChange={(e) => setQ(e.target.value)} /><label><input type="checkbox" checked={low} onChange={(e) => setLow(e.target.checked)} /> {t('النواقص فقط')}</label><button type="button" onClick={csv}>{t('تصدير Excel')}</button><button type="button" onClick={()=>window.print()}>طباعة كشف المخزن</button><button type="button" className={showAudit?'on':''} onClick={()=>setShowAudit(v=>!v)}>سجل الهالك والإعدام</button></div>
    {canAct&&<div className="card"><b>{cur?.kind==='damaged'?'مسح باركود للإعدام النهائي':'مسح باركود لنقل الصنف إلى الهالك'}</b><div className="row"><input dir="ltr" value={scanCode} onChange={e=>setScanCode(e.target.value)} placeholder="امسح الباركود أو اكتبه" onKeyDown={e=>{if(e.key==='Enter'){void scanForDisposal(scanCode);setScanCode('');}}}/><button type="button" onClick={()=>setScanCam(v=>!v)}>{scanCam?'إغلاق الكاميرا':'فتح الكاميرا'}</button></div>{scanCam&&<CameraScanner onCode={scanForDisposal} onClose={()=>setScanCam(false)}/>}</div>}
    <table><thead><tr><th>{t('الصنف')}</th><th>{t('الرصيد')}</th><th>{t('المكان')}</th>{canAct && <th />}</tr></thead><tbody>{list.map((r) => { const short = r.p.reorder_level > 0 && r.qty <= r.p.reorder_level; return (<tr key={r.product_id} style={short ? { background: 'var(--warn)' } : undefined}><td>{r.p.name}<br /><small>{r.p.sku}</small></td><td><b>{r.qty}</b> <small>{r.p.unit}</small>{short && <em className="ok" style={{ color: 'var(--bad)' }}> {t('ناقص')}</em>}</td><td>{locs[r.product_id] || '—'}</td>
      {canAct && <td>{act?.id === r.product_id ? <span className="row"><input style={{ width: 70 }} inputMode="decimal" placeholder={t('الكمية')} value={aq} onChange={(e) => setAq(e.target.value)} /><input placeholder={t('السبب')} value={ar} onChange={(e) => setAr(e.target.value)} /><button className="pay" disabled={busy} onClick={run}>{busy?'جاري التنفيذ…':act.kind === 'damage' ? t('تأكيد النقل للهالك') : t('تأكيد الإعدام النهائي')}</button><button type="button" onClick={() => setAct(null)}>×</button></span> : <span className="row">{cur?.kind==='damaged' ? <button type="button" disabled={r.qty <= 0} onClick={() => { setAct({ id: r.product_id, kind: 'destroy' }); setAq(''); }}>{t('إعدام نهائي')}</button> : <button type="button" disabled={r.qty <= 0} onClick={() => { setAct({ id: r.product_id, kind: 'damage' }); setAq(''); }}>{t('نقل إلى مخزن الهالك')}</button>}</span>}</td>}</tr>); })}</tbody></table>
    {showAudit&&<section className="card"><div className="row"><h3>سجل الهالك والإعدام النهائي</h3><button type="button" onClick={()=>window.print()}>طباعة سجل الهالك</button><button type="button" onClick={()=>void loadAudit()}>تحديث</button></div><table><thead><tr><th>الحركة</th><th>الصنف ومواصفاته</th><th>الكمية</th><th>من / إلى</th><th>الباركود والسبب</th><th>التاريخ</th></tr></thead><tbody>{auditRows.map(a=><tr key={a.id}><td>{a.event_type==='moved_to_damaged'?'نقل إلى مخزن الهالك':'إعدام نهائي'}</td><td><b>{a.product_snapshot?.name||'صنف محذوف'}</b><br/><small>{a.product_snapshot?.sku||''} · {a.product_snapshot?.category||''} · {a.product_snapshot?.unit||''}</small></td><td>{a.quantity}</td><td>{a.event_type==='moved_to_damaged'?whName(a.source_warehouse_id)+' → '+whName(a.damaged_warehouse_id):whName(a.damaged_warehouse_id)}</td><td><small dir="ltr">{a.barcode||a.product_snapshot?.barcode||'—'}</small><br/>{a.reason}</td><td>{new Date(a.created_at).toLocaleString('ar-EG')}</td></tr>)}</tbody></table>{!auditRows.length&&<small>لا توجد حركات هالك أو إعدام مسجلة حتى الآن.</small>}</section>}
    {!list.length && <small>{t('مفيش أصناف تطابق البحث.')}</small>}
    {ctx.branches.length>1&&canAct&&<section className="card"><h3>تحويل مخزون بين الفروع</h3><p>الشحن يخصم الكمية من مخازن الفرع المرسل وينقلها إلى مخزن «تحت التحويل». لا تدخل رصيد الفرع المستلم إلا بعد تأكيد الاستلام.</p><div className="row"><label>من فرع<select value={sourceBranch} onChange={e=>setSourceBranch(e.target.value)}>{ctx.branches.map(b=><option key={b.id} value={b.id}>{b.name}</option>)}</select></label><label>إلى فرع<select value={destinationBranch} onChange={e=>setDestinationBranch(e.target.value)}>{ctx.branches.filter(b=>b.id!==sourceBranch).map(b=><option key={b.id} value={b.id}>{b.name}</option>)}</select></label></div><div className="row"><select value={transferProduct} onChange={e=>setTransferProduct(e.target.value)}><option value="">اختار الصنف</option>{Object.values(prods).map(p=><option key={p.id} value={p.id}>{p.name} · {p.sku}</option>)}</select><input style={{width:100}} inputMode="decimal" value={transferQty} onChange={e=>setTransferQty(e.target.value)} placeholder="الكمية"/><button type="button" onClick={addTransferLine}>إضافة للصنف</button></div>{transferLines.map(x=><div className="row" key={x.product_id}><span>{prods[x.product_id]?.name||x.product_id} × {x.qty}</span><button type="button" onClick={()=>setTransferLines(v=>v.filter(y=>y.product_id!==x.product_id))}>حذف</button></div>)}<input placeholder="ملاحظات التحويل (اختياري)" value={transferNote} onChange={e=>setTransferNote(e.target.value)}/><button className="pay" type="button" disabled={transferBusy||!transferLines.length||sourceBranch===destinationBranch} onClick={createTransfer}>{transferBusy?'جاري التنفيذ…':'شحن التحويل'}</button><h4>سجل التحويلات</h4>{transfers.length?transfers.map(x=><div className="tile" key={x.id}><div className="row"><b>تحويل #{x.transfer_no}</b><span className="chip">{x.status==='received'?'تم الاستلام':x.status==='in_transit'?'في الطريق':'ملغي'}</span></div><div>{x.source_branch} ← {x.destination_branch}</div><ul>{(x.items||[]).map((i:any)=> <li key={i.product_id}>{i.product_name} × {i.qty} {i.unit}</li>)}</ul>{x.notes&&<small>{x.notes}</small>}{x.status==='in_transit'&&(ctx.profile.role==='cfo'||ctx.branches.some(b=>b.id===x.destination_branch_id))&&<button type="button" className="pay" disabled={transferBusy} onClick={()=>receiveTransfer(x.id)}>تأكيد استلام الفرع</button>}</div>):<small>لا توجد تحويلات بين الفروع حتى الآن.</small>}</section>}
    </div>);
}
