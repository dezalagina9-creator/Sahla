import { useEffect, useState } from 'react';
import { all } from './db';
import type { Ctx } from './session';
import { db } from './cloud';
import { printReceipt, type ReceiptData } from './receipt';
import { fmt } from '../core';
import CameraScanner from './CameraScanner';
import { useWedge } from './useWedge';

type InvoiceRow = ReceiptData & { shift: string; remoteId?: string };
export default function Invoices({ctx}:{ctx:Ctx}) {
  const [rows, setRows] = useState<InvoiceRow[]>([]);
  const [msg, setMsg] = useState('');
  const [scan,setScan]=useState(false);
  const [code,setCode]=useState('');
  const [busy,setBusy]=useState(false);

  const loadRemote = async (invoiceNo:string, id?:string):Promise<InvoiceRow|null> => {
    let query=db().from('invoices').select('id,invoice_no,branch_id,subtotal,discount,tax,total,change_given,is_return,created_at').eq('tenant_id',ctx.profile.tenant_id);
    query=id?query.eq('id',id):query.eq('invoice_no',invoiceNo);
    const head=await query.maybeSingle();
    if(head.error||!head.data) throw new Error(head.error?.message||'الفاتورة غير موجودة في سجل هذا النشاط.');
    const h:any=head.data;
    const [li,pa,br]=await Promise.all([
      db().from('invoice_items').select('product_id,name,qty,unit_price,discount,tax').eq('invoice_id',h.id).order('id'),
      db().from('payments').select('method,amount,ref').eq('invoice_id',h.id),
      db().from('branches').select('name').eq('id',h.branch_id).maybeSingle()
    ]);
    if(li.error||pa.error) throw new Error(li.error?.message||pa.error?.message||'تعذر تحميل تفاصيل الفاتورة.');
    return {
      remoteId:h.id, shift:'', store:'Sahla', branch:br.data?.name||'',
      invoiceNo:h.invoice_no, at:new Date(h.created_at).toLocaleString('ar-EG'),
      cashier:ctx.profile.full_name||'',
      lines:(li.data||[]).map((x:any)=>({productId:x.product_id||'',name:x.name,qty:Number(x.qty),unitPrice:Number(x.unit_price),taxRate:0,discount:Number(x.discount||0)})),
      totals:{subtotal:Number(h.subtotal),discount:Number(h.discount),tax:Number(h.tax),total:Number(h.total)},
      payments:(pa.data||[]).map((x:any)=>({method:x.method,amount:Number(x.amount),ref:x.ref||undefined})),
      change:Number(h.change_given||0),isReturn:!!h.is_return,footer:'',currency:ctx.currency
    };
  };

  const reload = async () => {
    const [kvRows,outboxRows]=await Promise.all([all<any>('kv'),all<any>('outbox')]);
    const legacyOwned=new Set(outboxRows.filter((x:any)=>x.table==='sale'&&x.payload?.tenant_id===ctx.profile.tenant_id).map((x:any)=>String(x.id).replace(/^sale-/,'')));
    const local=kvRows.filter((x:any)=>String(x.k).startsWith('rcpt:')&&(x.v?.tenantId===ctx.profile.tenant_id||(!x.v?.tenantId&&legacyOwned.has(String(x.k).slice(5))))).map((x:any)=>x.v as InvoiceRow).reverse();
    const remote=await db().from('invoices').select('id,invoice_no,branch_id,subtotal,discount,tax,total,change_given,is_return,created_at').eq('tenant_id',ctx.profile.tenant_id).order('created_at',{ascending:false}).limit(500);
    if(remote.error) setMsg('تعذر تحميل سجل الفواتير من الخادم: '+remote.error.message);
    const localNos=new Set(local.map(x=>x.invoiceNo));
    const remoteHeaders=(remote.data||[]).filter((h:any)=>!localNos.has(h.invoice_no));
    const branchIds=[...new Set(remoteHeaders.map((h:any)=>h.branch_id).filter(Boolean))];
    const branchResult=branchIds.length?await db().from('branches').select('id,name').in('id',branchIds):{data:[],error:null};
    if(branchResult.error) setMsg('تعذر تحميل أسماء الفروع: '+branchResult.error.message);
    const branchNames=new Map(((branchResult.data||[]) as any[]).map(b=>[b.id,b.name]));
    const remoteRows:InvoiceRow[]=remoteHeaders.map((h:any)=>({
      remoteId:h.id,shift:'',store:'Sahla',branch:branchNames.get(h.branch_id)||'',invoiceNo:h.invoice_no,
      at:new Date(h.created_at).toLocaleString('ar-EG'),cashier:'',
      lines:[],totals:{subtotal:Number(h.subtotal||0),discount:Number(h.discount||0),tax:Number(h.tax||0),total:Number(h.total||0)},
      payments:[],change:Number(h.change_given||0),isReturn:!!h.is_return,footer:'',currency:ctx.currency
    }));
    setRows([...local,...remoteRows]);
  };

  useEffect(()=>{void reload();},[ctx.profile.tenant_id]);

  const reprint = async (row:InvoiceRow) => {
    setBusy(true);setMsg('');
    try {
      const full=row.remoteId?await loadRemote(row.invoiceNo,row.remoteId):row;
      if(!full) throw new Error('الفاتورة غير متاحة.');
      setMsg(await printReceipt(full,false));
    } catch(e:any) { setMsg(e.message||'تعذرت إعادة طباعة الفاتورة.'); }
    finally { setBusy(false); }
  };

  const printByCode=async(raw:string)=>{
    const value=raw.trim();const prefix='SAHLA:INV:';
    if(!value.startsWith(prefix)){setMsg('الباركود ليس باركود فاتورة Sahla.');return;}
    const no=value.slice(prefix.length);
    let row=rows.find(x=>x.invoiceNo===no);
    try {
      if(!row) row=await loadRemote(no)||undefined;
      if(!row){setMsg('الفاتورة غير موجودة في سجل هذا النشاط.');return;}
      await reprint(row);
    } catch(e:any) { setMsg(e.message||'تعذر العثور على الفاتورة.'); }
  };
  useWedge((raw)=>{void printByCode(raw);},true);

  return (<div className="pos">
    <div className="row"><h3>سجل الفواتير وإعادة الطباعة</h3><button type="button" onClick={()=>setScan(v=>!v)}>{scan?'إغلاق الماسح':'مسح باركود فاتورة'}</button><button type="button" onClick={()=>void reload()}>تحديث السجل</button><button type="button" onClick={()=>window.print()}>طباعة السجل</button></div>
    {scan&&<><CameraScanner onCode={printByCode} onClose={()=>setScan(false)}/><input dir="ltr" value={code} onChange={e=>setCode(e.target.value)} placeholder="SAHLA:INV:... امسح أو اكتب الباركود" onKeyDown={e=>{if(e.key==='Enter'){void printByCode(code);setCode('');}}}/></>}
    {msg && <div className="msg">{msg}</div>}
    <table><thead><tr><th>الفاتورة</th><th>الوقت</th><th>الإجمالي</th><th>المصدر</th><th></th></tr></thead><tbody>{rows.map((r) => <tr key={r.remoteId||r.invoiceNo}><td>{r.isReturn ? 'مرتجع ' : ''}{r.invoiceNo}</td><td>{r.at}</td><td>{fmt(r.totals.total, r.currency)}</td><td>{r.remoteId?'الخادم':'هذا الجهاز'}</td><td><button disabled={busy} onClick={()=>void reprint(r)}>{busy?'جاري التحميل…':'إعادة طباعة'}</button></td></tr>)}</tbody></table>
    {!rows.length && <div>مفيش فواتير.</div>}
  </div>);
}
