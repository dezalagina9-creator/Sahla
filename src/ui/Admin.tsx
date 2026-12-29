import { useEffect, useState } from 'react';
import { db } from './cloud'; import Team from './Team';
import MapView from './MapView'; import { ORDER_URL } from './urls';
import { fmt, CODE_RE, WEEKDAYS, ACTIVITY_GROUPS, ACTIVITIES } from '../core';
type T = { sub_status?: string; trial_ends_at?: string | null; subscription_until?: string | null; activities?: string[]; planned_branches?: number; monthly_fee_override?: number | null; owner_email?: string | null; id: string; name: string; code: string | null; business_type: string; has_branches: boolean; is_active: boolean; settings: any; engines?: string[]; modules?: string[] | null; created_at?: string };
type P = { user_id: string; tenant_id: string | null; full_name: string | null; role: string; is_active: boolean; email?: string | null; created_at?: string };
type Visitor = { id: string; kind: 'store' | 'restaurant' | 'service'; name: string; email: string | null; phone: string; provider?: string | null; avatar_url?: string | null; tenant_id: string; tenant_name: string; business_type: string; created_at: string; order_count: number; total_spent: number; last_order_at: string | null };
const TYPES: [string, string][] = [['contracting', 'مقاولات / معمار'], ['retail', 'محلات / تجزئة'], ['supermarket', 'سوبر ماركت'], ['pharmacy', 'صيدلية'], ['mall', 'مول'], ['manufacturing', 'مصنع صغير'], ['restaurant', 'مطعم / كافيه'], ['other', 'أخرى']];
const dateLabel = (s?: string | null) => s ? new Date(s).toLocaleDateString('ar-EG') : '—';
const subLabel = (t: T) => t.sub_status === 'trial' ? 'تجربة' : t.sub_status === 'expired' ? 'منتهي' : 'مشترك';
const OWNER_GROUP_FALLBACK: Record<string, string> = { mall: 'malls', pharmacy: 'health', health: 'health', manufacturing: 'manufacturing', restaurant: 'food', supermarket: 'grocery', contracting: 'contracting', retail: 'other_retail', tourism: 'tourism', service: 'services', other: 'services' };
const belongsToActivityGroup = (tenant: T, groupKey: string): boolean => {
  const selected = tenant.activities || [];
  if (selected.length) return selected.some((key) => ACTIVITIES.some((a) => a.key === key && a.group === groupKey));
  return OWNER_GROUP_FALLBACK[tenant.business_type] === groupKey;
};
function Billing() {
  type Tier = { min_branches: string; discount_percent: string; valid_from: string; valid_until: string };
  const [bank, setBank] = useState(''); const [wa, setWa] = useState(''); const [price, setPrice] = useState('0');
  const [tiers,setTiers]=useState<Tier[]>([]); const [audit,setAudit]=useState<any[]>([]); const [branchNames,setBranchNames]=useState<Record<string,string>>({});
  const [reqs, setReqs] = useState<any[]>([]); const [names, setNames] = useState<Record<string, string>>({}); const [msg, setMsg] = useState('');
  const load = async () => {
    const { data: ps } = await db().from('platform_settings').select('*');
    setBank(ps?.find((x: any) => x.key === 'bank_info')?.value || '');
    setWa(ps?.find((x: any) => x.key === 'whatsapp')?.value || '');
    setPrice(String(Number(ps?.find((x: any) => x.key === 'price_per_branch')?.value || 0) / 100));
    try { const raw=ps?.find((x:any)=>x.key==='branch_discount_tiers')?.value||'[]'; const parsed=JSON.parse(raw); setTiers(Array.isArray(parsed)?parsed.map((x:any)=>({min_branches:String(x.min_branches??''),discount_percent:String(x.discount_percent??''),valid_from:x.valid_from||'',valid_until:x.valid_until||''})):[]); } catch { setTiers([]); setMsg('إعداد خصومات الفروع غير صالح؛ راجعه قبل الحفظ.'); }
    const { data: r } = await db().from('payment_requests').select('*').order('created_at', { ascending: false }).limit(50); setReqs(r || []);
    const { data: t } = await db().from('tenants').select('id,name'); setNames(Object.fromEntries((t || []).map((x: any) => [x.id, x.name])));
    const [{data: auditRows},{data: branchRows}]=await Promise.all([db().from('branch_pricing_audit').select('*').order('created_at',{ascending:false}).limit(40),db().from('branches').select('id,name')]); setAudit(auditRows||[]); setBranchNames(Object.fromEntries((branchRows||[]).map((x:any)=>[x.id,x.name])));
  };
  useEffect(() => { load(); }, []);
  const save = async () => {
    const numericPrice=Number(price); if(!Number.isFinite(numericPrice)||numericPrice<0) return setMsg('اكتب سعرًا شهريًا صحيحًا غير سالب.');
    const normalized=tiers.map(x=>({min_branches:Number(x.min_branches),discount_percent:Number(x.discount_percent),valid_from:x.valid_from||null,valid_until:x.valid_until||null}));
    if(normalized.some(x=>!Number.isInteger(x.min_branches)||x.min_branches<1||x.min_branches>100||!Number.isFinite(x.discount_percent)||x.discount_percent<0||x.discount_percent>90||(x.valid_from&&x.valid_until&&x.valid_from>x.valid_until))||new Set(normalized.map(x=>x.min_branches)).size!==normalized.length) return setMsg('راجع شرائح الخصم: عدد الفروع من 1 إلى 100، والخصم من 0 إلى 90%، والحد الأدنى لكل شريحة يكون فريداً.');
    const results=await Promise.all([
      db().from('platform_settings').upsert({key:'whatsapp',value:wa.replace(/\D/g,'')}),
      db().from('platform_settings').upsert({key:'bank_info',value:bank}),
      db().from('platform_settings').upsert({key:'price_per_branch',value:String(Math.round(Number(price||0)*100))}),
      db().from('platform_settings').upsert({key:'branch_discount_tiers',value:JSON.stringify(normalized)})
    ]);
    const error=results.find(x=>x.error)?.error; setMsg(error?.message||'تم حفظ السعر العام وشرائح الخصم.'); if(!error) await load();
  };
  const addTier=()=>setTiers(v=>[...v,{min_branches:'5',discount_percent:'5',valid_from:'',valid_until:''}]);
  const editTier=(i:number,patch:Partial<Tier>)=>setTiers(v=>v.map((x,n)=>n===i?{...x,...patch}:x));
  const decide = async (id: string, ok: boolean) => { const { error } = await db().rpc('nv_decide_payment', { p_req: id, p_ok: ok }); setMsg(error ? error.message : ok ? 'اتفعّل الاشتراك' : 'اترفض'); load(); };
  return (<div className="card"><h4>الاشتراكات والدفع</h4>{msg && <div className="msg" onClick={() => setMsg('')}>{msg}</div>}
    <textarea rows={3} placeholder="بيانات الحساب البنكي اللي بتظهر للعملاء (اسم البنك، رقم الحساب/الآيبان، اسم المستفيد)" value={bank} onChange={(e) => setBank(e.target.value)} style={{ padding: 10, borderRadius: 8, border: '1px solid var(--line)', font: 'inherit' }} />
    <input dir="ltr" placeholder="رقم واتساب دعم منصة سهلة (بالكود الدولي، مثال: 201012345678)" value={wa} onChange={(e) => setWa(e.target.value)} />
    <div className="row"><label>سعر الفرع الأساسي في الشهر (بالجنيه) <input type="number" min="0" step="0.01" style={{ width: 120 }} value={price} onChange={(e) => setPrice(e.target.value)} /></label><button className="pay" onClick={save}>حفظ</button></div>
    <h4>خصومات عدد الفروع</h4><small>تُطبّق أعلى شريحة مستوفاة على الفروع التي تستخدم السعر الأساسي فقط. السعر المخصص للشركة أو للفرع يتغلب على السعر العام، وأسعار الفروع المخصصة لا تدخل في الخصم.</small>
    {tiers.map((x,i)=><div className="row" key={i} style={{flexWrap:'wrap',margin:'8px 0'}}>
      <label>من عدد فروع <input type="number" min="1" max="100" value={x.min_branches} onChange={e=>editTier(i,{min_branches:e.target.value})} style={{width:90}} /></label>
      <label>الخصم % <input type="number" min="0" max="90" step="0.1" value={x.discount_percent} onChange={e=>editTier(i,{discount_percent:e.target.value})} style={{width:90}} /></label>
      <label>يبدأ <input type="date" value={x.valid_from} onChange={e=>editTier(i,{valid_from:e.target.value})} /></label>
      <label>ينتهي <input type="date" value={x.valid_until} onChange={e=>editTier(i,{valid_until:e.target.value})} /></label>
      <button type="button" className="danger" onClick={()=>setTiers(v=>v.filter((_,n)=>n!==i))}>حذف الشريحة</button>
    </div>)}
    <button type="button" onClick={addTier}>إضافة شريحة خصم</button>
    <h4>سجل تغييرات الأسعار</h4>{audit.map((a)=><div key={a.id} className="card" style={{margin:'8px 0',padding:10}}><div className="row"><b>{a.entity_type==='platform'?'إعداد عام':a.entity_type==='tenant'?'سعر شركة':'سعر فرع'}</b><span>{a.entity_type==='platform'?a.entity_key:a.entity_type==='tenant'?(names[a.tenant_id]||a.tenant_id):(branchNames[a.branch_id]||a.branch_id)}</span><small>{new Date(a.created_at).toLocaleString('ar-EG')}</small></div><small>قبل: <b dir="ltr">{a.old_value==null?'—':JSON.stringify(a.old_value)}</b></small><small>بعد: <b dir="ltr">{a.new_value==null?'—':JSON.stringify(a.new_value)}</b></small></div>)}{!audit.length&&<small>لا توجد تغييرات مسجلة حتى الآن.</small>}
    <h4>طلبات التحويل</h4>{reqs.map((r) => <div key={r.id} className="row"><b>{names[r.tenant_id] || '—'}</b><span>{r.months} شهر</span><span>{fmt(r.amount)}</span><span dir="ltr">{r.reference}</span><span className={'chip ' + (r.status === 'pending' ? 'new' : r.status === 'approved' ? 'ready' : 'cancelled')}>{r.status === 'pending' ? 'ينتظر' : r.status === 'approved' ? 'اتفعّل' : 'مرفوض'}</span>{r.status === 'pending' && <><button className="pay" onClick={() => decide(r.id, true)}>تفعيل</button><button className="danger" onClick={() => decide(r.id, false)}>رفض</button></>}</div>)}{!reqs.length && <small>مفيش طلبات.</small>}</div>);
}
function SupportReports() {
  const [rows,setRows]=useState<any[]>([]); const [names,setNames]=useState<Record<string,string>>({}); const [busy,setBusy]=useState(false); const [error,setError]=useState('');
  const load=async()=>{setBusy(true);setError('');const [r,t]=await Promise.all([db().from('support_reports').select('*').order('created_at',{ascending:false}).limit(200),db().from('tenants').select('id,name')]);if(r.error)setError(r.error.message);else setRows(r.data||[]);setNames(Object.fromEntries((t.data||[]).map((x:any)=>[x.id,x.name])));setBusy(false);};
  useEffect(()=>{void load();},[]);
  const statusLabel=(s:string)=>s==='new'?'جديد':s==='in_progress'?'قيد المتابعة':s==='resolved'?'تم الحل':'مغلق';
  const update=async(id:string,status:string)=>{const {error}=await db().from('support_reports').update({status,updated_at:new Date().toISOString()}).eq('id',id);if(error)setError(error.message);else await load();};
  return <div className="card"><div className="row"><h4>بلاغات الدعم المحفوظة</h4><button type="button" onClick={()=>void load()} disabled={busy}>{busy?'جاري التحديث…':'تحديث البلاغات'}</button></div>{error&&<div className="msg">{error}</div>}{rows.map(r=><article className="card" key={r.id}><div className="row"><b>{r.report_scope==='platform'?'دعم منصة سهلة':'بلاغ نشاط'}</b><span className="chip">{statusLabel(r.status)}</span><small>{new Date(r.created_at).toLocaleString('ar-EG')}</small></div><p><b>{names[r.tenant_id]||r.tenant_id}</b> · <small dir="ltr">{r.id}</small></p>{r.reporter_name&&<p>الاسم: {r.reporter_name}</p>}{r.reporter_phone&&<p dir="ltr">الهاتف: {r.reporter_phone}</p>}<p style={{whiteSpace:'pre-wrap'}}>{r.message}</p><div className="row"><button type="button" onClick={()=>void update(r.id,'in_progress')}>قيد المتابعة</button><button type="button" className="pay" onClick={()=>void update(r.id,'resolved')}>تم الحل</button><button type="button" onClick={()=>void update(r.id,'closed')}>إغلاق</button></div></article>)}{!busy&&!rows.length&&!error&&<small>لا توجد بلاغات حتى الآن.</small>}</div>;
}
export default function Admin({ initialSection = 'owners' }: { initialSection?: 'owners' | 'visitors' }) {
  const [ts, setTs] = useState<T[]>([]); const [profiles, setProfiles] = useState<P[]>([]); const [branchSummary, setBranchSummary] = useState<Record<string, { total: number; active: number }>>({}); const [brandProfiles, setBrandProfiles] = useState<Record<string, any>>({}); const [sel, setSel] = useState<T | null>(null); const [msg, setMsg] = useState('');
  const [branches, setBranches] = useState<any[]>([]);
  const [n, setN] = useState(''); const [code, setCode] = useState(''); const [bn, setBn] = useState('');
  const [oe, setOe] = useState(''); const [ob, setOb] = useState('1'); const [os, setOs] = useState('trial');
  const section = initialSection; const [search, setSearch] = useState(''); const [ownerGroup, setOwnerGroup] = useState<string | null>(null);
  const [visitors, setVisitors] = useState<Visitor[]>([]); const [visitorBusy, setVisitorBusy] = useState(false); const [visitorError, setVisitorError] = useState('');
  const loadT = async () => {
    const [tr, pr, br, pp] = await Promise.all([
      db().from('tenants').select('*').order('created_at', { ascending: false }),
      db().from('profiles').select('user_id,tenant_id,full_name,role,is_active,email,created_at'),
      db().from('branches').select('id,tenant_id,is_active'),
      db().from('public_profiles').select('tenant_id,logo_url,cover_url,category,subcategory,phone,listed')
    ]);
    if (tr.error) setMsg(tr.error.message); else setTs((tr.data || []) as T[]);
    if (pr.error) setMsg(pr.error.message); else setProfiles((pr.data || []) as P[]);
    if (!pp.error) setBrandProfiles(Object.fromEntries((pp.data || []).map((p: any) => [p.tenant_id, p])));
    if (!br.error) { const summary: Record<string, { total: number; active: number }> = {}; (br.data || []).forEach((b: any) => { const x = summary[b.tenant_id] || { total: 0, active: 0 }; x.total += 1; if (b.is_active) x.active += 1; summary[b.tenant_id] = x; }); setBranchSummary(summary); }
  };
  const loadVisitors = async () => {
    setVisitorBusy(true); setVisitorError('');
    try {
      const { data, error } = await db().functions.invoke('admin-directory', { body: { action: 'list_visitors' } });
      if (error) {
        let detail = error.message || 'تعذر تحميل حسابات الزوار';
        try { const response = (error as any).context; const payload = response?.clone ? await response.clone().json() : null; if (payload?.error) detail = String(payload.error); } catch { /* keep the SDK error */ }
        setVisitorError(detail);
      } else if (data?.error) setVisitorError(String(data.error));
      else setVisitors((data?.visitors || []) as Visitor[]);
    } catch (error: any) {
      setVisitorError(error?.message || 'تعذر تحميل حسابات الزوار');
    } finally {
      setVisitorBusy(false);
    }
  };
  const loadSel = async (t: T) => { setSel(t); setBranches((await db().from('branches').select('*').eq('tenant_id', t.id).order('name')).data || []); };
  useEffect(() => { loadT(); }, []);
  useEffect(() => { if (section === 'visitors') loadVisitors(); }, [section]);
  const err = (e: any) => setMsg(e?.message || String(e));
  const addBranchTo = async (tid: string, name: string) => {
    const { error } = await db().rpc('nv_admin_create_branch', { p_tenant_id: tid, p_name: name });
    if (error) { err(error.message.includes('branch_limit_reached') ? new Error('وصلت الشركة للحد الأقصى لعدد الفروع في الاشتراك.') : error.message.includes('branch_name_exists') ? new Error('اسم الفرع مستخدم بالفعل.') : error); return false; } return true;
  };
  const addTenant = async () => {
    const c = code.trim().toLowerCase(); if (!n.trim()) return setMsg('اكتب اسم الشركة'); if (Number(ob) < 1 || Number(ob) > 100) return setMsg('عدد الفروع لازم يكون من 1 إلى 100.'); if (!CODE_RE.test(c)) return setMsg('كود الشركة حروف إنجليزي وأرقام وشرطة (2 إلى 20)'); if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(oe.trim())) return setMsg('اكتب إيميل جوجل بتاع صاحب الحساب');
    const { data, error } = await db().rpc('nv_admin_add_owner', { p_email: oe.trim(), p_name: n.trim(), p_code: c, p_branches: Number(ob) || 1, p_status: os, p_engines: [] }); if (error) return err(error.message.includes('code_taken') ? new Error('الكود مستخدم لشركة تانية') : error);
    setN(''); setCode(''); setOe(''); setMsg('اتضاف الحساب الرئيسي. أول ما صاحبه يدخل بجوجل بالإيميل ده هيختار نوع النشاط.'); await loadT(); const { data: t } = await db().from('tenants').select('*').eq('id', data).single(); if (t) loadSel(t);
  };
  const upd = async (patch: Partial<T>) => { if (!sel) return; if (patch.planned_branches != null && (!Number.isInteger(patch.planned_branches) || patch.planned_branches < 1 || patch.planned_branches > 100)) return setMsg('عدد الفروع لازم يكون من 1 إلى 100.'); if (patch.monthly_fee_override != null && (!Number.isInteger(patch.monthly_fee_override) || patch.monthly_fee_override < 0)) return setMsg('سعر الشركة لازم يكون قيمة صحيحة غير سالبة.'); const { error } = await db().from('tenants').update(patch).eq('id', sel.id); if (error) return err(error); const t = { ...sel, ...patch } as T; await loadT(); loadSel(t); };
  const addBranch = async () => { if (!sel || !bn.trim()) return; if (branches.filter(b => b.is_active).length >= Math.max(1, sel.planned_branches || 1)) return setMsg('وصلت الشركة للحد الأقصى لعدد الفروع في الاشتراك.'); const added = await addBranchTo(sel.id, bn.trim()); if (!added) return; setBn(''); await loadT(); const { data: t } = await db().from('tenants').select('*').eq('id', sel.id).single(); if (t) loadSel(t); };
  const saveBranchFee = async (branch: any, value: string) => { if (!sel) return; const raw = value.trim(); const monthly_fee = raw === '' ? null : Math.round(Number(raw) * 100); if (monthly_fee !== null && (!Number.isFinite(monthly_fee) || monthly_fee < 0)) return setMsg('اكتب قيمة اشتراك صحيحة أو اتركها فارغة للسعر العام.'); const { error } = await db().from('branches').update({ monthly_fee }).eq('tenant_id', sel.id).eq('id', branch.id); if (error) return err(error); setBranches(current => current.map(b => b.id === branch.id ? { ...b, monthly_fee } : b)); setMsg('اتحفظ سعر الفرع. القيمة الفارغة تستخدم السعر العام.'); };
  const setEngines = async (list: string[]) => { if (!sel) return; const { error } = await db().rpc('nv_set_engines', { p_tenant: sel.id, p_engines: list }); if (error) return err(error); const t = { ...sel, engines: list } as T; await loadT(); loadSel(t); };
  const [rb, setRb] = useState('retail'); const [rc, setRc] = useState(false);
  const resetActivity = async () => { if (!sel) return; const { error } = await db().rpc('nv_admin_reset_activity', { p_tenant: sel.id, p_activities: [rb], p_biz: rb }); setRc(false); if (error) return err(error); setMsg('اتغيّر النشاط واتمسحت البيانات القديمة'); await loadT(); const { data: t } = await db().from('tenants').select('*').eq('id', sel.id).single(); if (t) loadSel(t); };
  const ownerProfile = (t: T) => profiles.find(p => p.tenant_id === t.id && p.role === 'cfo');
  const ownerEmail = (t: T) => ownerProfile(t)?.email || t.owner_email || '';
  const filteredOwners: T[] = (() => {
    const q = search.trim().toLowerCase(); if (!q) return ts;
    return ts.filter((t: T) => [t.name, t.code, t.owner_email, ownerEmail(t), t.business_type].some(v => String(v || '').toLowerCase().includes(q)));
  })();
  const filteredVisitors: Visitor[] = (() => {
    const q = search.trim().toLowerCase(); if (!q) return visitors;
    return visitors.filter((v: Visitor) => [v.name, v.email, v.phone, v.tenant_name].some(x => String(x || '').toLowerCase().includes(q)));
  })();
  const so = sel?.settings?.weekly_off as number[] | undefined;
  const ownerCount = ts.length; const activeCount = ts.filter(t => t.is_active && t.sub_status !== 'expired').length;
  const visitorCount = visitors.length;
  return (<div className="pos admin-panel">
    <header className="admin-heading"><div><h3>{section === 'visitors' ? 'إدارة الزوار والعملاء' : 'إدارة المستخدمين وأصحاب الأنشطة'}</h3><p>{section === 'visitors' ? 'ملفات العملاء وسجلات تعاملاتهم عبر أنشطة Sahla.' : 'حسابات أصحاب الأنشطة والاشتراكات وفرق العمل.'}</p></div><button onClick={() => { loadT(); if (section === 'visitors') loadVisitors(); }}>تحديث البيانات</button></header>
    {msg && <div className="msg" onClick={() => setMsg('')}>{msg}</div>}
    {section === 'owners' && <>
      {!sel && <>
      <div className="admin-stats">
        <div className="admin-stat"><small>إجمالي الأنشطة</small><b>{ownerCount}</b></div>
        <div className="admin-stat"><small>نشطة حاليًا</small><b>{activeCount}</b></div>
        <div className="admin-stat"><small>تحتاج متابعة</small><b>{ts.filter(t => !t.is_active || t.sub_status === 'expired').length}</b></div>
      </div>
      <div className="card admin-directory">
        <div className="admin-section-head"><div><h4>دليل أصحاب الأنشطة</h4><small>ابحث بالاسم أو كود النشاط أو البريد الإلكتروني لصاحب الحساب.</small></div><span className="chip">{filteredOwners.length} حساب</span></div>
        <input className="admin-search" type="search" dir="auto" placeholder="ابحث بالبريد الإلكتروني أو اسم النشاط أو الكود…" value={search} onChange={e => setSearch(e.target.value)} />
        {!ownerGroup ? <div className="grid admin-account-grid">{ACTIVITY_GROUPS.map((g) => {
          const count = filteredOwners.filter((t) => belongsToActivityGroup(t, g.key)).length;
          if (!count) return null;
          return <button type="button" className="admin-account-card" key={g.key} onClick={() => setOwnerGroup(g.key)} style={{ textAlign: 'right', cursor: 'pointer' }}>
            <div className="admin-card-top"><div className="admin-avatar">▦</div><div className="admin-card-title"><b>{g.ar}</b><small>{g.en}</small></div><span className="chip">{count} نشاط</span></div>
            <div className="admin-card-owner">حسابات أصحاب الأنشطة المسجلين في هذا التصنيف</div>
            <div className="admin-card-bottom"><span className="chip ready">عرض الحسابات</span><span>فتح التصنيف ←</span></div>
          </button>;
        })}</div> : <>
        <div className="admin-section-head"><div><h4>{ACTIVITY_GROUPS.find((g) => g.key === ownerGroup)?.ar || 'تصنيف النشاط'}</h4><small>حسابات أصحاب الأنشطة التابعة لهذا التصنيف.</small></div><button type="button" onClick={() => setOwnerGroup(null)}>رجوع إلى أنواع الأنشطة</button></div>
        <div className="grid admin-account-grid">{filteredOwners.filter((t) => belongsToActivityGroup(t, ownerGroup)).map((t: T) => {
          const p = ownerProfile(t); const email = ownerEmail(t); const team = profiles.filter(x => x.tenant_id === t.id); const activeTeam = team.filter(x => x.is_active).length;
          const bs = TYPES.find(x => x[0] === t.business_type)?.[1] || t.business_type || 'لم يحدد';
          return <article className="admin-account-card" key={t.id}>
            <div className="admin-card-top">{brandProfiles[t.id]?.logo_url ? <img className="admin-avatar-img" src={brandProfiles[t.id].logo_url} alt="" /> : <div className="admin-avatar">{(t.name || '؟').trim().slice(0, 1)}</div>}<div className="admin-card-title"><b>{t.name}</b><small dir="ltr">{t.code || 'بدون كود'}</small></div><span className={'chip ' + (t.is_active ? 'ready' : 'cancelled')}>{t.is_active ? 'نشط' : 'موقوف'}</span></div>
            <div className="admin-email" dir="ltr">{email || 'لم يسجل صاحب الحساب بعد'}</div><div className="admin-card-owner">{p?.full_name || 'اسم صاحب الحساب غير مسجل بعد'}{brandProfiles[t.id]?.category ? ' · ' + brandProfiles[t.id].category : ''}</div>
            <div className="admin-meta-grid"><div><small>نوع النشاط</small><b>{bs}</b></div><div><small>الاشتراك</small><b>{subLabel(t)}</b></div><div><small>الفروع</small><b>{branchSummary[t.id]?.active || 0} نشط / {branchSummary[t.id]?.total || 0} إجمالي</b><small>{t.planned_branches || 1} ضمن الاشتراك</small></div><div><small>فريق العمل</small><b>{activeTeam} نشط / {team.length}</b></div></div>
            <div className="admin-card-bottom"><span className={'chip ' + (t.sub_status === 'expired' ? 'cancelled' : t.sub_status === 'trial' ? 'new' : 'ready')}>{t.sub_status === 'trial' ? 'تجربة حتى ' + dateLabel(t.trial_ends_at) : t.sub_status === 'expired' ? 'الاشتراك منتهي' : 'حتى ' + dateLabel(t.subscription_until)}</span><button className="pay" onClick={() => loadSel(t)}>إدارة الحساب والتفاصيل</button></div>
          </article>;
        })}</div></>}
        {ownerGroup && filteredOwners.length > 0 && !filteredOwners.some((t) => belongsToActivityGroup(t, ownerGroup)) && <div className="admin-empty">لا توجد حسابات في هذا التصنيف حسب البحث الحالي.</div>}
        {!filteredOwners.length && <div className="admin-empty">مفيش حسابات مطابقة للبحث.</div>}
      </div>
      <Billing />\n      <SupportReports />
      <div className="card"><h4>إضافة صاحب نشاط جديد</h4><div className="admin-form-grid"><input placeholder="اسم النشاط / الشركة" value={n} onChange={e => setN(e.target.value)} /><input dir="ltr" placeholder="كود النشاط (مثال: mall1)" value={code} onChange={e => setCode(e.target.value)} /><input dir="ltr" type="email" placeholder="البريد الإلكتروني لصاحب الحساب" value={oe} onChange={e => setOe(e.target.value)} /><label>عدد الفروع <input type="number" min="1" max="100" value={ob} onChange={e => setOb(e.target.value)} /></label><label>نوع الاشتراك <select value={os} onChange={e => setOs(e.target.value)}><option value="trial">تجربة 15 يوم</option><option value="active">مفعّل (مدفوع)</option></select></label></div><button className="pay" onClick={addTenant}>إضافة الحساب الرئيسي</button></div>
      </>}
      {sel && <div className="card admin-detail">
        <div className="admin-section-head"><div><h4>ملف النشاط: {sel.name}</h4><small>تفاصيل الحساب والإعدادات والتحكم في الاشتراك والفروع والفريق.</small></div><button onClick={() => setSel(null)}>رجوع لقائمة أصحاب الأنشطة</button></div>
        <div className="admin-owner-identity"><div><small>اسم صاحب الحساب</small><b>{ownerProfile(sel)?.full_name || 'لم يسجل الاسم بعد'}</b></div><div><small>البريد الإلكتروني</small><b dir="ltr">{ownerEmail(sel) || 'لم يسجل بعد'}</b></div><div><small>تاريخ إنشاء الحساب</small><b>{dateLabel(ownerProfile(sel)?.created_at || sel.created_at)}</b></div><div><small>حالة دخول صاحب الحساب</small><b>{ownerProfile(sel)?.is_active === false ? 'حساب المستخدم موقوف' : ownerProfile(sel) ? 'حساب المستخدم نشط' : 'بانتظار أول تسجيل دخول'}</b></div></div>
        <div className="admin-detail-grid">
          <label>اسم النشاط<input value={sel.name} onChange={e => setSel({ ...sel, name: e.target.value })} /></label>
          <label>البريد الإلكتروني للحساب الرئيسي<input dir="ltr" value={ownerEmail(sel) || '—'} readOnly /></label>
          <label>كود النشاط<input dir="ltr" value={sel.code || ''} onChange={e => setSel({ ...sel, code: e.target.value })} /></label>
          <label>عدد الفروع في الاشتراك<input type="number" min="1" max="100" value={sel.planned_branches || 1} onChange={e => setSel({ ...sel, planned_branches: Number(e.target.value) })} /></label>
          <label>السعر الشهري المخصص للشركة لكل فرع (بالجنيه)<input type="number" min="0" step="0.01" value={sel.monthly_fee_override==null?'':String(sel.monthly_fee_override/100)} placeholder="استخدم السعر العام" onChange={e=>setSel({...sel,monthly_fee_override:e.target.value===''?null:Math.round(Number(e.target.value)*100)})}/><small>اتركه فارغًا ليتبع السعر العام وخصومات عدد الفروع.</small></label>
          <label>حالة الاشتراك<select value={sel.sub_status || 'active'} onChange={e => upd({ sub_status: e.target.value })}><option value="trial">تجربة</option><option value="active">نشط / مدفوع</option><option value="expired">منتهي</option></select></label>
          <label>نهاية التجربة<input type="date" value={(sel.trial_ends_at || '').slice(0, 10)} onChange={e => upd({ trial_ends_at: e.target.value || null })} /></label>
          <label>نهاية الاشتراك<input type="date" value={(sel.subscription_until || '').slice(0, 10)} onChange={e => upd({ subscription_until: e.target.value || null })} /></label>
        </div>
        <div className="row"><button className="pay" onClick={() => upd({ name: sel.name.trim(), code: sel.code?.trim().toLowerCase() || null, planned_branches: Math.max(1, Number(sel.planned_branches) || 1), monthly_fee_override: sel.monthly_fee_override ?? null })}>حفظ بيانات النشاط</button><button onClick={() => upd({ has_branches: !sel.has_branches })}>{sel.has_branches ? 'تحويل لفرع واحد' : 'تفعيل الفروع المتعددة'}</button><button className={sel.is_active ? 'danger' : 'pay'} onClick={() => upd({ is_active: !sel.is_active })}>{sel.is_active ? 'إيقاف النشاط' : 'إعادة تفعيل النشاط'}</button></div>
        <div className="row">نوع النشاط: <b>{TYPES.find(x => x[0] === sel.business_type)?.[1] || sel.business_type}</b>{brandProfiles[sel.id]?.listed && <span className="chip ready">ظاهر في دليل الأنشطة</span>}{!(sel.activities || []).length && <span className="chip new">لم يحدد نشاطه بعد</span>}</div>
        <div className="admin-activity-tags"><b>الأنشطة المحددة:</b>{(sel.activities || []).length ? sel.activities!.map(a => <span className="chip" key={a}>{a}</span>) : <span>لا توجد أنشطة محددة</span>}</div>
        <div className="admin-activity-tags"><b>الوحدات المفعلة:</b>{(sel.modules || sel.engines || []).length ? (sel.modules || sel.engines || []).map(a => <span className="chip" key={a}>{a}</span>) : <span>لم يتم تفعيل وحدات بعد</span>}</div>
        <div className="card"><h4>تغيير النشاط (عملية مدمرة للبيانات)</h4><div className="row"><select value={rb} onChange={e => setRb(e.target.value)}>{TYPES.map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select>{!rc ? <button className="danger" onClick={() => setRc(true)}>تغيير النشاط</button> : <><b>سيتم حذف بيانات النشاط الحالية (الأصناف والفواتير والموظفين…). متأكد؟</b><button className="danger" onClick={resetActivity}>تأكيد الحذف وتغيير النشاط</button><button onClick={() => setRc(false)}>إلغاء</button></>}</div></div>
        {sel.business_type === 'restaurant' && <div className="card"><h4>إعدادات المطعم</h4>
          <div className="row"><label>رسوم التوصيل <input type="number" min="0" step="0.5" style={{ width: 90 }} defaultValue={(sel.settings?.delivery_fee || 0) / 100} onBlur={e => upd({ settings: { ...sel.settings, delivery_fee: Math.round(Number(e.target.value || 0) * 100) } } as any)} /></label><label><input type="checkbox" checked={sel.settings?.accepting !== false} onChange={e => upd({ settings: { ...sel.settings, accepting: e.target.checked } } as any)} /> يستقبل طلبات أونلاين</label></div>
          <small>موقع المطعم (للخريطة وحساب وقت الوصول): اضغط على الخريطة</small>
          <MapView height={240} pick={sel.settings?.lat && sel.settings?.lng ? { lat: Number(sel.settings.lat), lng: Number(sel.settings.lng) } : null} onPick={p => upd({ settings: { ...sel.settings, lat: p.lat, lng: p.lng } } as any)} />
          <div className="row">رابط صفحة الطلب للعملاء: <span dir="ltr">{sel.settings?.order_url || ORDER_URL}?c={sel.code}</span></div><small>الطاولات والـ QR والمنيو من حساب مدير المطعم.</small></div>}
        <h4>إعدادات الموظفين والرواتب</h4><div className="row">الإجازة الأسبوعية: {WEEKDAYS.map((d, i) => <label key={i}><input type="checkbox" checked={(so || [5]).includes(i)} onChange={e => upd({ settings: { ...sel.settings, weekly_off: e.target.checked ? [...(so || [5]), i] : (so || [5]).filter(x => x !== i) } } as any)} />{d}</label>)}</div>
        <label>أجر اليوم <select value={sel.settings?.salary_basis || 'thirty'} onChange={e => upd({ settings: { ...sel.settings, salary_basis: e.target.value } } as any)}><option value="thirty">الراتب ÷ 30</option><option value="scheduled">الراتب ÷ أيام العمل</option></select></label>
        <h4>الفروع</h4><small>يمكن تحديد سعر شهري مختلف لكل فرع. اترك السعر فارغًا لاستخدام سعر الفرع العام من إعدادات الاشتراك.</small><div className="grid">{branches.map(b => <div className="tile" key={b.id}><b>{b.name}</b><span className={'chip ' + (b.is_active ? 'ready' : 'cancelled')}>{b.is_active ? 'نشط' : 'موقوف'}</span><small>{b.address || 'لا يوجد عنوان مسجل'}</small><label>السعر الشهري للفرع (بالعملة الأساسية)<input type="number" min="0" step="0.01" defaultValue={b.monthly_fee == null ? '' : Number(b.monthly_fee) / 100} placeholder="السعر العام" onBlur={e => saveBranchFee(b, e.target.value)} /></label><small>{b.monthly_fee == null ? 'يتبع السعر العام' : 'سعر مخصص لهذا الفرع'}</small></div>)}</div>{sel.has_branches && <div className="row"><input placeholder="اسم فرع جديد" value={bn} onChange={e => setBn(e.target.value)} /><button onClick={addBranch}>إضافة فرع</button></div>}
        <Team tenantId={sel.id} biz={sel.business_type} engines={sel.engines || []} hasBranches={sel.has_branches} branches={branches} isSuper />
      </div>}
    </>}
    {section === 'visitors' && <>
      <div className="admin-stats"><div className="admin-stat"><small>إجمالي حسابات الزوار</small><b>{visitorCount}</b></div><div className="admin-stat"><small>حسابات المتاجر</small><b>{visitors.filter(v => v.kind === 'store').length}</b></div><div className="admin-stat"><small>حسابات المطاعم والخدمات</small><b>{visitors.filter(v => v.kind !== 'store').length}</b></div></div>
      <div className="card admin-directory"><div className="admin-section-head"><div><h4>دليل الزوار والعملاء</h4><small>حسابات زوار المتاجر والمطاعم، منفصلة تمامًا عن أصحاب الأنشطة.</small></div><button onClick={loadVisitors} disabled={visitorBusy}>{visitorBusy ? 'جاري التحديث…' : 'تحديث القائمة'}</button></div>
        <input className="admin-search" type="search" dir="auto" placeholder="ابحث باسم الزائر أو البريد أو الهاتف أو النشاط…" value={search} onChange={e => setSearch(e.target.value)} />
        {visitorError && <div className="msg">{visitorError}</div>}
        {visitorBusy ? <div className="admin-empty">جاري تحميل حسابات الزوار…</div> : <div className="grid admin-account-grid">{filteredVisitors.map((v: Visitor) => <article className="admin-account-card visitor-card" key={v.kind + v.id}>
          <div className="admin-card-top">{v.avatar_url ? <img className="admin-avatar-img" src={v.avatar_url} alt="" /> : <div className="admin-avatar">{(v.name || 'ز').trim().slice(0, 1)}</div>}<div className="admin-card-title"><b>{v.name || 'زائر بدون اسم'}</b><small>{v.kind === 'store' ? 'زائر متجر' : v.kind === 'restaurant' ? 'زائر مطعم' : 'عميل حجوزات خدمات'}</small></div><span className="chip">{v.provider || 'هاتف'}</span></div>
          <div className="admin-email" dir="ltr">{v.email || 'لا يوجد بريد إلكتروني'}</div>
          <div className="admin-meta-grid"><div><small>الهاتف</small><b dir="ltr">{v.phone || '—'}</b></div><div><small>النشاط المرتبط</small><b>{v.tenant_name}</b></div><div><small>الطلبات</small><b>{v.order_count}</b></div><div><small>إجمالي المشتريات</small><b>{fmt(v.total_spent)}</b></div></div>
          <div className="admin-card-bottom"><small>تاريخ التسجيل: {dateLabel(v.created_at)}</small><small>آخر طلب: {dateLabel(v.last_order_at)}</small></div>
        </article>)}</div>}
        {!visitorBusy && !visitorError && !filteredVisitors.length && <div className="admin-empty">لا توجد حسابات زوار مطابقة.</div>}
      </div>
    </>}
  </div>);
}
