import { useEffect, useState } from 'react';
import { fmt, toMinor } from '../core';
import { db } from './cloud';
import type { Ctx } from './session';
interface Row { id: string; name: string; phone: string | null; balance: number } interface Led { id: string; kind: string; delta: number; note: string | null; created_at: string }
const PAGE = 50;
/** الديون: العملاء (ليك فلوس عندهم) والموردين (عليك فلوس ليهم). كل حركة بتتسجّل في دفتر ما بيتعدّلش. */
export default function Debts({ ctx }: { ctx: Ctx }) {
  const [kind, setKind] = useState<'customer' | 'supplier'>('customer'); const [rows, setRows] = useState<Row[]>([]); const [q, setQ] = useState(''); const [more, setMore] = useState(false); const [busy, setBusy] = useState(false);
  const [tot, setTot] = useState<{ receivable: number; payable: number } | null>(null); const [sel, setSel] = useState<Row | null>(null); const [led, setLed] = useState<Led[]>([]); const [amt, setAmt] = useState(''); const [note, setNote] = useState(''); const [msg, setMsg] = useState(''); const [paymentAccounts, setPaymentAccounts] = useState<any[]>([]); const [paymentAccountId, setPaymentAccountId] = useState('');
  const cust = kind === 'customer';
  const load = async (off: number, reset: boolean) => { setBusy(true); const { data } = await db().rpc('nv_party_balances', { p_kind: kind, p_q: q.trim() || null, p_limit: PAGE, p_offset: off }); setBusy(false); const d = (data as Row[]) || []; setRows((r) => (reset ? d : [...r, ...d])); setMore(d.length === PAGE); };
  const totals = async () => { const { data } = await db().rpc('nv_debt_totals'); setTot((data as any) || null); };
  useEffect(() => { totals(); (async () => { const seeded = await db().rpc('finance_ensure_chart'); if (seeded.error) return; const { data } = await db().from('finance_accounts').select('id,code,name,parent_id').order('code'); const rows = data || []; const parent = rows.find((a: any) => a.code === '1100')?.id; const choices = rows.filter((a: any) => a.code === '1110' || a.code === '1120' || a.parent_id === parent); setPaymentAccounts(choices); setPaymentAccountId(choices.find((a: any) => a.code === '1110')?.id || ''); })(); }, []);
  useEffect(() => { setSel(null); const id = setTimeout(() => load(0, true), 250); return () => clearTimeout(id); }, [kind, q]);
  const open = async (r: Row) => { setSel(r); setMsg(''); setAmt(''); setNote(''); const { data } = await db().from('party_ledger').select('id,kind,delta,note,created_at').eq('party_kind', kind).eq('party_id', r.id).order('created_at', { ascending: false }).limit(20); setLed((data as Led[]) || []); };
  const add = async (k: 'credit' | 'payment') => {
    if (!sel) return; const m = toMinor(amt); if (!(m > 0)) return setMsg('اكتب مبلغ صح');
    const { error } = await db().rpc('finance_record_party_movement', { p_party_kind: kind, p_party_id: sel.id, p_kind: k, p_amount: m, p_note: note.trim() || null, p_payment_account_id: k === 'payment' ? (paymentAccountId || null) : null, p_branch_id: null });
    if (error) return setMsg(error.message); const nr = { ...sel, balance: sel.balance + (k === 'credit' ? m : -m) }; setRows((r) => r.map((x) => (x.id === nr.id ? nr : x))); totals(); open(nr);
  };
  const lbl = (b: number) => (b > 0 ? (cust ? 'ليك عنده' : 'عليك له') : b < 0 ? (cust ? 'ليه عندك (دفع زيادة)' : 'ليك عنده (دفعت زيادة)') : 'مفيش رصيد');
  return (<div className="card"><h3>الديون (الآجل)</h3>
    {tot && <div className="row"><b>الفلوس اللي بره عند العملاء: {fmt(tot.receivable)}</b><b>الديون اللي علينا للموردين: {fmt(tot.payable)}</b></div>}
    <div className="row"><button className={cust ? 'on' : ''} onClick={() => setKind('customer')}>العملاء (ليك)</button><button className={!cust ? 'on' : ''} onClick={() => setKind('supplier')}>الموردين (عليك)</button></div>
    <small>ضيف العملاء والموردين من شاشة «العملاء والموردين». كل حركة آجل أو تحصيل أو سداد تُرحّل تلقائياً إلى دفتر الأستاذ.</small>
    <input placeholder="بحث بالاسم" value={q} onChange={(e) => setQ(e.target.value)} />
    {rows.map((r) => <button key={r.id} type="button" className="plc" onClick={() => open(r)}><span className="tx"><b>{r.name}</b><small>{r.phone || ''}</small></span><span className="bd"><b>{fmt(Math.abs(r.balance))}</b><em className={r.balance > 0 ? '' : 'ok'}>{lbl(r.balance)}</em></span></button>)}
    {!rows.length && !busy && <small>مفيش {cust ? 'عملاء' : 'موردين'} لسه.</small>}{more && <button type="button" disabled={busy} onClick={() => load(rows.length, false)}>عرض المزيد</button>}
    {sel && <div className="card" style={{ background: 'var(--soft)' }}><h4>{sel.name}: {fmt(Math.abs(sel.balance))} ({lbl(sel.balance)})</h4>
      <div className="row"><input inputMode="decimal" placeholder="المبلغ" value={amt} onChange={(e) => setAmt(e.target.value)} /><input placeholder="ملاحظة (رقم فاتورة…)" value={note} onChange={(e) => setNote(e.target.value)} />{paymentAccounts.length > 0 && <select value={paymentAccountId} onChange={(e) => setPaymentAccountId(e.target.value)}><option value="">الخزينة افتراضياً</option>{paymentAccounts.map((a) => <option key={a.id} value={a.id}>{a.code} · {a.name}</option>)}</select>}
        <button className="pay" onClick={() => add('credit')}>{cust ? 'بيع آجل جديد' : 'شراء آجل جديد'}</button><button onClick={() => add('payment')}>{cust ? 'تحصيل دفعة' : 'سداد دفعة'}</button></div>
      {msg && <div className="msg">{msg}</div>}{led.map((l) => <div key={l.id} className="prow"><span>{new Date(l.created_at).toLocaleDateString('ar-EG')} · {l.note?.includes('إشعار خصم مرتجع مشتريات') ? 'إشعار خصم' : l.kind === 'credit' ? 'آجل' : 'دفعة'} {l.note && <small>{l.note}</small>}</span><b>{l.delta > 0 ? '+' : '−'}{fmt(Math.abs(l.delta))}</b></div>)}</div>}</div>);
}
