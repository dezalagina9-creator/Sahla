import { useEffect, useState } from 'react';
import { fmt, toMinor } from '../core';
import { db } from './cloud';
import { useLang } from './i18n';
import type { Ctx } from './session';

interface Row { id: string; name: string; fee: number; is_active: boolean }
/** شركات الشحن: صاحب النشاط بيضيف الشركة وتكلفة الشحن بتاعتها، وبتتختار عند تجهيز الطلب */
export default function ShippingCompanies({ ctx }: { ctx: Ctx }) {
  const ar = useLang() === 'ar'; const tid = ctx.profile.tenant_id!; const [rows, setRows] = useState<Row[]>([]); const [name, setName] = useState(''); const [fee, setFee] = useState(''); const [msg, setMsg] = useState('');
  const load = async () => { const { data, error } = await db().from('shipping_companies').select('id,name,fee,is_active').eq('tenant_id', tid).order('name'); if (error) setMsg(error.message); else setRows((data as Row[]) || []); };
  useEffect(() => { load(); }, []);
  const run = async (p: PromiseLike<{ error: { message: string } | null }>) => { const { error } = await p; setMsg(error ? error.message : ''); load(); };
  const add = () => run(db().from('shipping_companies').insert({ tenant_id: tid, name: name.trim(), fee: toMinor(fee || '0') }).then((r) => { if (!r.error) { setName(''); setFee(''); } return r; }));
  return (<div className="pos"><div className="card"><h3>{ar ? 'شركات الشحن' : 'Shipping companies'}</h3><p>{ar ? 'ضيف شركات الشحن اللي بتتعامل معاها وتكلفة الشحن لكل شركة.' : 'Add the carriers you use and what each one charges.'}</p>
    <div className="row"><input placeholder={ar ? 'اسم الشركة' : 'Company name'} value={name} onChange={(e) => setName(e.target.value)} /><input dir="ltr" inputMode="decimal" placeholder={ar ? 'تكلفة الشحن' : 'Shipping fee'} value={fee} onChange={(e) => setFee(e.target.value)} /><button className="pay" disabled={!name.trim()} onClick={add}>{ar ? 'إضافة' : 'Add'}</button></div>{msg && <div className="msg">{msg}</div>}</div>
    {rows.map((r) => <div key={r.id} className="card row"><b>{r.name}</b><span>{fmt(r.fee, ctx.currency)}</span><label style={{ marginInlineStart: 'auto' }}><input type="checkbox" checked={r.is_active} onChange={(e) => run(db().from('shipping_companies').update({ is_active: e.target.checked }).eq('id', r.id))} /> {ar ? 'شغّالة' : 'Active'}</label><button className="danger" onClick={() => window.confirm(ar ? 'حذف؟' : 'Delete?') && run(db().from('shipping_companies').delete().eq('id', r.id))}>×</button></div>)}
    {!rows.length && <div className="msg">{ar ? 'لسه ما ضفتش شركات شحن.' : 'No carriers yet.'}</div>}</div>);
}
