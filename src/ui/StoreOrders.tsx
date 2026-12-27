import { useCallback, useEffect, useState } from 'react';
import { db } from './cloud';
import type { Ctx } from './session';
import Qr from './Qr';

type Order = { id:string; order_no:number; status:string; fulfillment:string; customer_name:string; phone:string; address:string|null; subtotal:number; delivery_fee:number; total:number; driver_id:string|null; payment_status:string; payment_method:string|null; created_at:string; invoice_no?:string|null; invoice_posting_status?:string; inventory_posting_status?:string; items:Array<{id:string;product_name:string;qty:number;unit_price:number;line_total:number}> };
type Driver = { user_id:string; full_name:string|null };
const money=(n:number,cur:string)=>new Intl.NumberFormat('ar-EG',{style:'currency',currency:cur||'EGP',maximumFractionDigits:2}).format(Number(n||0)/100);
const stateName:Record<string,string>={new:'طلب جديد',preparing:'قيد التجهيز',ready:'جاهز',out:'مع المندوب',delivered:'تم التسليم',cancelled:'ملغي'};
export default function StoreOrders({ctx,screen}:{ctx:Ctx;screen:'store_orders'|'store_driver'}) {
  const driverMode=screen==='store_driver';
  const [orders,setOrders]=useState<Order[]>([]); const [drivers,setDrivers]=useState<Driver[]>([]); const [qr,setQr]=useState<Record<string,string>>({}); const [msg,setMsg]=useState(''); const [busy,setBusy]=useState(false);
  const load=useCallback(async()=>{
    const {data,error}=await db().rpc(driverMode?'store_driver_orders':'store_manage_orders');
    if(error){setMsg(error.message);return;} setOrders((data||[]) as Order[]);
    if(!driverMode){const d=await db().rpc('rs_drivers');setDrivers((d.data||[]) as Driver[]);}
  },[driverMode]);
  useEffect(()=>{load();const i=setInterval(load,5000);return()=>clearInterval(i);},[load]);
  const act=async(id:string,status:string)=>{setBusy(true);setMsg('');const {error}=await db().rpc('store_set_status',{p_order:id,p_status:status});setBusy(false);if(error)setMsg(error.message);else load();};
  const assign=async(id:string,driver:string)=>{const {error}=await db().rpc('store_assign_driver',{p_order:id,p_driver:driver||null});if(error)setMsg(error.message);else load();};
  const issue=async(id:string)=>{const {data,error}=await db().rpc('store_issue_delivery_qr',{p_order:id});if(error)setMsg(error.message);else setQr(v=>({...v,[id]:(data as any).qr_token}));};
  return <div className="pos"><div className="row"><h3>{driverMode?'طلبات التوصيل المعيّنة لي':'طلبات المتجر العام'}</h3><button onClick={load}>تحديث</button></div>{msg&&<div className="msg">{msg}</div>}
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
