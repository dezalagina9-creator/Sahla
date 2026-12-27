import { useEffect, useState } from 'react';
import { fmt } from '../core';
import { db } from './cloud';
import type { Ctx } from './session';

interface ReturnLine {
  id: string; product_id: string; product_name: string; qty: number;
  unit_cost: number; returned_qty: number; returnable_qty: number;
}
interface ReturnOrder {
  id: string; purchase_order_id: string; created_at: string; supplier_id: string;
  supplier_name: string; warehouse_id: string; warehouse_name: string;
  total: number; pay_kind: string; lines: ReturnLine[];
}
interface ReturnRecord {
  id: string; return_no: string; supplier_name: string; warehouse_name: string;
  total: number; created_at: string; note: string | null;
  lines: { product_name: string; qty: number; line_total: number }[];
}
export default function PurchaseReturns({ ctx }: { ctx: Ctx }) {
  const [orders, setOrders] = useState<ReturnOrder[]>([]);
  const [returns, setReturns] = useState<ReturnRecord[]>([]);
  const [selected, setSelected] = useState('');
  const [quantities, setQuantities] = useState<Record<string, string>>({});
  const [note, setNote] = useState('');
  const [msg, setMsg] = useState('');
  const [busy, setBusy] = useState(false);
  const [requestKey, setRequestKey] = useState(() => crypto.randomUUID());
  const load = async () => {
    const { data, error } = await db().rpc('nv_manage_purchase_returns');
    if (error) { setMsg(error.message); return; }
    const d = (data || {}) as { orders?: ReturnOrder[]; returns?: ReturnRecord[] };
    setOrders(d.orders || []); setReturns(d.returns || []);
    setSelected((current) => current && (d.orders || []).some((x) => x.id === current) ? current : (d.orders || [])[0]?.id || '');
  };
  useEffect(() => { load(); }, []);
  const order = orders.find((x) => x.id === selected) || null;
  const total = order ? order.lines.reduce((sum, line) => sum + Math.round(Math.max(0, Number(quantities[line.id]) || 0) * Number(line.unit_cost)), 0) : 0;
  const submit = async () => {
    if (!order) return setMsg('اختار أمر شراء مستلم.');
    const items = order.lines.filter((line) => Number(quantities[line.id]) > 0).map((line) => ({
      purchase_line_id: line.id, qty: Number(quantities[line.id])
    }));
    if (!items.length) return setMsg('اكتب كمية مرتجعة لصنف واحد على الأقل.');
    for (const item of items) {
      const line = order.lines.find((x) => x.id === item.purchase_line_id)!;
      if (!Number.isFinite(item.qty) || item.qty <= 0 || item.qty > Number(line.returnable_qty)) {
        return setMsg('راجع الكميات: الكمية المرتجعة لا تتجاوز الكمية المتاحة من أمر الشراء.');
      }
    }
    setBusy(true); setMsg('');
    const { data, error } = await db().rpc('nv_return_purchase', {
      p_po: order.id, p_lines: items, p_note: note.trim() || null, p_request_key: requestKey
    });
    setBusy(false);
    if (error) return setMsg(error.message);
    const result = data as any;
    setMsg(result?.duplicate ? 'المرتجع ده اتسجل بالفعل.' : 'تم إصدار إشعار الخصم ' + (result?.return_no || '') + ' بقيمة ' + fmt(Number(result?.total || total), ctx.currency) + '. اتخصم من رصيد المورد واتعكس من المخزون.');
    setQuantities({}); setNote(''); setRequestKey(crypto.randomUUID());
    await load();
  };
  return (<div className="card">
    <h4>مرتجعات المشتريات وإشعارات الخصم</h4>
    <p>المرتجع بيقلل رصيد المورد ويخصم الكمية من المخزن بسعر تكلفتها وقت الشراء. الإجراء ده إشعار خصم للمورد، مش تحويل نقدي.</p>
    {msg && <div className="msg" onClick={() => setMsg('')}>{msg}</div>}
    <label>أمر الشراء المستلم
      <select value={selected} onChange={(e) => { setSelected(e.target.value); setQuantities({}); }}>
        <option value="">— اختار أمر شراء —</option>
        {orders.map((o) => <option key={o.id} value={o.id}>{o.supplier_name} · {new Date(o.created_at).toLocaleDateString('ar-EG')} · {o.id.slice(0, 8)} · {o.warehouse_name}</option>)}
      </select>
    </label>
    {order && <>
      <div className="row"><b>المورد: {order.supplier_name}</b><span>المخزن: {order.warehouse_name}</span><span>قيمة الأمر: {fmt(Number(order.total), ctx.currency)}</span></div>
      <table><thead><tr><th>الصنف</th><th>المستلم</th><th>مرتجع سابق</th><th>متاح للمرتجع</th><th>تكلفة الوحدة</th><th>الكمية المرتجعة</th></tr></thead>
        <tbody>{order.lines.map((line) => <tr key={line.id}>
          <td>{line.product_name}</td><td>{Number(line.qty)}</td><td>{Number(line.returned_qty)}</td><td>{Number(line.returnable_qty)}</td>
          <td>{fmt(Number(line.unit_cost), ctx.currency)}</td>
          <td><div className="row"><input style={{ width: 88 }} inputMode="decimal" min="0" max={line.returnable_qty} step="0.001" disabled={Number(line.returnable_qty) <= 0} value={quantities[line.id] || ''} onChange={(e) => setQuantities((x) => ({ ...x, [line.id]: e.target.value }))} /><button type="button" disabled={Number(line.returnable_qty) <= 0} onClick={() => setQuantities((x) => ({ ...x, [line.id]: String(line.returnable_qty) }))}>الكل</button></div></td>
        </tr>)}</tbody></table>
      <div className="row"><input placeholder="سبب / ملاحظة المرتجع (اختياري)" value={note} onChange={(e) => setNote(e.target.value)} /><b>إجمالي إشعار الخصم: {fmt(total, ctx.currency)}</b><button className="pay" disabled={busy || total <= 0} onClick={submit}>{busy ? 'جاري الترحيل…' : 'اعتماد المرتجع وترحيله'}</button></div>
    </>}
    {!orders.length && <small>مفيش أوامر شراء مستلمة قابلة للمرتجع حالياً.</small>}
    <h4>آخر إشعارات الخصم</h4>
    {!returns.length ? <small>لا توجد مرتجعات مشتريات مسجلة.</small> : <table><thead><tr><th>رقم الإشعار</th><th>التاريخ</th><th>المورد</th><th>المخزن</th><th>القيمة</th><th>الأصناف</th></tr></thead><tbody>
      {returns.map((r) => <tr key={r.id}><td>{r.return_no}</td><td>{new Date(r.created_at).toLocaleDateString('ar-EG')}</td><td>{r.supplier_name}</td><td>{r.warehouse_name}</td><td>{fmt(Number(r.total), ctx.currency)}</td><td>{r.lines.map((x) => x.product_name + ' × ' + x.qty).join('، ')}</td></tr>)}
    </tbody></table>}
  </div>);
}
