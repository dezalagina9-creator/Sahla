import { useEffect, useState } from 'react';
import { all } from './db';
import { getShift } from './store';
import { printReceipt, type ReceiptData } from './receipt';
import { fmt } from '../core';
import CameraScanner from './CameraScanner';
import { useWedge } from './useWedge';
export default function Invoices() {
  const [rows, setRows] = useState<(ReceiptData & { shift: string })[]>([]); const [msg, setMsg] = useState(''); const [scan,setScan]=useState(false); const [code,setCode]=useState('');
  useEffect(() => { (async () => { const k = (await all<any>('kv')).filter((x) => String(x.k).startsWith('rcpt:')).map((x) => x.v); setRows(k.reverse()); })(); }, []);
  const printByCode=async(raw:string)=>{const value=raw.trim();const prefix='SAHLA:INV:';if(!value.startsWith(prefix)){setMsg('الباركود ليس باركود فاتورة Sahla.');return;}const no=value.slice(prefix.length);const row=rows.find(x=>x.invoiceNo===no);if(!row){setMsg('الفاتورة غير موجودة في سجل الفواتير المحفوظ على هذا الجهاز.');return;}try{setMsg(await printReceipt(row,false));}catch(e:any){setMsg(e.message);}};
  useWedge((raw)=>{void printByCode(raw);},true);
  return (<div className="pos"><div className="row"><h3>سجل الفواتير وإعادة الطباعة</h3><button type="button" onClick={()=>setScan(v=>!v)}>{scan?'إغلاق الماسح':'مسح باركود فاتورة'}</button><button type="button" onClick={()=>window.print()}>طباعة السجل</button></div>{scan&&<><CameraScanner onCode={printByCode} onClose={()=>setScan(false)}/><input dir="ltr" value={code} onChange={e=>setCode(e.target.value)} placeholder="SAHLA:INV:... امسح أو اكتب الباركود" onKeyDown={e=>{if(e.key==='Enter'){void printByCode(code);setCode('');}}}/></>}{msg && <div className="msg">{msg}</div>}
    <table><thead><tr><th>الفاتورة</th><th>الوقت</th><th>الإجمالي</th><th></th></tr></thead><tbody>{rows.map((r) => <tr key={r.invoiceNo}><td>{r.isReturn ? 'مرتجع ' : ''}{r.invoiceNo}</td><td>{r.at}</td><td>{fmt(r.totals.total, r.currency)}</td><td><button onClick={() => printReceipt(r, false).then(setMsg).catch((e) => setMsg(e.message))}>إعادة طباعة</button></td></tr>)}</tbody></table>{!rows.length && <div>مفيش فواتير.</div>}</div>);
}
