import { useEffect, useMemo, useState } from 'react';
import { db } from './cloud';
import { fmt, toMinor } from '../core';
import type { Ctx } from './session';

type AssetForm = { id: string; branch_id: string; asset_tag: string; name: string; category: string; serial_number: string; model: string; location: string; purchase_date: string; warranty_until: string; notes: string };
type PartForm = { product_id: string; qty_planned: string };
type OrderForm = { asset_id: string; maintenance_type: string; priority: string; description: string; assigned_employee_id: string; warehouse_id: string; planned_at: string; due_at: string; parts: PartForm[] };
const blankAsset = (branch = ''): AssetForm => ({ id: '', branch_id: branch, asset_tag: '', name: '', category: '', serial_number: '', model: '', location: '', purchase_date: '', warranty_until: '', notes: '' });
const blankOrder = (): OrderForm => ({ asset_id: '', maintenance_type: 'corrective', priority: 'normal', description: '', assigned_employee_id: '', warehouse_id: '', planned_at: '', due_at: '', parts: [] });
const STATUS: Record<string, string> = { draft: 'مسودة', approved: 'معتمد', in_progress: 'قيد التنفيذ', completed: 'مكتمل', cancelled: 'ملغي' };
const PRIORITY: Record<string, string> = { low: 'منخفض', normal: 'عادي', high: 'مرتفع', urgent: 'عاجل' };

export default function Maintenance({ ctx, screen }: { ctx: Ctx; screen: 'maintenance_assets' | 'maintenance_orders' }) {
  const tid = ctx.profile.tenant_id!;
  const profileScreens = ctx.profile.screens as string[] | null;
  const canAssets = !profileScreens || profileScreens.includes('maintenance_assets');
  const canOrders = !profileScreens || profileScreens.includes('maintenance_orders');
  const canManage = ['cfo', 'branch_manager'].includes(ctx.profile.role as string);
  const [mode, setMode] = useState<'assets' | 'orders'>(screen === 'maintenance_assets' ? 'assets' : 'orders');
  const [assets, setAssets] = useState<any[]>([]);
  const [orders, setOrders] = useState<any[]>([]);
  const [products, setProducts] = useState<any[]>([]);
  const [warehouses, setWarehouses] = useState<any[]>([]);
  const [technicians, setTechnicians] = useState<any[]>([]);
  const [paymentAccounts, setPaymentAccounts] = useState<any[]>([]);
  const [assetForm, setAssetForm] = useState<AssetForm>(() => blankAsset(ctx.branches[0]?.id || ''));
  const [orderForm, setOrderForm] = useState<OrderForm>(blankOrder);
  const [completeOrder, setCompleteOrder] = useState<any>(null);
  const [actualParts, setActualParts] = useState<{ product_id: string; qty_used: string }[]>([]);
  const [costForm, setCostForm] = useState({ labor_cost: '0', other_cost: '0', payment_account_id: '' });
  const [busy, setBusy] = useState('');
  const [msg, setMsg] = useState('');

  const load = async () => {
    setMsg('');
    const tasks: Promise<any>[] = [
      db().rpc('mtn_list_assets'),
      db().from('products').select('id,name,sku,unit,cost').eq('tenant_id', tid).eq('is_active', true).order('name').limit(2000)
    ];
    if (canOrders) tasks.push(db().rpc('mtn_list_orders', { p_limit: 150 }), db().rpc('mtn_list_warehouses'), db().rpc('mtn_list_technicians'), db().rpc('mtn_list_payment_accounts'));
    const result = await Promise.all(tasks);
    const [a, p] = result;
    if (a.error) setMsg('تعذر تحميل سجل الأصول: ' + a.error.message); else setAssets((a.data || []) as any[]);
    if (p.error) setMsg('تعذر تحميل قطع الغيار: ' + p.error.message); else setProducts((p.data || []) as any[]);
    if (canOrders) {
      const [o, w, e, pay] = result.slice(2);
      if (o.error) setMsg('تعذر تحميل أوامر الصيانة: ' + o.error.message); else setOrders((o.data || []) as any[]);
      if (w.error) setMsg('تعذر تحميل المخازن: ' + w.error.message); else setWarehouses((w.data || []) as any[]);
      if (e.error) setMsg('تعذر تحميل الفنيين: ' + e.error.message); else setTechnicians((e.data || []) as any[]);
      if (pay.error) setMsg('تعذر تحميل حسابات السداد: ' + pay.error.message); else setPaymentAccounts((pay.data || []) as any[]);
    }
  };
  useEffect(() => { void load(); }, [tid, canOrders]);

  const selectedAsset = assets.find(a => a.id === orderForm.asset_id);
  const orderWarehouses = useMemo(() => warehouses.filter(w => w.branch_id === (selectedAsset?.branch_id || null) || (ctx.profile.role === 'cfo' && !!selectedAsset?.branch_id && w.branch_id === null)), [warehouses, selectedAsset?.branch_id, ctx.profile.role]);
  const orderTechnicians = useMemo(() => technicians.filter(e => e.branch_id === (selectedAsset?.branch_id || null) || (ctx.profile.role === 'cfo' && !!selectedAsset?.branch_id && e.branch_id === null)), [technicians, selectedAsset?.branch_id, ctx.profile.role]);
  const branchLabel = (id: string | null) => ctx.branches.find(b => b.id === id)?.name || (id ? 'فرع' : 'بدون فروع');

  const saveAsset = async () => {
    if (!assetForm.asset_tag.trim() || !assetForm.name.trim()) return setMsg('رقم الأصل واسمه مطلوبان.');
    if (ctx.hasBranches && !assetForm.branch_id) return setMsg('اختار الفرع للأصل.');
    setBusy('asset');
    const { error } = await db().rpc('mtn_save_asset', {
      p_asset_id: assetForm.id || null, p_branch_id: assetForm.branch_id || null, p_asset_tag: assetForm.asset_tag.trim(),
      p_name: assetForm.name.trim(), p_category: assetForm.category || null, p_serial_number: assetForm.serial_number || null,
      p_model: assetForm.model || null, p_location: assetForm.location || null,
      p_purchase_date: assetForm.purchase_date || null, p_warranty_until: assetForm.warranty_until || null, p_notes: assetForm.notes || null
    });
    setBusy('');
    if (error) return setMsg(error.message);
    setMsg('تم حفظ بيانات الأصل.');
    setAssetForm(blankAsset(ctx.branches[0]?.id || '')); await load();
  };
  const editAsset = (a: any) => {
    setAssetForm({ id: a.id, branch_id: a.branch_id || '', asset_tag: a.asset_tag, name: a.name, category: a.category || '', serial_number: a.serial_number || '', model: a.model || '', location: a.location || '', purchase_date: a.purchase_date || '', warranty_until: a.warranty_until || '', notes: a.notes || '' });
    setMode('assets');
  };
  const setAssetStatus = async (a: any, status: 'inactive' | 'retired') => {
    if (!window.confirm(status === 'retired' ? 'تأكيد إخراج الأصل من الخدمة؟' : 'تأكيد إيقاف الأصل مؤقتاً؟')) return;
    setBusy(a.id);
    const { error } = await db().rpc('mtn_set_asset_status', { p_asset_id: a.id, p_status: status });
    setBusy('');
    if (error) return setMsg(error.message);
    setMsg(status === 'retired' ? 'تم إخراج الأصل من الخدمة.' : 'تم إيقاف الأصل.');
    await load();
  };
  const newOrderForAsset = (a: any) => {
    setOrderForm({ ...blankOrder(), asset_id: a.id });
    setMode('orders');
  };

  const addPart = () => setOrderForm(v => ({ ...v, parts: [...v.parts, { product_id: '', qty_planned: '1' }] }));
  const updatePart = (index: number, patch: Partial<PartForm>) => setOrderForm(v => ({ ...v, parts: v.parts.map((p, i) => i === index ? { ...p, ...patch } : p) }));
  const removePart = (index: number) => setOrderForm(v => ({ ...v, parts: v.parts.filter((_, i) => i !== index) }));

  const createOrder = async () => {
    if (!orderForm.asset_id || !orderForm.description.trim() || !orderForm.warehouse_id) return setMsg('اختار الأصل ومخزن قطع الغيار واكتب وصف العطل أو الصيانة.');
    if (orderForm.parts.some(p => !p.product_id || !(Number(p.qty_planned) > 0))) return setMsg('راجع قطع الغيار والكميات.');
    if (new Set(orderForm.parts.map(p => p.product_id)).size !== orderForm.parts.length) return setMsg('لا تكرر نفس قطعة الغيار في أكثر من سطر.');
    setBusy('create');
    const { data, error } = await db().rpc('mtn_create_order', {
      p_asset_id: orderForm.asset_id, p_maintenance_type: orderForm.maintenance_type, p_priority: orderForm.priority,
      p_description: orderForm.description.trim(), p_assigned_employee_id: orderForm.assigned_employee_id || null,
      p_warehouse_id: orderForm.warehouse_id, p_planned_at: orderForm.planned_at ? new Date(orderForm.planned_at).toISOString() : null,
      p_due_at: orderForm.due_at ? new Date(orderForm.due_at).toISOString() : null,
      p_parts: orderForm.parts.map(p => ({ product_id: p.product_id, qty_planned: Number(p.qty_planned) }))
    });
    setBusy('');
    if (error) return setMsg(error.message);
    setMsg('تم إنشاء أمر الصيانة ' + String((data as any)?.order_no || '') + ' كمسودة.');
    setOrderForm(blankOrder()); await load();
  };
  const orderAction = async (o: any, action: 'approve' | 'start' | 'cancel') => {
    if (action === 'cancel' && !window.confirm('إلغاء أمر الصيانة قبل بدء التنفيذ؟')) return;
    setBusy(o.id);
    const fn = action === 'approve' ? 'mtn_approve_order' : action === 'start' ? 'mtn_start_order' : 'mtn_cancel_order';
    const args = action === 'cancel' ? { p_order_id: o.id, p_reason: 'إلغاء من شاشة الصيانة' } : { p_order_id: o.id };
    const { error } = await db().rpc(fn, args);
    setBusy('');
    if (error) return setMsg(error.message);
    setMsg(action === 'approve' ? 'تم اعتماد أمر الصيانة.' : action === 'start' ? 'بدأ التنفيذ وتم صرف قطع الغيار المخططة.' : 'تم إلغاء الأمر قبل التنفيذ.');
    await load();
  };
  const openComplete = (o: any) => {
    setCompleteOrder(o);
    setActualParts((o.items || []).map((i: any) => ({ product_id: i.product_id, qty_used: String(i.qty_issued || 0) })));
    setCostForm({ labor_cost: '0', other_cost: '0', payment_account_id: paymentAccounts.find(a => a.code === '1110')?.id || paymentAccounts[0]?.id || '' });
  };
  const complete = async () => {
    if (!completeOrder) return;
    if (actualParts.some(p => Number(p.qty_used) < 0)) return setMsg('كمية الاستخدام الفعلية لا يمكن أن تكون سالبة.');
    if (Number(costForm.labor_cost) < 0 || Number(costForm.other_cost) < 0) return setMsg('التكاليف لا يمكن أن تكون سالبة.');
    setBusy(completeOrder.id);
    const { data, error } = await db().rpc('mtn_complete_order', {
      p_order_id: completeOrder.id,
      p_parts_actual: actualParts.map(p => ({ product_id: p.product_id, qty_used: Number(p.qty_used) })),
      p_labor_cost: toMinor(costForm.labor_cost || '0'),
      p_other_cost: toMinor(costForm.other_cost || '0'),
      p_other_payment_account_id: costForm.payment_account_id || null
    });
    setBusy('');
    if (error) return setMsg(error.message);
    setMsg('اكتملت الصيانة. إجمالي التكلفة: ' + fmt(Number((data as any)?.total_cost || 0), ctx.currency) + (data?.journal_id ? ' — تم ترحيل قيد محاسبي تلقائي.' : ' — لا توجد تكلفة مالية لترحيلها.'));
    setCompleteOrder(null); await load();
  };

  if (!canManage) return <div className="card">ليس لديك صلاحية إدارة الصيانة.</div>;
  return <div className="pos">
    <div className="row"><h3>إدارة الأصول والصيانة</h3><span style={{ flex: 1 }} /><button type="button" onClick={() => void load()}>تحديث</button></div>
    <p>سجل المعدات مرتبط بأوامر الصيانة والمخزون. عند بدء الأمر تُصرف قطع الغيار، وعند الإتمام تُسجل الكميات المستخدمة وتُعاد غير المستخدمة، ثم تُرحّل التكلفة إلى حساب الصيانة 6600.</p>
    {msg && <div className="msg" onClick={() => setMsg('')}>{msg}</div>}
    <div className="row">{canAssets && <button type="button" className={mode === 'assets' ? 'pay' : ''} onClick={() => setMode('assets')}>الأصول والمعدات ({assets.length})</button>}{canOrders && <button type="button" className={mode === 'orders' ? 'pay' : ''} onClick={() => setMode('orders')}>أوامر الصيانة ({orders.length})</button>}</div>

    {mode === 'assets' && canAssets && <>
      <section className="card">
        <div className="row"><h4>{assetForm.id ? 'تعديل أصل' : 'تسجيل أصل / معدة جديدة'}</h4><span style={{ flex: 1 }} />{assetForm.id && <button type="button" onClick={() => setAssetForm(blankAsset(ctx.branches[0]?.id || ''))}>إلغاء التعديل</button>}</div>
        <div className="row"><label>كود الأصل<input value={assetForm.asset_tag} onChange={e => setAssetForm(v => ({ ...v, asset_tag: e.target.value }))} placeholder="ASSET-001" /></label><label>اسم المعدة<input value={assetForm.name} onChange={e => setAssetForm(v => ({ ...v, name: e.target.value }))} placeholder="ماكينة تعبئة / تكييف / سيارة" /></label></div>
        {ctx.hasBranches && <label>الفرع<select value={assetForm.branch_id} onChange={e => setAssetForm(v => ({ ...v, branch_id: e.target.value }))}><option value="">اختر الفرع</option>{ctx.branches.map(b => <option key={b.id} value={b.id}>{b.name}</option>)}</select></label>}
        <div className="row"><label>التصنيف<input value={assetForm.category} onChange={e => setAssetForm(v => ({ ...v, category: e.target.value }))} placeholder="معدات إنتاج / كهرباء / نقل" /></label><label>الرقم المسلسل<input value={assetForm.serial_number} onChange={e => setAssetForm(v => ({ ...v, serial_number: e.target.value }))} /></label></div>
        <div className="row"><label>الموديل<input value={assetForm.model} onChange={e => setAssetForm(v => ({ ...v, model: e.target.value }))} /></label><label>الموقع داخل الفرع<input value={assetForm.location} onChange={e => setAssetForm(v => ({ ...v, location: e.target.value }))} placeholder="خط الإنتاج 2 / الدور الأرضي" /></label></div>
        <div className="row"><label>تاريخ الشراء<input type="date" value={assetForm.purchase_date} onChange={e => setAssetForm(v => ({ ...v, purchase_date: e.target.value }))} /></label><label>نهاية الضمان<input type="date" value={assetForm.warranty_until} onChange={e => setAssetForm(v => ({ ...v, warranty_until: e.target.value }))} /></label></div>
        <textarea placeholder="ملاحظات الأصل" value={assetForm.notes} onChange={e => setAssetForm(v => ({ ...v, notes: e.target.value }))} />
        <button type="button" className="pay" disabled={busy === 'asset'} onClick={() => void saveAsset()}>{busy === 'asset' ? 'جاري الحفظ…' : 'حفظ الأصل'}</button>
      </section>
      <section className="card"><h4>سجل الأصول ({assets.length})</h4>{assets.length === 0 ? <small>لا توجد أصول مسجلة بعد.</small> : <table><thead><tr><th>الكود / الأصل</th><th>التصنيف والموقع</th><th>الفرع</th><th>الضمان</th><th>الحالة</th><th>أوامر مفتوحة</th><th>إجراءات</th></tr></thead><tbody>{assets.map(a => <tr key={a.id}>
        <td><b>{a.asset_tag}</b><br />{a.name}<br /><small>{a.serial_number || 'بدون مسلسل'} · {a.model || 'بدون موديل'}</small></td>
        <td>{a.category || '—'}<br /><small>{a.location || '—'}</small></td><td>{branchLabel(a.branch_id)}</td>
        <td>{a.warranty_until ? new Date(a.warranty_until).toLocaleDateString('ar-EG') : '—'}</td>
        <td>{a.status === 'active' ? 'نشط' : a.status === 'inactive' ? 'موقوف' : 'خارج الخدمة'}</td><td>{a.open_orders || 0}</td>
        <td><div className="row"><button type="button" onClick={() => editAsset(a)}>تعديل</button>{canOrders && a.status === 'active' && <button type="button" onClick={() => newOrderForAsset(a)}>أمر صيانة</button>}{a.status === 'active' && <button type="button" disabled={busy === a.id} onClick={() => void setAssetStatus(a, 'inactive')}>إيقاف</button>}{a.status !== 'retired' && <button type="button" disabled={busy === a.id} onClick={() => void setAssetStatus(a, 'retired')}>إخراج من الخدمة</button>}</div></td>
      </tr>)}</tbody></table>}</section>
    </>}

    {mode === 'orders' && canOrders && <>
      <section className="card">
        <h4>إنشاء أمر صيانة</h4>
        <label>الأصل / المعدة<select value={orderForm.asset_id} onChange={e => setOrderForm(v => ({ ...v, asset_id: e.target.value, warehouse_id: '', assigned_employee_id: '' }))}><option value="">اختر الأصل</option>{assets.filter(a => a.status === 'active').map(a => <option key={a.id} value={a.id}>{a.asset_tag} — {a.name}</option>)}</select></label>
        <div className="row"><label>نوع الصيانة<select value={orderForm.maintenance_type} onChange={e => setOrderForm(v => ({ ...v, maintenance_type: e.target.value }))}><option value="corrective">تصحيحية / عطل</option><option value="preventive">وقائية / دورية</option></select></label><label>الأولوية<select value={orderForm.priority} onChange={e => setOrderForm(v => ({ ...v, priority: e.target.value }))}><option value="low">منخفضة</option><option value="normal">عادية</option><option value="high">مرتفعة</option><option value="urgent">عاجلة</option></select></label></div>
        <label>وصف العطل أو أعمال الصيانة<textarea value={orderForm.description} onChange={e => setOrderForm(v => ({ ...v, description: e.target.value }))} placeholder="اشرح المشكلة أو جدول الصيانة المطلوب" /></label>
        <div className="row"><label>الفني المسؤول<select value={orderForm.assigned_employee_id} onChange={e => setOrderForm(v => ({ ...v, assigned_employee_id: e.target.value }))}><option value="">غير محدد</option>{orderTechnicians.map(e => <option key={e.id} value={e.id}>{e.name}{e.job_title ? ' — ' + e.job_title : ''}</option>)}</select></label><label>مخزن قطع الغيار<select value={orderForm.warehouse_id} onChange={e => setOrderForm(v => ({ ...v, warehouse_id: e.target.value }))}><option value="">اختر المخزن</option>{orderWarehouses.map(w => <option key={w.id} value={w.id}>{w.name}</option>)}</select></label></div>
        <div className="row"><label>موعد التنفيذ<input type="datetime-local" value={orderForm.planned_at} onChange={e => setOrderForm(v => ({ ...v, planned_at: e.target.value }))} /></label><label>الموعد المستهدف للانتهاء<input type="datetime-local" value={orderForm.due_at} onChange={e => setOrderForm(v => ({ ...v, due_at: e.target.value }))} /></label></div>
        <h4>قطع الغيار المخططة</h4>
        {orderForm.parts.map((p, i) => <div className="row" key={i}><select value={p.product_id} onChange={e => setOrderForm(v => ({ ...v, parts: v.parts.map((x, n) => n === i ? { ...x, product_id: e.target.value } : x) }))}><option value="">اختر قطعة الغيار</option>{products.map(x => <option key={x.id} value={x.id}>{x.name} · {x.sku}</option>)}</select><label>الكمية المخططة<input type="number" min="0.0001" step="0.0001" value={p.qty_planned} onChange={e => updatePart(i, { qty_planned: e.target.value })} /></label><button type="button" onClick={() => removePart(i)}>حذف</button></div>)}
        <button type="button" onClick={addPart}>إضافة قطعة غيار</button>
        <button type="button" className="pay" disabled={busy === 'create'} onClick={() => void createOrder()}>{busy === 'create' ? 'جاري الإنشاء…' : 'إنشاء أمر الصيانة'}</button>
      </section>
      <section className="card"><h4>أوامر الصيانة ({orders.length})</h4>{orders.length === 0 ? <small>لا توجد أوامر صيانة مسجلة بعد.</small> : <table><thead><tr><th>الأمر / الأصل</th><th>النوع والأولوية</th><th>الفني والموعد</th><th>قطع الغيار</th><th>الحالة</th><th>التكلفة / القيد</th><th>إجراءات</th></tr></thead><tbody>{orders.map(o => <tr key={o.id}>
        <td><b>{o.order_no}</b><br />{o.asset_tag} — {o.asset_name}<br /><small>{o.description}</small></td>
        <td>{o.maintenance_type === 'preventive' ? 'وقائية' : 'تصحيحية'}<br /><small>{PRIORITY[o.priority]}</small></td>
        <td>{o.assigned_employee_name || 'غير محدد'}<br /><small>{o.due_at ? new Date(o.due_at).toLocaleDateString('ar-EG') : 'بدون موعد'}</small></td>
        <td>{(o.items || []).length} صنف<br /><small>{o.items?.reduce((n: number, i: any) => n + Number(i.qty_used || 0), 0)} مستخدم</small></td>
        <td>{STATUS[o.status] || o.status}</td>
        <td>{fmt(Number(o.total_cost || 0), ctx.currency)}<br /><small>{o.entry_no ? 'قيد: ' + o.entry_no : 'لم يرحّل بعد'}</small></td>
        <td><div className="row">{o.status === 'draft' && <><button type="button" disabled={busy === o.id} onClick={() => void orderAction(o, 'approve')}>اعتماد</button><button type="button" disabled={busy === o.id} onClick={() => void orderAction(o, 'cancel')}>إلغاء</button></>}{o.status === 'approved' && <><button type="button" className="pay" disabled={busy === o.id} onClick={() => void orderAction(o, 'start')}>بدء وصرف</button><button type="button" disabled={busy === o.id} onClick={() => void orderAction(o, 'cancel')}>إلغاء</button></>}{o.status === 'in_progress' && <button type="button" className="pay" onClick={() => openComplete(o)}>تسجيل الإتمام والتكلفة</button>}</div></td>
      </tr>)}</tbody></table>}</section>
    </>}

    {completeOrder && <div className="modal-bg" role="dialog" aria-modal="true"><div className="modal-card"><h3>إتمام أمر الصيانة {completeOrder.order_no}</h3><p>أدخل الكمية المستخدمة فعلياً. سيتم إعادة الكمية غير المستخدمة للمخزن، وأي زيادة ستُصرف بعد التحقق من الرصيد.</p>
      {(completeOrder.items || []).map((i: any) => <div className="row" key={i.product_id}><span>{i.product_name} · مخطط/مصروف {i.qty_planned}/{i.qty_issued}</span><label>المستخدم فعلياً<input type="number" min="0" step="0.0001" value={actualParts.find(p => p.product_id === i.product_id)?.qty_used ?? '0'} onChange={e => setActualParts(v => v.map(p => p.product_id === i.product_id ? { ...p, qty_used: e.target.value } : p))} /></label></div>)}
      <label>تكلفة العمالة<input type="number" min="0" step="0.01" value={costForm.labor_cost} onChange={e => setCostForm(v => ({ ...v, labor_cost: e.target.value }))} /></label>
      <label>مصروفات أخرى<input type="number" min="0" step="0.01" value={costForm.other_cost} onChange={e => setCostForm(v => ({ ...v, other_cost: e.target.value }))} /></label>
      <label>حساب دفع المصروفات الأخرى<select value={costForm.payment_account_id} onChange={e => setCostForm(v => ({ ...v, payment_account_id: e.target.value }))}>{paymentAccounts.map(a => <option key={a.id} value={a.id}>{a.code} — {a.name}</option>)}</select></label>
      <div className="row"><button type="button" onClick={() => setCompleteOrder(null)}>رجوع</button><button type="button" className="pay" disabled={busy === completeOrder.id} onClick={() => void complete()}>{busy === completeOrder.id ? 'جاري الترحيل…' : 'إتمام وترحيل التكلفة'}</button></div>
    </div></div>}
  </div>;
}
