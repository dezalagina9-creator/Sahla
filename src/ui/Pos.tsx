import { useEffect, useMemo, useRef, useState } from 'react';
import { addProduct, totals, checkCredit, withCustomer, creditOf, applyPromos, settle, fmt, toMinor, isValid, initScan, acceptScan, setQty, buildSale, shiftReport, type Cart, type Product, type Payment, type Method } from '../core';
import { addOutbox, deviceId, nextSeq, getShift, setShift, localProducts, refreshProducts, localCustomers, saveLocalCustomers, refreshCustomers, type LocalCust, syncNow, pendingCount } from './store';
import { put, all } from './db';
import { db } from './cloud';
import { useWedge } from './useWedge';
import CameraScanner from './CameraScanner';
import { printReceipt, type ReceiptData } from './receipt';
import { loadHw } from './hw';
import type { Ctx } from './session';

const METHODS: [Method, string][] = [['cash', 'نقدي'], ['card', 'كارت'], ['wallet', 'محفظة'], ['credit', 'آجل']];
export default function Pos({ ctx }: { ctx: Ctx }) {
  const [branchId,setBranchId]=useState(ctx.profile.branch_ids?.[0]||ctx.branches[0]?.id||''); const [warehouseId,setWarehouseId]=useState(ctx.warehouseId||'');
  const [pq, setPq] = useState(''); const [products, setProducts] = useState<Product[]>([]); const [cart, setCart] = useState<Cart>({ lines: [] });
  const [code, setCode] = useState(''); const [msg, setMsg] = useState(''); const [pending, setPending] = useState(0);
  const [pays, setPays] = useState<Payment[]>([]); const [method, setMethod] = useState<Method>('cash'); const [amt, setAmt] = useState('');
  const [isReturn, setIsReturn] = useState(false); const [shift, setShiftState] = useState<{ id: string; seq: number; opening: number; branchId: string } | null>(null);
  const [opening, setOpening] = useState(''); const [counted, setCounted] = useState(''); const [closing, setClosing] = useState(false);
  const scan = useRef(initScan()); const inp = useRef<HTMLInputElement>(null);
  const [held, setHeld] = useState<Cart[]>([]); const [cam, setCam] = useState(false);
  const [custs, setCusts] = useState<LocalCust[]>([]); const [custId, setCustId] = useState(''); const [custQ, setCustQ] = useState(''); const [newC, setNewC] = useState<{ name: string; phone: string } | null>(null);
  const [returnInvoices, setReturnInvoices] = useState<{ id: string; invoice_no: string; created_at: string; total: number; customer_id: string | null }[]>([]);
  const [returnInvoiceId, setReturnInvoiceId] = useState('');
  const [returnLines, setReturnLines] = useState<{ id: string; product_id: string; name: string; qty: number; unit_price: number; discount: number; tax: number; cost: number | null; returned_qty: number; returned_discount: number; returned_tax: number }[]>([]);
  const [returnQty, setReturnQty] = useState<Record<string, string>>({});
  const cust = custs.find((c) => c.id === custId) || null; const canOverride = ['cfo', 'branch_manager'].includes(ctx.profile.role as string);
  const pend = (): Payment[] => (amt ? [{ method, amount: toMinor(amt) }] : []);
  const addCust = async () => {
    if (!newC || !newC.name.trim()) return; const c = { id: crypto.randomUUID(), tenant_id: ctx.profile.tenant_id, name: newC.name.trim(), phone: newC.phone.trim() || null };
    await addOutbox({ id: 'cust-' + c.id, table: 'customer', op: 'upsert', createdAt: Date.now(), payload: c });
    const l = [...custs, { id: c.id, name: c.name, phone: c.phone, limit: 0, balance: 0 }]; await saveLocalCustomers(l); setCusts(l); setCustId(c.id); setNewC(null); setCustQ(''); setPending(await pendingCount());
  };

  const reload = async () => { setProducts(await localProducts()); setPending(await pendingCount()); const sh=await getShift();setShiftState(sh);if(sh?.branchId)setBranchId(sh.branchId); };
  useEffect(()=>{if(!branchId){setWarehouseId('');return;}db().from('warehouses').select('id').eq('tenant_id',ctx.profile.tenant_id).eq('branch_id',branchId).eq('kind','branch').order('name').limit(1).then(({data})=>setWarehouseId(data?.[0]?.id||''));},[branchId,ctx.profile.tenant_id]);
  useEffect(() => {
    if (!isReturn || !branchId) { setReturnInvoices([]); setReturnInvoiceId(''); setReturnLines([]); setReturnQty({}); return; }
    let alive = true;
    setCart({ lines: [] }); setPays([]); setCustId(''); setMsg('');
    db().from('invoices').select('id,invoice_no,created_at,total,customer_id')
      .eq('tenant_id',ctx.profile.tenant_id).eq('branch_id',branchId)
      .eq('channel','pos').eq('is_return',false)
      .order('created_at',{ascending:false}).limit(200)
      .then(({data,error}) => {
        if (!alive) return;
        if (error) setMsg('تعذر تحميل فواتير المرتجع: '+error.message);
        else setReturnInvoices((data||[]) as any);
      });
    return () => { alive = false; };
  }, [isReturn,branchId,ctx.profile.tenant_id]);
  const loadReturnInvoice = async (id: string) => {
    setReturnInvoiceId(id); setReturnLines([]); setReturnQty({}); setCart({lines:[]}); setPays([]);
    if (!id) { setCustId(''); return; }
    setMsg('جاري تحميل تفاصيل الفاتورة الأصلية…');
    const head = await db().from('invoices').select('id,customer_id').eq('id',id).eq('tenant_id',ctx.profile.tenant_id).eq('branch_id',branchId).maybeSingle();
    if (head.error || !head.data) { setMsg(head.error?.message||'الفاتورة الأصلية غير موجودة.'); return; }
    const [items, priorHeads] = await Promise.all([
      db().from('invoice_items').select('id,product_id,name,qty,unit_price,discount,tax,cost').eq('tenant_id',ctx.profile.tenant_id).eq('invoice_id',id).order('id'),
      db().from('invoices').select('id').eq('tenant_id',ctx.profile.tenant_id).eq('ref_invoice_id',id).eq('is_return',true)
    ]);
    if (items.error || priorHeads.error) { setMsg(items.error?.message||priorHeads.error?.message||'تعذر تحميل بنود الفاتورة.'); return; }
    const priorIds=(priorHeads.data||[]).map((x:any)=>x.id);
    let prior:any[]=[];
    if(priorIds.length){
      const pr=await db().from('invoice_items').select('ref_invoice_item_id,qty,discount,tax').eq('tenant_id',ctx.profile.tenant_id).in('invoice_id',priorIds);
      if(pr.error){setMsg('تعذر حساب الكميات المرتجعة سابقًا: '+pr.error.message);return;}
      prior=pr.data||[];
    }
    const sums=new Map<string,{qty:number;discount:number;tax:number}>();
    prior.forEach((x:any)=>{if(!x.ref_invoice_item_id)return;const old=sums.get(x.ref_invoice_item_id)||{qty:0,discount:0,tax:0};old.qty+=Number(x.qty||0);old.discount+=Number(x.discount||0);old.tax+=Number(x.tax||0);sums.set(x.ref_invoice_item_id,old);});
    const lines=(items.data||[]).map((x:any)=>{const old=sums.get(x.id)||{qty:0,discount:0,tax:0};return {id:x.id,product_id:x.product_id,name:x.name,qty:Number(x.qty),unit_price:Number(x.unit_price),discount:Number(x.discount||0),tax:Number(x.tax||0),cost:x.cost==null?null:Number(x.cost),returned_qty:old.qty,returned_discount:old.discount,returned_tax:old.tax};});
    setReturnLines(lines); setCustId(head.data.customer_id||''); setMsg(lines.length?'حدد الكمية المطلوب إرجاعها من كل صنف.':'الفاتورة الأصلية لا تحتوي على أصناف قابلة للمرتجع.');
  };
  const applyReturnSelection = () => {
    try {
      const chosen=returnLines.map((x)=>{const qty=Number(returnQty[x.id]||0);if(!qty)return null;const remaining=x.qty-x.returned_qty;if(qty<0||qty>remaining)throw new Error('الكمية المطلوبة أكبر من الكمية المتبقية للصنف '+x.name);const discount=Math.round(x.discount*(x.returned_qty+qty)/x.qty)-x.returned_discount;const tax=Math.round(x.tax*(x.returned_qty+qty)/x.qty)-x.returned_tax;const net=Math.round(x.unit_price*qty)-discount;const taxRate=tax>0&&net>tax?(net/(net-tax)-1)*100:0;return {...x,return_qty:qty,return_discount:discount,return_tax:tax,taxRate};}).filter(Boolean) as any[];
      if(!chosen.length)throw new Error('حدد كمية واحدة على الأقل للمرتجع.');
      const lines=chosen.map((x)=>({productId:x.product_id,name:x.name,qty:x.return_qty,unitPrice:x.unit_price,taxRate:x.taxRate,discount:x.return_discount,manualDiscount:true,factor:1}));
      const next={lines}; const calculated=totals(next);
      const expectedTax=chosen.reduce((sum,x)=>sum+x.return_tax,0);
      if(calculated.tax!==expectedTax)throw new Error('تعذر مطابقة تقريب الضريبة لهذا المرتجع؛ راجع تفاصيل الفاتورة مع المحاسب.');
      setCart(next); setPays([]); setMsg('تم تحميل الأصناف المحددة. أدخل وسيلة رد المبلغ ثم أكمل المرتجع.');
    } catch(e:any) { setMsg(e.message||'تعذر تجهيز المرتجع.'); }
  };
  useEffect(() => { reload(); localCustomers().then(setCusts); if (navigator.onLine) refreshCustomers().then(() => localCustomers().then(setCusts)).catch(() => {}); if (navigator.onLine) refreshProducts().then(reload).catch(() => setMsg('تعذّر تحديث المنتجات، شغّال بآخر نسخة محفوظة')); }, []);
  const byCode = useMemo(() => { const m = new Map<string, Product>(); products.forEach((p) => p.barcodes.forEach((b) => m.set(b, p))); return m; }, [products]);
  const priced = useMemo(() => applyPromos(cart, []), [cart]);
  const t = totals(priced); const paid = pays.reduce((s, p) => s + p.amount, 0); const st = settle(t.total, [...pays, ...pend()]);

  const onScan = (raw: string) => {
    if (isReturn) { setMsg('في وضع المرتجع اختار الفاتورة الأصلية وحدد أصنافها أولاً.'); return; }
    if (!shift) { setMsg('افتح الوردية الأول'); return; }
    const r = acceptScan(scan.current, raw, Date.now(), { debounceMs: 800, multiItemRapid: true }); if (!r.ok) return; scan.current = r.next;
    const p = byCode.get(raw.trim()); if (!p) { setMsg((isValid(raw) ? 'باركود غير مسجّل: ' : 'باركود غير صالح: ') + raw); return; }
    setMsg(''); setCart((c) => addProduct(c, p));
  };
  useWedge(onScan, !!shift && !closing);
  const openShift = async () => {
    if (!branchId) { setMsg('مفيش فرع متربط بحسابك'); return; }
    if (!warehouseId) { setMsg('الفرع ده مفيهوش مخزن فرعي نشط. أنشئ المخزن قبل فتح الوردية.'); return; }
    const id = crypto.randomUUID(); const seq = (await all<any>('kv')).filter((x) => String(x.k).startsWith('seq:')).length + 1;
    const o = toMinor(opening || 0); await setShift({ id, seq, opening: o, branchId });
    await addOutbox({ id: 'so-' + id, table: 'shift_open', op: 'upsert', createdAt: Date.now(), payload: { id, tenant_id: ctx.profile.tenant_id, branch_id: branchId, cashier_id: ctx.profile.user_id, device_id: await deviceId(), opening_cash: o } });
    setOpening(''); await reload();
  };
  const addPay = () => { const a = toMinor(amt || 0); if (a <= 0) return; if (method === 'credit' && !cust) { setMsg('اختار العميل الأول للبيع الآجل'); return; } setPays([...pays, method === 'credit' ? { method, amount: a, ref: custId } : { method, amount: a }]); setAmt(''); };
  const complete = async () => {
    try {
      if (!warehouseId || !branchId || shift?.branchId!==branchId) throw new Error('الوردية أو المخزن لا يطابق الفرع المختار. اقفل الوردية وافتح واحدة للفرع الصحيح.');
      const all2 = withCustomer([...pays, ...pend()], custId);
      const cc = checkCredit(all2, cust ? { id: cust.id, balance: cust.balance, limit: cust.limit } : null, { isReturn, canOverride }); if (!cc.ok) throw new Error(cc.error);
      const id = crypto.randomUUID(); const seq = await nextSeq(shift!.id);
      if (isReturn && !returnInvoiceId) throw new Error('اختار الفاتورة الأصلية قبل إتمام المرتجع.');
      let sale = buildSale(priced, all2, { id, branchId, warehouseId, shiftId: shift!.id, device: await deviceId(), shiftSeq: shift!.seq, seq, uuid: () => crypto.randomUUID(), costs: Object.fromEntries(products.filter((p) => p.cost != null).map((p) => [p.id, p.cost!])), customerId: !isReturn ? (custId || undefined) : undefined }, 0, { isReturn, refInvoiceId: isReturn ? returnInvoiceId : undefined });
      if (isReturn && sale.change_given !== 0) throw new Error('مبلغ رد المرتجع يجب أن يكون مضبوطًا بدون باقي.');
      if (isReturn) {
        const chosen=returnLines.map((x)=>{const qty=Number(returnQty[x.id]||0);if(!qty)return null;const discount=Math.round(x.discount*(x.returned_qty+qty)/x.qty)-x.returned_discount;const tax=Math.round(x.tax*(x.returned_qty+qty)/x.qty)-x.returned_tax;return {...x,return_qty:qty,return_discount:discount,return_tax:tax};}).filter(Boolean) as any[];
        const subtotal=chosen.reduce((sum,x)=>sum+Math.round(x.unit_price*x.return_qty),0);
        const discount=chosen.reduce((sum,x)=>sum+x.return_discount,0);
        const tax=chosen.reduce((sum,x)=>sum+x.return_tax,0);
        const total=subtotal-discount;
        if(t.subtotal!==subtotal||t.discount!==discount||t.tax!==tax||t.total!==total)throw new Error('إجماليات المرتجع تغيرت؛ أعد تحديد الأصناف قبل الإتمام.');
        sale={...sale,ref_invoice_id:returnInvoiceId,subtotal,discount,tax,total,items:sale.items.map((line,i)=>({...line,product_id:chosen[i].product_id,name:chosen[i].name,qty:chosen[i].return_qty,unit_price:chosen[i].unit_price,discount:chosen[i].return_discount,tax:chosen[i].return_tax,cost:chosen[i].cost??'',ref_invoice_item_id:chosen[i].id}))};
      }
      await addOutbox({ id: 'sale-' + id, table: 'sale', op: 'insert', createdAt: Date.now(), payload: sale });
      await put('kv', { k: 'inv:' + id, v: { total: sale.total, payments: all2, change: sale.change_given, isReturn, shift: shift!.id } });
      const hw = loadHw(); const rc: ReceiptData = { store: hw.storeName, branch: ctx.branches.find((b) => b.id === branchId)?.name || '', invoiceNo: sale.invoice_no, at: new Date().toLocaleString('ar-EG'), cashier: ctx.profile.full_name || '', lines: priced.lines, totals: t, payments: all2, change: sale.change_given, isReturn, footer: hw.footer, currency: ctx.currency };
      await put('kv', { k: 'rcpt:' + id, v: { ...rc, shift: shift!.id, tenantId: ctx.profile.tenant_id } });
      if (hw.autoPrint) printReceipt(rc).catch((e) => setMsg('تعذّرت الطباعة: ' + e.message));
      const cr = creditOf(all2); if (cr && cust) { const l = custs.map((c) => (c.id === cust.id ? { ...c, balance: c.balance + (isReturn ? -cr : cr) } : c)); await saveLocalCustomers(l); setCusts(l); }
      setMsg(`تمت العملية ${sale.invoice_no}. الباقي ${fmt(sale.change_given)}${cr ? ` — آجل ${fmt(cr)} على ${cust?.name}` : ''}`); setCustId(''); setCustQ(''); setCart({ lines: [] }); setPays([]); setAmt(''); if(isReturn){setIsReturn(false);setReturnInvoiceId('');setReturnLines([]);setReturnQty({});} inp.current?.focus(); setPending(await pendingCount());
      if (navigator.onLine) syncNow().then(async () => setPending(await pendingCount()));
    } catch (e: any) { setMsg(e.message); }
  };
  const doSync = async () => { const r = await syncNow(); setPending(r.left); setMsg(r.error ? 'فشلت المزامنة: ' + r.error : 'تمت المزامنة'); };
  const closeShift = async () => {
    const invs = (await all<any>('kv')).filter((x) => String(x.k).startsWith('inv:') && x.v.shift === shift!.id).map((x) => ({ total: x.v.total, payments: x.v.payments, change: x.v.change, isReturn: x.v.isReturn }));
    const rep = shiftReport(shift!.opening, invs, 0, 0, toMinor(counted || 0));
    await addOutbox({ id: 'sc-' + shift!.id, table: 'shift_close', op: 'upsert', createdAt: Date.now() + 1, payload: { id: shift!.id, closed_at: new Date().toISOString(), counted_cash: rep.counted, expected_cash: rep.expectedCash, variance: rep.variance } });
    await setShift(null); setClosing(false); setCounted(''); setMsg(`اتقفلت الوردية. المبيعات ${fmt(rep.sales)} — المتوقع ${fmt(rep.expectedCash)} — الفرق ${fmt(rep.variance || 0)} (${rep.status === 'balanced' ? 'مظبوط' : rep.status === 'short' ? 'عجز' : 'زيادة'})`); await reload(); if (navigator.onLine) doSync();
  };

  if (!shift) return (<div className="card"><h3>فتح وردية</h3>{ctx.branches.length>1?<label>فرع نقطة البيع<select value={branchId} onChange={e=>setBranchId(e.target.value)}>{ctx.branches.map(b=><option key={b.id} value={b.id}>{b.name}</option>)}</select></label>:<p>الفرع: {ctx.branches.find(b=>b.id===branchId)?.name||'غير محدد'}</p>}<small>{warehouseId?'المخزن المرتبط بالوردية جاهز.':'لا يوجد مخزن فرعي لهذا الفرع.'}</small><p>العهدة الافتتاحية في الدرج:</p><input inputMode="decimal" value={opening} onChange={(e) => setOpening(e.target.value)} placeholder="0" /><button className="pay" disabled={!warehouseId} onClick={openShift}>فتح الوردية</button>{msg && <div className="msg">{msg}</div>}</div>);
  return (<div className="pos">
    <div className="bar"><span>الفرع: {ctx.branches.find(b=>b.id===shift.branchId)?.name||'—'}</span><span>معلّق للمزامنة: {pending}</span><span>{ctx.offline || !navigator.onLine ? '⚫ أوفلاين' : '🟢 أونلاين'}</span><button onClick={doSync}>مزامنة</button><button onClick={() => setCam(!cam)}>كاميرا</button><button onClick={() => setClosing(true)}>قفل الوردية</button></div>
    {cam && <CameraScanner onCode={onScan} onClose={() => setCam(false)} />}
    {closing && <div className="card"><h3>قفل الوردية</h3><p>عدّ النقدي اللي في الدرج:</p><input inputMode="decimal" value={counted} onChange={(e) => setCounted(e.target.value)} /><button className="pay" onClick={closeShift}>تأكيد القفل</button><button onClick={() => setClosing(false)}>رجوع</button></div>}
    <input ref={inp} autoFocus className="scan" placeholder="امسح الباركود أو اكتبه واضغط Enter" value={code} onChange={(e) => setCode(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter') { onScan(code); setCode(''); } }} />
    <input className="pos-search" type="search" placeholder="اكتب اسم المنتج أو الكود للبحث" value={pq} onChange={(e) => setPq(e.target.value)} />
    {!isReturn && <div className="pos-grid" role="list">{products.filter((p) => p.active && (!pq.trim() || p.name.includes(pq.trim()) || p.sku.includes(pq.trim()))).slice(0, 60).map((p) => <button key={p.id} type="button" role="listitem" className="pos-prod" onClick={() => { if (!shift) return setMsg('افتح الوردية الأول'); setMsg(''); setCart((c) => addProduct(c, p)); }}><span className="pos-ph">{p.name.slice(0, 1)}</span><b>{p.name}</b><em>{fmt(p.price, ctx.currency)}</em></button>)}</div>}
    <div className="row"><label><input type="checkbox" checked={isReturn} onChange={(e) => {setIsReturn(e.target.checked);setCart({lines:[]});setPays([]);setReturnInvoiceId('');setReturnLines([]);setReturnQty({});setCustId('');}} /> وضع المرتجع</label>
      <button onClick={() => { if (cart.lines.length) { setHeld([...held, cart]); setCart({ lines: [] }); } else if (held.length) { setCart(held[held.length - 1]); setHeld(held.slice(0, -1)); } }}>{cart.lines.length ? 'تعليق الفاتورة' : `استرجاع معلّقة (${held.length})`}</button></div>
    {isReturn && <div className="card"><h3>اختيار الفاتورة الأصلية</h3><select value={returnInvoiceId} onChange={e=>void loadReturnInvoice(e.target.value)}><option value="">اختر فاتورة بيع من نفس الفرع</option>{returnInvoices.map(x=><option key={x.id} value={x.id}>{x.invoice_no} — {new Date(x.created_at).toLocaleString('ar-EG')} — {fmt(Number(x.total),ctx.currency)}</option>)}</select>{returnLines.length>0&&<><h4>الأصناف المتاحة للمرتجع</h4><table><thead><tr><th>الصنف</th><th>المباع</th><th>مرتجع سابقًا</th><th>المتاح</th><th>كمية الإرجاع</th></tr></thead><tbody>{returnLines.map(x=><tr key={x.id}><td>{x.name}</td><td>{x.qty}</td><td>{x.returned_qty}</td><td>{Math.max(0,x.qty-x.returned_qty)}</td><td><input inputMode="decimal" min="0" max={Math.max(0,x.qty-x.returned_qty)} value={returnQty[x.id]||''} onChange={e=>setReturnQty(v=>({...v,[x.id]:e.target.value}))} placeholder="0"/></td></tr>)}</tbody></table><button type="button" onClick={applyReturnSelection}>تحميل الأصناف المحددة</button></>}</div>}
    {msg && <div className="msg">{msg}</div>}
    <table><thead><tr><th>الصنف</th><th>الكمية</th><th>الإجمالي</th></tr></thead><tbody>{priced.lines.map((l, i) => (<tr key={i}><td>{l.name}</td><td>{isReturn?l.qty:<><button onClick={() => setCart(setQty(cart, i, l.qty - 1))}>−</button> {l.qty} <button onClick={() => setCart(setQty(cart, i, l.qty + 1))}>+</button></>}</td><td>{fmt(Math.round(l.unitPrice * l.qty) - l.discount, ctx.currency)}</td></tr>))}</tbody></table>
    <div className="card"><div className="total">{isReturn ? 'مرتجع ' : ''}{fmt(t.total, ctx.currency)}</div><small>شامل ضريبة {fmt(t.tax, ctx.currency)}</small>
      <div className="row">{METHODS.map(([m, n]) => <button key={m} className={method === m ? 'on' : ''} onClick={() => setMethod(m)}>{n}</button>)}<input inputMode="decimal" value={amt} onChange={(e) => setAmt(e.target.value)} placeholder="المبلغ" /><button onClick={addPay}>إضافة دفعة</button></div>
      {method === 'credit' && <div className="card" style={{ background: 'var(--soft)' }}>
        {cust ? <div className="row"><b>{cust.name}</b><small>الدين الحالي {fmt(cust.balance)}{cust.limit > 0 ? ` من ${fmt(cust.limit)}` : ' (من غير حد)'}</small><button type="button" onClick={() => setCustId('')}>تغيير</button></div> : <>
          <input placeholder="ابحث عن العميل بالاسم أو التليفون" value={custQ} onChange={(e) => setCustQ(e.target.value)} />
          {custs.filter((c) => !custQ.trim() || c.name.includes(custQ.trim()) || (c.phone || '').includes(custQ.trim())).slice(0, 6).map((c) => <button key={c.id} type="button" className="plc" onClick={() => setCustId(c.id)}><span className="tx"><b>{c.name}</b><small>{c.phone || ''}</small></span><span className="bd"><em>{fmt(c.balance)}</em></span></button>)}
          {newC ? <div className="row"><input placeholder="اسم العميل" value={newC.name} onChange={(e) => setNewC({ ...newC, name: e.target.value })} /><input inputMode="tel" placeholder="تليفون" value={newC.phone} onChange={(e) => setNewC({ ...newC, phone: e.target.value })} /><button type="button" className="pay" onClick={addCust}>حفظ العميل</button><button type="button" onClick={() => setNewC(null)}>إلغاء</button></div> : <button type="button" onClick={() => setNewC({ name: custQ, phone: '' })}>+ عميل جديد</button>}</>}
      </div>}
      {pays.map((p, i) => <div key={i}>{METHODS.find((m) => m[0] === p.method)![1]}: {fmt(p.amount)} <button onClick={() => setPays(pays.filter((_, j) => j !== i))}>×</button></div>)}
      <div>المدفوع: {fmt(paid + toMinor(amt || 0))} {st.change > 0 && <b>— الباقي {fmt(st.change)}</b>}</div>
      <button className="pay" disabled={!priced.lines.length} onClick={complete}>إتمام</button></div>
  </div>);
}
