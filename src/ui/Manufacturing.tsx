import { useEffect, useMemo, useState } from 'react';
import { db } from './cloud';
import { fmt, toMinor } from '../core';
import type { Ctx } from './session';

type BomItemForm = { product_id: string; qty_per_unit: string; scrap_pct: string };
type BomForm = { id: string; name: string; finished_product_id: string; notes: string; items: BomItemForm[] };
type OrderForm = { bom_id: string; branch_id: string; raw_warehouse_id: string; finished_warehouse_id: string; planned_qty: string; due_at: string; notes: string };
const blankBom = (): BomForm => ({ id: '', name: '', finished_product_id: '', notes: '', items: [{ product_id: '', qty_per_unit: '1', scrap_pct: '0' }] });
const blankOrder = (branch = ''): OrderForm => ({ bom_id: '', branch_id: branch, raw_warehouse_id: '', finished_warehouse_id: '', planned_qty: '1', due_at: '', notes: '' });
const STATUS: Record<string, string> = { draft: 'مسودة', approved: 'معتمد', in_progress: 'قيد الإنتاج', completed: 'مكتمل', cancelled: 'ملغي' };

export default function Manufacturing({ ctx, screen }: { ctx: Ctx; screen: 'manufacturing' | 'manufacturing_bom' }) {
  const tid = ctx.profile.tenant_id!;
  const [boms, setBoms] = useState<any[]>([]);
  const [orders, setOrders] = useState<any[]>([]);
  const [products, setProducts] = useState<any[]>([]);
  const [warehouses, setWarehouses] = useState<any[]>([]);
  const [bomForm, setBomForm] = useState<BomForm>(blankBom);
  const [orderForm, setOrderForm] = useState<OrderForm>(() => blankOrder(ctx.branches[0]?.id || ''));
  const [completeOrder, setCompleteOrder] = useState<any>(null);
  const [completeForm, setCompleteForm] = useState({ produced_qty: '1', labor_cost: '0', other_cost: '0', payment_account_id: '' });
  const [completeMaterials, setCompleteMaterials] = useState<{ product_id: string; qty_used: string }[]>([]);
  const [paymentAccounts, setPaymentAccounts] = useState<any[]>([]);
  const [msg, setMsg] = useState('');
  const [busy, setBusy] = useState('');
  const [editingBom, setEditingBom] = useState(false);
  const [mode, setMode] = useState<'orders' | 'boms'>(screen === 'manufacturing_bom' ? 'boms' : 'orders');
  const canManage = ['cfo', 'branch_manager'].includes(ctx.profile.role as string);
  const profileScreens = ctx.profile.screens as string[] | null;
  const canBoms = !profileScreens || profileScreens.includes('manufacturing_bom');
  const canOrders = !profileScreens || profileScreens.includes('manufacturing');

  const load = async () => {
    setMsg('');
    const [b, o, pay, p, w] = await Promise.all([
      (canBoms || canOrders) ? db().rpc('mfg_list_boms') : Promise.resolve({ data: [], error: null }),
      canOrders ? db().rpc('mfg_list_orders', { p_limit: 150 }) : Promise.resolve({ data: [], error: null }),
      canOrders ? db().rpc('mfg_list_payment_accounts') : Promise.resolve({ data: [], error: null }),
      db().from('products').select('id,name,sku,unit,cost').eq('tenant_id', tid).eq('is_active', true).order('name').limit(2000),
      db().from('warehouses').select('id,name,kind,branch_id').eq('tenant_id', tid).order('name')
    ]);
    if (b.error) setMsg('تعذر تحميل قوائم المواد: ' + b.error.message); else setBoms((b.data || []) as any[]);
    if (o.error) setMsg('تعذر تحميل أوامر الإنتاج: ' + o.error.message); else setOrders((o.data || []) as any[]);
    if (pay.error) setMsg('تعذر تحميل حسابات السداد: ' + pay.error.message); else setPaymentAccounts((pay.data || []) as any[]);
    if (p.error) setMsg('تعذر تحميل الأصناف: ' + p.error.message); else setProducts((p.data || []) as any[]);
    if (w.error) setMsg('تعذر تحميل المخازن: ' + w.error.message); else setWarehouses((w.data || []) as any[]);
  };
  useEffect(() => { void load(); }, [tid, canBoms, canOrders]);

  const activeBoms = useMemo(() => boms.filter(b => b.is_active), [boms]);
  const componentChoices = products.filter(p => p.id !== bomForm.finished_product_id);
  const orderWarehouses = useMemo(() => warehouses.filter(w =>
    !['damaged', 'transit', 'returns'].includes(w.kind) &&
    (w.branch_id === (orderForm.branch_id || null) || (ctx.profile.role === 'cfo' && !!orderForm.branch_id && w.branch_id === null))
  ), [warehouses, orderForm.branch_id, ctx.profile.role]);
  const branchLabel = (id: string | null) => ctx.branches.find(b => b.id === id)?.name || (id ? 'فرع' : 'بدون فروع');

  const addBomItem = () => setBomForm(v => ({ ...v, items: [...v.items, { product_id: '', qty_per_unit: '1', scrap_pct: '0' }] }));
  const updateBomItem = (index: number, patch: Partial<BomItemForm>) => setBomForm(v => ({ ...v, items: v.items.map((x, i) => i === index ? { ...x, ...patch } : x) }));
  const removeBomItem = (index: number) => setBomForm(v => ({ ...v, items: v.items.filter((_, i) => i !== index) }));

  const saveBom = async () => {
    if (!canBoms) return setMsg('ليس لديك صلاحية تعديل قوائم المواد.');
    if (!bomForm.name.trim() || !bomForm.finished_product_id) return setMsg('اكتب اسم قائمة المواد واختر المنتج التام.');
    if (!bomForm.items.length || bomForm.items.some(i => !i.product_id || !(Number(i.qty_per_unit) > 0) || Number(i.scrap_pct) < 0 || Number(i.scrap_pct) > 100)) return setMsg('راجع الخامات والكميات ونسبة الهالك في كل سطر.');
    if (bomForm.items.some(i => i.product_id === bomForm.finished_product_id)) return setMsg('لا يمكن استخدام المنتج التام كخامة في نفس القائمة.');
    if (new Set(bomForm.items.map(i => i.product_id)).size !== bomForm.items.length) return setMsg('لا تكرر نفس الخامة في القائمة؛ اجمعها في سطر واحد.');
    setBusy('bom');
    const { data, error } = await db().rpc('mfg_save_bom', {
      p_bom_id: bomForm.id || null, p_name: bomForm.name.trim(), p_finished_product_id: bomForm.finished_product_id,
      p_items: bomForm.items.map(i => ({ product_id: i.product_id, qty_per_unit: Number(i.qty_per_unit), scrap_pct: Number(i.scrap_pct || 0) })),
      p_notes: bomForm.notes.trim() || null, p_is_active: true
    });
    setBusy('');
    if (error) return setMsg(error.message);
    setMsg('تم حفظ قائمة المواد — الإصدار ' + String((data as any)?.version || '1') + '.');
    setBomForm(blankBom()); setEditingBom(false); await load();
  };
  const editBom = (bom: any) => {
    if (!canBoms) return;
    setBomForm({ id: bom.id, name: bom.name, finished_product_id: bom.finished_product_id, notes: bom.notes || '', items: (bom.items || []).map((i: any) => ({ product_id: i.product_id, qty_per_unit: String(i.qty_per_unit), scrap_pct: String(i.scrap_pct || 0) })) });
    setEditingBom(true); setMode('boms'); setMsg('تعديل القائمة ينشئ إصداراً جديداً؛ أوامر الإنتاج السابقة تحتفظ بنسخة الخامات.');
  };
  const deactivateBom = async (bom: any) => {
    if (!canBoms) return;
    if (!window.confirm('إيقاف قائمة المواد؟ لن تظهر في أوامر الإنتاج الجديدة، ولن تتأثر الأوامر السابقة.')) return;
    setBusy(bom.id);
    const { error } = await db().rpc('mfg_save_bom', { p_bom_id: bom.id, p_name: bom.name, p_finished_product_id: bom.finished_product_id, p_items: (bom.items || []).map((i: any) => ({ product_id: i.product_id, qty_per_unit: Number(i.qty_per_unit), scrap_pct: Number(i.scrap_pct || 0) })), p_notes: bom.notes || null, p_is_active: false });
    setBusy('');
    setMsg(error ? error.message : 'تم إيقاف القائمة.');
    if (!error) await load();
  };

  const createOrder = async () => {
    if (!orderForm.bom_id || !(Number(orderForm.planned_qty) > 0) || !orderForm.raw_warehouse_id || !orderForm.finished_warehouse_id) return setMsg('اختار قائمة المواد والمخزنين واكتب كمية إنتاج صحيحة.');
    if (ctx.hasBranches && !orderForm.branch_id) return setMsg('اختار الفرع لأمر الإنتاج.');
    setBusy('create-order');
    const { data, error } = await db().rpc('mfg_create_order', {
      p_bom_id: orderForm.bom_id, p_branch_id: orderForm.branch_id || null,
      p_raw_warehouse_id: orderForm.raw_warehouse_id, p_finished_warehouse_id: orderForm.finished_warehouse_id,
      p_planned_qty: Number(orderForm.planned_qty), p_due_at: orderForm.due_at ? new Date(orderForm.due_at).toISOString() : null,
      p_notes: orderForm.notes.trim() || null
    });
    setBusy('');
    if (error) return setMsg(error.message);
    setMsg('تم إنشاء أمر الإنتاج ' + String((data as any)?.order_no || '') + ' كمسودة. راجع الخامات ثم اعتمده.');
    setOrderForm(blankOrder(ctx.branches[0]?.id || '')); await load();
  };
  const orderAction = async (order: any, action: 'approve' | 'start' | 'cancel') => {
    if (action === 'cancel' && !window.confirm('إلغاء أمر الإنتاج قبل بدء الصرف؟')) return;
    setBusy(order.id);
    const fn = action === 'approve' ? 'mfg_approve_order' : action === 'start' ? 'mfg_start_order' : 'mfg_cancel_order';
    const args = action === 'cancel' ? { p_order_id: order.id, p_reason: 'إلغاء من شاشة أوامر الإنتاج' } : { p_order_id: order.id };
    const { error } = await db().rpc(fn, args);
    setBusy('');
    if (error) return setMsg(error.message);
    setMsg(action === 'approve' ? 'تم اعتماد أمر الإنتاج.' : action === 'start' ? 'بدأ الإنتاج وتم صرف الخامات من المخزن.' : 'تم إلغاء المسودة/الأمر المعتمد.');
    await load();
  };
  const openComplete = (order: any) => {
    setCompleteOrder(order);
    setCompleteMaterials((order.items || []).map((i: any) => ({ product_id: i.product_id, qty_used: String(i.qty_issued || 0) })));
    setCompleteForm({ produced_qty: String(order.planned_qty), labor_cost: '0', other_cost: '0', payment_account_id: paymentAccounts.find(a => a.code === '1110')?.id || paymentAccounts[0]?.id || '' });
  };
  const finishOrder = async () => {
    if (!completeOrder || !(Number(completeForm.produced_qty) > 0) || Number(completeForm.produced_qty) > Number(completeOrder.planned_qty)) return setMsg('كمية المنتج التام يجب أن تكون أكبر من صفر ولا تتجاوز الكمية المخططة.');
    if (completeMaterials.some(m => Number(m.qty_used) < 0)) return setMsg('كمية الخامات المستخدمة لا يمكن أن تكون سالبة.');
    setBusy(completeOrder.id);
    const { data, error } = await db().rpc('mfg_complete_order', {
      p_order_id: completeOrder.id,
      p_material_actual: completeMaterials.map(m => ({ product_id: m.product_id, qty_used: Number(m.qty_used) })),
      p_produced_qty: Number(completeForm.produced_qty),
      p_labor_cost: toMinor(completeForm.labor_cost || '0'), p_other_cost: toMinor(completeForm.other_cost || '0'),
      p_other_payment_account_id: completeForm.payment_account_id || null
    });
    setBusy('');
    if (error) return setMsg(error.message);
    setMsg('اكتمل الإنتاج. التكلفة الإجمالية: ' + fmt(Number((data as any)?.total_cost || 0), ctx.currency) + '، وتكلفة الوحدة: ' + fmt(Number((data as any)?.unit_cost || 0), ctx.currency) + ((data as any)?.journal_id ? ' — تم ترحيل قيد المخزون والإنتاج تلقائياً.' : ' — لا توجد تكلفة لترحيلها.'));
    setCompleteOrder(null); await load();
  };

  if (!canManage) return <div className="card">ليس لديك صلاحية إدارة التصنيع.</div>;
  return <div className="pos">
    <div className="row"><h3>إدارة التصنيع والإنتاج</h3><span style={{ flex: 1 }} /><button type="button" onClick={() => void load()}>تحديث</button></div>
    <p>قائمة المواد تحدد استهلاك الخامات لكل وحدة. عند بدء الأمر تُصرف الخامات، وعند الإتمام تُسجل الكميات المستخدمة فعلياً وتُعاد الخامات غير المستخدمة، ويُضاف المنتج التام للمخزون مع قيد محاسبي للتكلفة.</p>
    {msg && <div className="msg" onClick={() => setMsg('')}>{msg}</div>}
    <div className="row">{canOrders && <button type="button" className={mode === 'orders' ? 'pay' : ''} onClick={() => setMode('orders')}>أوامر الإنتاج ({orders.length})</button>}{canBoms && <button type="button" className={mode === 'boms' ? 'pay' : ''} onClick={() => setMode('boms')}>قوائم المواد ({boms.length})</button>}</div>

    {mode === 'boms' && canBoms && <>
      <section className="card">
        <div className="row"><h4>{editingBom ? 'تعديل قائمة المواد' : 'قائمة مواد جديدة (BOM)'}</h4><span style={{ flex: 1 }} />{editingBom && <button type="button" onClick={() => { setBomForm(blankBom()); setEditingBom(false); }}>إلغاء التعديل</button>}</div>
        <label>اسم القائمة<input value={bomForm.name} onChange={e => setBomForm(v => ({ ...v, name: e.target.value }))} placeholder="مثال: تصنيع كرسي موديل A" /></label>
        <label>المنتج التام<select value={bomForm.finished_product_id} onChange={e => setBomForm(v => ({ ...v, finished_product_id: e.target.value, items: v.items.map(i => i.product_id === e.target.value ? { ...i, product_id: '' } : i) }))}><option value="">اختر المنتج التام</option>{products.map(p => <option key={p.id} value={p.id}>{p.name} · {p.sku}</option>)}</select></label>
        <h4>الخامات لكل وحدة منتج</h4>
        {bomForm.items.map((item, index) => <div className="row" key={index}>
          <select value={item.product_id} onChange={e => updateBomItem(index, { product_id: e.target.value })}><option value="">اختر الخامة</option>{componentChoices.map(p => <option key={p.id} value={p.id}>{p.name} · {p.sku}</option>)}</select>
          <label>الكمية<input type="number" min="0.0001" step="0.0001" value={item.qty_per_unit} onChange={e => updateBomItem(index, { qty_per_unit: e.target.value })} /></label>
          <label>هالك %<input type="number" min="0" max="100" step="0.1" value={item.scrap_pct} onChange={e => updateBomItem(index, { scrap_pct: e.target.value })} /></label>
          <button type="button" disabled={bomForm.items.length === 1} onClick={() => removeBomItem(index)}>حذف</button>
        </div>)}
        <button type="button" onClick={addBomItem}>إضافة خامة</button>
        <textarea placeholder="ملاحظات التشغيل / المواصفات" value={bomForm.notes} onChange={e => setBomForm(v => ({ ...v, notes: e.target.value }))} />
        <button type="button" className="pay" disabled={busy === 'bom'} onClick={() => void saveBom()}>{busy === 'bom' ? 'جاري الحفظ…' : 'حفظ قائمة المواد'}</button>
      </section>
      <section className="card"><h4>قوائم المواد المسجلة</h4>{boms.length === 0 ? <small>لا توجد قوائم مواد بعد.</small> : boms.map(b => <div className="card" key={b.id}>
        <div className="row"><b>{b.name}</b><span className="chip">{b.is_active ? 'نشطة' : 'موقوفة'} · إصدار {b.version}</span><span style={{ flex: 1 }} /><button type="button" onClick={() => editBom(b)}>تعديل / إصدار جديد</button>{b.is_active && <button type="button" disabled={busy === b.id} onClick={() => void deactivateBom(b)}>إيقاف</button>}</div>
        <p>المنتج التام: <b>{b.finished_product_name}</b> · {b.items?.length || 0} خامة</p>
        <table><thead><tr><th>الخامة</th><th>الكمية لكل وحدة</th><th>هالك %</th></tr></thead><tbody>{(b.items || []).map((i: any) => <tr key={i.product_id}><td>{i.product_name}</td><td>{i.qty_per_unit} {i.unit}</td><td>{i.scrap_pct}%</td></tr>)}</tbody></table>
      </div>)}</section>
    </>}

    {mode === 'orders' && canOrders && <>
      <section className="card">
        <h4>إنشاء أمر إنتاج</h4>
        <label>قائمة المواد<select value={orderForm.bom_id} onChange={e => setOrderForm(v => ({ ...v, bom_id: e.target.value }))}><option value="">اختر قائمة مواد نشطة</option>{activeBoms.map(b => <option key={b.id} value={b.id}>{b.name} — {b.finished_product_name}</option>)}</select></label>
        {ctx.hasBranches && <label>الفرع<select value={orderForm.branch_id} onChange={e => setOrderForm(v => ({ ...v, branch_id: e.target.value, raw_warehouse_id: '', finished_warehouse_id: '' }))}><option value="">اختر الفرع</option>{ctx.branches.map(b => <option key={b.id} value={b.id}>{b.name}</option>)}</select></label>}
        <div className="row"><label>مخزن الخامات<select value={orderForm.raw_warehouse_id} onChange={e => setOrderForm(v => ({ ...v, raw_warehouse_id: e.target.value }))}><option value="">اختر مخزن الخامات</option>{orderWarehouses.map(w => <option key={w.id} value={w.id}>{w.name}</option>)}</select></label><label>مخزن المنتج التام<select value={orderForm.finished_warehouse_id} onChange={e => setOrderForm(v => ({ ...v, finished_warehouse_id: e.target.value }))}><option value="">اختر مخزن المنتج التام</option>{orderWarehouses.map(w => <option key={w.id} value={w.id}>{w.name}</option>)}</select></label></div>
        <div className="row"><label>الكمية المخططة<input type="number" min="0.0001" step="0.0001" value={orderForm.planned_qty} onChange={e => setOrderForm(v => ({ ...v, planned_qty: e.target.value }))} /></label><label>موعد التسليم المستهدف<input type="datetime-local" value={orderForm.due_at} onChange={e => setOrderForm(v => ({ ...v, due_at: e.target.value }))} /></label></div>
        <textarea placeholder="ملاحظات أمر الإنتاج" value={orderForm.notes} onChange={e => setOrderForm(v => ({ ...v, notes: e.target.value }))} />
        <button type="button" className="pay" disabled={busy === 'create-order' || !activeBoms.length} onClick={() => void createOrder()}>{busy === 'create-order' ? 'جاري الإنشاء…' : 'إنشاء أمر إنتاج كمسودة'}</button>
      </section>
      <section className="card"><h4>أوامر الإنتاج ({orders.length})</h4>{orders.length === 0 ? <small>لا توجد أوامر إنتاج مسجلة بعد.</small> : <table><thead><tr><th>الأمر</th><th>المنتج</th><th>الفرع / المخازن</th><th>المخطط / المنتج</th><th>الحالة</th><th>التكلفة</th><th>الإجراءات</th></tr></thead><tbody>{orders.map(o => <tr key={o.id}>
        <td><b>{o.order_no}</b><br /><small>{o.due_at ? 'مطلوب ' + new Date(o.due_at).toLocaleDateString('ar-EG') : 'بدون موعد'}</small></td>
        <td>{o.finished_product_name}<br /><small>{o.bom_name}</small></td>
        <td>{branchLabel(o.branch_id)}<br /><small>خامات: {o.raw_warehouse_name} → تام: {o.finished_warehouse_name}</small></td>
        <td>{o.planned_qty} / {o.produced_qty} {o.finished_unit}</td>
        <td><span className="chip">{STATUS[o.status] || o.status}</span></td>
        <td>{fmt(Number(o.total_cost || o.material_cost || 0), ctx.currency)}<br /><small>تكلفة الوحدة: {fmt(Number(o.unit_cost || 0), ctx.currency)}</small><br /><small>{o.entry_no ? 'قيد: ' + o.entry_no : 'لم يرحّل بعد'}</small></td>
        <td><div className="row">{o.status === 'draft' && <><button type="button" disabled={busy === o.id} onClick={() => void orderAction(o, 'approve')}>اعتماد</button><button type="button" disabled={busy === o.id} onClick={() => void orderAction(o, 'cancel')}>إلغاء</button></>}{o.status === 'approved' && <><button type="button" className="pay" disabled={busy === o.id} onClick={() => void orderAction(o, 'start')}>بدء وصرف الخامات</button><button type="button" disabled={busy === o.id} onClick={() => void orderAction(o, 'cancel')}>إلغاء</button></>}{o.status === 'in_progress' && <button type="button" className="pay" onClick={() => openComplete(o)}>تسجيل الإنتاج التام</button>}</div></td>
      </tr>)}</tbody></table>}
      {orders.some(o => o.status === 'in_progress') && <div className="msg">بعد بدء صرف الخامات لا يمكن إلغاء الأمر من هذه الشاشة؛ سجّل كمية المنتج التام الفعلية حتى تظهر تكلفة الهالك ضمن تكلفة الوحدة.</div>}
      </section>
    </>}

    {completeOrder && <div className="modal-bg" role="dialog" aria-modal="true"><div className="modal-card"><h3>إتمام أمر الإنتاج {completeOrder.order_no}</h3><p>سجّل الاستهلاك الفعلي لكل خامة. سيتم إرجاع الفائض للمخزن، وصرف أي زيادة بعد فحص الرصيد، ثم ترحيل تكلفة المنتج التام محاسبياً.</p>
      {completeMaterials.map(m => { const item = (completeOrder.items || []).find((i: any) => i.product_id === m.product_id); return <div className="row" key={m.product_id}><span>{item?.product_name || 'خامة'} · المصروف {item?.qty_issued || 0}</span><label>المستخدم فعلياً<input type="number" min="0" step="0.0001" value={m.qty_used} onChange={e => setCompleteMaterials(v => v.map(x => x.product_id === m.product_id ? { ...x, qty_used: e.target.value } : x))} /></label></div>; })}
      <label>الكمية المنتجة<input type="number" min="0.0001" max={completeOrder.planned_qty} step="0.0001" value={completeForm.produced_qty} onChange={e => setCompleteForm(v => ({ ...v, produced_qty: e.target.value }))} /></label>
      <label>تكلفة العمالة<input type="number" min="0" step="0.01" value={completeForm.labor_cost} onChange={e => setCompleteForm(v => ({ ...v, labor_cost: e.target.value }))} /></label>
      <label>مصروفات تشغيل أخرى<input type="number" min="0" step="0.01" value={completeForm.other_cost} onChange={e => setCompleteForm(v => ({ ...v, other_cost: e.target.value }))} /></label>
      <label>حساب دفع المصروفات الأخرى<select value={completeForm.payment_account_id} onChange={e => setCompleteForm(v => ({ ...v, payment_account_id: e.target.value }))}>{paymentAccounts.map(a => <option key={a.id} value={a.id}>{a.code} — {a.name}</option>)}</select></label>
      <div className="row"><button type="button" onClick={() => setCompleteOrder(null)}>رجوع</button><button type="button" className="pay" disabled={busy === completeOrder.id} onClick={() => void finishOrder()}>{busy === completeOrder.id ? 'جاري الإتمام والترحيل…' : 'إتمام وترحيل التكلفة'}</button></div>
    </div></div>}
  </div>;
}
