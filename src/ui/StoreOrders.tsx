import { useCallback, useEffect, useState } from 'react';
import { db } from './cloud';
import type { Ctx } from './session';
import Qr from './Qr';

type Order = { id:string; order_no:number; status:string; fulfillment:string; customer_name:string; phone:string; address:string|null; subtotal:number; delivery_fee:number; total:number; driver_id:string|null; payment_status:string; payment_method:string|null; created_at:string; invoice_no?:string|null; invoice_posting_status?:string; inventory_posting_status?:string; items:Array<{id:string;product_name:string;qty:number;unit_price:number;line_total:number}> };
type Driver = { user_id:string; full_name:string|null };
type ReturnRequest = { id:string; order_no:number; customer_name:string; phone:string; payment_status:string; payment_method:string|null; status:string; reason:string; owner_note:string|null; refund_amount:number; refund_reference:string|null; return_invoice_no:string|null; items:Array<{name:string;qty:number;unit_price:number}> };
const money=(n:number,cur:string)=>new Intl.NumberFormat('ar-EG',{style:'currency',currency:cur||'EGP',maximumFractionDigits:2}).format(Number(n||0)/100);
const stateName:Record<string,string>={new:'طلب جديد',preparing:'قيد التجهيز',ready:'جاهز',out:'مع المندوب',delivered:'تم التسليم',cancelled:'ملغي'};
export default function StoreOrders({ctx,screen}:{ctx:Ctx;screen:'store_orders'|'store_driver'}) {
  const driverMode=screen==='store_driver';
  const [orders,setOrders]=useState<Order[]>([]); const [drivers,setDrivers]=useState<Driver[]>([]); const [returns,setReturns]=useState<ReturnRequest[]>([]); const [refundRefs,setRefundRefs]=useState<Record<string,string>>({}); const [qr,setQr]=useState<Record<string,string>>({}); const [msg,setMsg]=useState(''); const [busy,setBusy]=useState(false);
  const load=useCallback(async()=>{
    const {data,error}=await db().rpc(driverMode?'store_driver_orders':'store_manage_orders');
    if(error){setMsg(error.message);return;} setOrders((data||[]) as Order[]);
    if(!driverMode){const [d,r]=await Promise.all([db().rpc('rs_drivers'),db().rpc('store_manage_returns')]);setDrivers((d.data||[]) as Driver[]);if(!r.error)setReturns((r.data||[]) as ReturnRequest[]);else setMsg(r.error.message);}
  },[driverMode]);
  useEffect(()=>{load();const i=setInterval(load,5000);return()=>clearInterval(i);},[load]);
  const act=async(id:string,status:string)=>{setBusy(true);setMsg('');const {error}=await db().rpc('store_set_status',{p_order:id,p_status:status});setBusy(false);if(error)setMsg(error.message);else load();};
  const assign=async(id:string,driver:string)=>{const {error}=await db().rpc('store_assign_driver',{p_order:id,p_driver:driver||null});if(error)setMsg(error.message);else load();};
  const issue=async(id:string)=>{const {data,error}=await db().rpc('store_issue_delivery_qr',{p_order:id});if(error)setMsg(error.message);else setQr(v=>({...v,[id]:(data as any).qr_token}));};
  const reviewReturn=async(id:string,decision:'approve'|'reject')=>{setBusy(true);setMsg('');const {error}=await db().rpc('store_review_return',{p_return:id,p_decision:decision,p_note:null});setBusy(false);if(error)setMsg(error.message);else{setMsg(decision==='approve'?'تم اعتماد المرتجع وتسجيل حركته المخزنية.':'تم رفض طلب الإرجاع.');load();}};
  const confirmRefund=async(id:string)=>{const reference=(refundRefs[id]||'').trim();if(reference.length<3){setMsg('اكتب رقم مرجع الاسترداد بعد تنفيذه فعلياً.');return;}setBusy(true);setMsg('');const {error}=await db().rpc('store_confirm_return_refund',{p_return:id,p_reference:reference});setBusy(false);if(error)setMsg(error.message);else{setMsg('تم تسجيل الاسترداد وترحيل أثره المحاسبي.');setRefundRefs(v=>({...v,[id]:''}));load();}};
  return <div className="pos"><div className="row"><h3>{driverMode?'طلبات التوصيل المعيّنة لي':'طلبات المتجر العام'}</h3><button onClick={load}>تحديث</button></div>{msg&&<div className="msg">{msg}</div>}
    {!driverMode&&<section className="card"><h3>طلبات إرجاع المتجر</h3>{returns.length?returns.map(r=><div className="tile" key={r.id}><div className="row"><b>مرتجع طلب #{r.order_no}</b><span className="chip">{({requested:'بانتظار المراجعة',approved_pending_refund:'بانتظار رد المبلغ',completed:'مكتمل',rejected:'مرفوض'} as Record<string,string>)[r.status]||r.status}</span></div><div>{r.customer_name} · <a href={'tel:'+r.phone} dir="ltr">{r.phone}</a></div><p>السبب: {r.reason}</p><ul>{(r.items||[]).map((it,i)=><li key={i}>{it.qty} × {it.name} — {money(it.unit_price*it.qty,ctx.currency)}</li>)}</ul>{r.refund_amount>0&&<p><b>قيمة المرتجع: {money(r.refund_amount,ctx.currency)}</b></p>}{r.return_invoice_no&&<small>فاتورة المرتجع: {r.return_invoice_no}</small>}{r.status==='requested'&&<div className="row"><button className="pay" disabled={busy} onClick={()=>reviewReturn(r.id,'approve')}>استلام وفحص واعتماد المرتجع</button><button className="danger" disabled={busy} onClick={()=>reviewReturn(r.id,'reject')}>رفض الطلب</button></div>}{r.status==='approved_pending_refund'&&<div className="card"><b>رد المبلغ مطلوب</b><p>نفّذ رد المبلغ فعلياً من بوابة الدفع أو الصندوق أولاً، ثم أدخل رقم مرجع العملية لتسجيلها وترحيل القيد المحاسبي.</p><input dir="ltr" placeholder="رقم مرجع الاسترداد / سند الصندوق" value={refundRefs[r.id]||''} onChange={e=>setRefundRefs(v=>({...v,[r.id]:e.target.value}))}/><button className="pay" disabled={busy} onClick={()=>confirmRefund(r.id)}>تأكيد تسجيل الاسترداد</button></div>}{r.status==='completed'&&<small>تم إكمال المرتجع. {r.refund_reference?`مرجع الاسترداد: ${r.refund_reference}`:'تمت تسوية المديونية محاسبياً.'}</small>}</div>):<small>لا توجد طلبات إرجاع حالياً.</small>}</section>}
    {orders.map(o=><div className="tile" key={o.id}><div className="row"><b>طلب #{o.order_no}</b><span className="chip">{stateName[o.status]||o.status}</span><span className="chip">{o.fulfillment==='delivery'?'توصيل':'استلام'}</span></div>
      <div><b>{o.customer_name}</b> · <a href={'tel:'+o.phone} dir="ltr">{o.phone}</a></div>{o.address&&<div>{o.address}</div>}
      <ul>{(o.items||[]).map(i=><li key={i.id}>{i.qty} × {i.product_name} — {money(i.line_total,ctx.currency)}</li>)}</ul>
      <div className="row"><b>{money(o.total,ctx.currency)}</b><small>{o.payment_status==='paid'?'مدفوع':'الدفع عند الاستلام / غير مدفوع'}</small></div>{o.invoice_no&&<small>فاتورة: {o.invoice_no}</small>}{o.status==='delivered'&&<small>حالة الفاتورة: {o.invoice_posting_status==='posted'?'تم الترحيل':o.invoice_posting_status||'قيد المعالجة'} · المخزون: {o.inventory_posting_status==='posted'?'تم الخصم':o.inventory_posting_status==='insufficient_stock'?'رصيد غير كافٍ':o.inventory_posting_status==='no_warehouse'?'لا يوجد مخزن':'قيد المعالجة'}</small>}
      {!driverMode&&o.status!=='delivered'&&o.status!=='cancelled'&&o.fulfillment==='delivery'&&<select value={o.driver_id||''} onChange={e=>assign(o.id,e.target.value)}><option value="">اختيار المندوب</option>{drivers.map(d=><option key={d.user_id} value={d.user_id}>{d.full_name||d.user_id}</option>)}</select>}
      {!driverMode&&o.status==='new'&&<button className="pay" disabled={busy} onClick={()=>act(o.id,'preparing')}>بدء التجهيز</button>}
      {!driverMode&&o.status==='preparing'&&<button className="pay" disabled={busy} onClick={()=>act(o.id,'ready')}>تجهيز الطلب</button>}
      {!driverMode&&o.status==='ready'&&o.fulfillment==='pickup'&&<button className="pay" disabled={busy} onClick={()=>act(o.id,'delivered')}>تأكيد التسليم عند الاستلام</button>}
      {!driverMode&&o.status==='ready'&&o.fulfillment==='delivery'&&<small>المندوب يستلم الطلب ويبدأ التوصيل من شاشة المندوب.</small>}
      {!driverMode&&o.status==='out'&&<small>بانتظار مسح العميل للفاتورة وتأكيد الاستلام.</small>}
      {driverMode&&o.status==='ready'&&<button className="pay" disabled={busy} onClick={()=>act(o.id,'out')}>استلمت الطلب وخرجت للتوصيل</button>}
      {driverMode&&o.status==='out'&&<><button className="pay" onClick={()=>issue(o.id)}>إصدار QR لتأكيد الاستلام</button>{qr[o.id]&&<div className="card"><Qr text={qr[o.id]} size={210}/><b>اعرض الرمز للعميل ليمسحه من حسابه</b><small>الرمز صالح 15 دقيقة، ويمكن إصدار رمز جديد.</small></div>}</>}
    </div>)}
    {!orders.length&&<div className="card">{driverMode?'لا توجد طلبات توصيل معيّنة لك.':'لا توجد طلبات متجر في الفترة الحالية.'}</div>}
  </div>;
}
