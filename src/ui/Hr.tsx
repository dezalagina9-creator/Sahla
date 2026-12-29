import { useEffect, useMemo, useState } from 'react';
import { dailyPunches, monthStats, payroll, parseLogFile, toMinor, fmt, hasScreen, WEEKDAYS, type MonthStats, type SalaryBasis } from '../core';
import { db } from './cloud';
import { printHtml } from './hw';
import { hasBridge, bridgeInfo, pendingSerials } from './bridge';
import type { Ctx } from './session';
import { ImportButton } from './import/ExcelImportModal'; import { saveEmployees, employeesLoadExisting } from './import/savers'; import { EMPLOYEES_SCHEMA } from '../core';
type Emp = { id: string; branch_id: string | null; code: string | null; name: string; job_title: string | null; salary: number; fingerprint_pin: string | null; hire_date: string | null; is_active: boolean };
const ymd = (d: Date) => d.toISOString().slice(0, 10);
export default function Hr({ ctx, screen }: { ctx: Ctx; screen: 'hr_employees' | 'hr_devices' | 'hr_attendance' | 'hr_payroll' }) {
  return screen === 'hr_employees' ? <Employees ctx={ctx} /> : screen === 'hr_devices' ? <Devices ctx={ctx} /> : screen === 'hr_attendance' ? <Attendance ctx={ctx} /> : <Payroll ctx={ctx} />;
}
const useEmps = (ctx:Ctx) => { const [emps, setEmps] = useState<Emp[]>([]); const load = async () => { let q=db().from('employees').select('*').eq('tenant_id',ctx.profile.tenant_id).order('name'); const branchIds=ctx.profile.branch_ids||[]; if(ctx.profile.role!=='cfo'&&ctx.profile.role!=='super_admin'&&branchIds.length)q=q.in('branch_id',branchIds); const { data,error } = await q; if(!error)setEmps(data || []); }; useEffect(() => { load(); }, [ctx.profile.tenant_id,(ctx.profile.branch_ids||[]).join(','),ctx.profile.role]); return { emps, load }; };

function Employees({ ctx }: { ctx: Ctx }) {
  const { emps, load } = useEmps(ctx); const [f, setF] = useState({ name: '', code: '', job: '', salary: '', pin: '', hire: '', branch: ctx.profile.branch_ids?.[0] || ctx.branches[0]?.id || '' }); const [msg, setMsg] = useState('');
  const add = async () => { if (!f.name.trim()) return setMsg('اكتب الاسم'); const { error } = await db().from('employees').insert({ tenant_id: ctx.profile.tenant_id, branch_id: f.branch || null, name: f.name.trim(), code: f.code || null, job_title: f.job || null, salary: toMinor(f.salary || 0), fingerprint_pin: f.pin.trim() || null, hire_date: f.hire || null }); if (error) return setMsg(error.message.includes('emp_pin_uq') ? 'رقم البصمة مستخدم لموظف تاني' : error.message); setF({ ...f, name: '', code: '', job: '', salary: '', pin: '', hire: '' }); setMsg('اتضاف الموظف'); load(); };
  const toggle = async (e: Emp) => { await db().from('employees').update({ is_active: !e.is_active }).eq('id', e.id); load(); };
  const k = (key: keyof typeof f, ph: string, t = 'text') => <input type={t} placeholder={ph} value={f[key]} onChange={(e) => setF({ ...f, [key]: e.target.value })} />;
  return (<div className="pos"><div className="row"><h3>الموظفين</h3><span style={{ flex: 1 }} /><ImportButton schema={EMPLOYEES_SCHEMA} loadExisting={employeesLoadExisting} onImport={async (r) => { const o = await saveEmployees(ctx)(r); load(); return o; }} /></div>{msg && <div className="msg" onClick={() => setMsg('')}>{msg}</div>}
    <div className="card">{k('name', 'الاسم')}{k('code', 'كود الموظف')}{k('job', 'الوظيفة')}{k('salary', 'الراتب الشهري')}{k('pin', 'رقم الموظف على جهاز البصمة')}<label>تاريخ التعيين {k('hire', '', 'date')}</label>
      {ctx.hasBranches && <select value={f.branch} onChange={(e) => setF({ ...f, branch: e.target.value })}>{ctx.branches.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}</select>}<button className="pay" onClick={add}>إضافة موظف</button></div>
    <table><thead><tr><th>الاسم</th><th>الوظيفة</th><th>الراتب</th><th>رقم البصمة</th><th></th></tr></thead><tbody>{emps.map((e) => <tr key={e.id} style={{ opacity: e.is_active ? 1 : 0.5 }}><td>{e.name}</td><td>{e.job_title}</td><td>{fmt(Number(e.salary), ctx.currency)}</td><td>{e.fingerprint_pin}</td><td><button onClick={() => toggle(e)}>{e.is_active ? 'إيقاف' : 'تفعيل'}</button></td></tr>)}</tbody></table></div>);
}

const BRANDS = ['ZKTeco', 'Hikvision', 'Suprema', 'Anviz', 'Realand', 'Virdi', 'eSSL', 'Dahua', 'Granding', 'أخرى'];
function Devices({ ctx }: { ctx: Ctx }) {
  const empty = { name: '', brand: 'ZKTeco', model: '', serial: '', ip: '', port: '4370', comm: '', loc: '', notes: '', branch: ctx.profile.branch_ids?.[0] || ctx.branches[0]?.id || '' };
  const [devs, setDevs] = useState<any[]>([]); const [pend, setPend] = useState<any[]>([]); const [f, setF] = useState(empty); const [edit, setEdit] = useState<string | null>(null); const [msg, setMsg] = useState('');
  const load = async () => { setDevs((await db().from('att_devices').select('*').order('created_at')).data || []); const cloud = ((await db().from('att_pending_devices').select('*')).data || []) as any[]; const local = [...pendingSerials.keys()].filter((sn) => !cloud.some((c) => c.serial_no === sn)).map((sn) => ({ serial_no: sn })); setPend([...cloud, ...local]); };
  useEffect(() => { load(); const h = () => load(); window.addEventListener('adms-pending', h); return () => window.removeEventListener('adms-pending', h); }, []);
  const row = (serial: string, name: string) => ({ name: name || f.name || 'جهاز بصمة', brand: f.brand, model: f.model || null, serial_no: serial || null, ip_address: f.ip || null, port: f.port ? Number(f.port) : null, comm_key: f.comm || null, location: f.loc || null, notes: f.notes || null, branch_id: f.branch || null, protocol: serial ? 'adms' : 'manual' });
  const save = async (serial: string, name: string) => {
    if (!name && !f.name.trim()) return setMsg('اكتب اسم الجهاز');
    const r = edit ? await db().from('att_devices').update(row(serial, name)).eq('id', edit) : await db().from('att_devices').insert({ tenant_id: ctx.profile.tenant_id, ...row(serial, name) });
    if (r.error) return setMsg(r.error.message.includes('attdev_serial_uq') ? 'الرقم التسلسلي مسجّل لجهاز تاني' : r.error.message);
    if (serial) { pendingSerials.delete(serial); await db().from('att_pending_devices').delete().eq('serial_no', serial); } setF(empty); setEdit(null); setMsg(edit ? 'اتحدّث الجهاز' : 'اتضاف الجهاز'); load();
  };
  const startEdit = (d: any) => { setEdit(d.id); setF({ name: d.name || '', brand: d.brand || 'ZKTeco', model: d.model || '', serial: d.serial_no || '', ip: d.ip_address || '', port: d.port ? String(d.port) : '', comm: d.comm_key || '', loc: d.location || '', notes: d.notes || '', branch: d.branch_id || '' }); window.scrollTo(0, 0); };
  const toggle = async (d: any) => { await db().from('att_devices').update({ is_active: !d.is_active }).eq('id', d.id); load(); };
  const remove = async (d: any) => { const { error } = await db().from('att_devices').delete().eq('id', d.id); if (error) return setMsg(error.message); load(); };
  const url = (() => { try { return (JSON.parse(localStorage.getItem('nodeva-cfg') || '{}').url || '') + '/functions/v1/iclock'; } catch { return ''; } })();
  const k = (key: keyof typeof empty, ph: string, ltr = false) => <input dir={ltr ? 'ltr' : undefined} placeholder={ph} value={f[key]} onChange={(e) => setF({ ...f, [key]: e.target.value })} />;
  return (<div className="pos"><h3>أجهزة البصمة</h3>{msg && <div className="msg" onClick={() => setMsg('')}>{msg}</div>}
    {pend.length > 0 && <div className="card"><h4>أجهزة اتصلت وبانتظار الاعتماد</h4>{pend.map((p) => <div key={p.serial_no} className="row">الرقم التسلسلي {p.serial_no} <button onClick={() => save(p.serial_no, 'جهاز ' + p.serial_no)}>اعتماد وربطه بالفرع</button></div>)}</div>}
    <div className="card"><h4>{edit ? 'تعديل جهاز' : 'إضافة جهاز بصمة'}</h4>{k('name', 'اسم الجهاز (مثال: بصمة المدخل)')}
      <select value={f.brand} onChange={(e) => setF({ ...f, brand: e.target.value })}>{BRANDS.map((b) => <option key={b}>{b}</option>)}</select>{k('model', 'الموديل (اختياري)')}{k('serial', 'الرقم التسلسلي SN (للربط التلقائي)', true)}
      <div className="row">{k('ip', 'عنوان IP (اختياري)', true)}{k('port', 'المنفذ', true)}{k('comm', 'كلمة الاتصال Comm Key', true)}</div>{k('loc', 'مكان الجهاز')}{k('notes', 'ملاحظات')}
      {ctx.hasBranches && <select value={f.branch} onChange={(e) => setF({ ...f, branch: e.target.value })}>{ctx.branches.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}</select>}
      <div className="row"><button className="pay" onClick={() => save(f.serial.trim(), f.name)}>{edit ? 'حفظ التعديل' : 'إضافة'}</button>{edit && <button onClick={() => { setEdit(null); setF(empty); }}>إلغاء</button>}</div></div>
    <DeviceSetup />
    <table><thead><tr><th>الجهاز</th><th>الماركة</th><th>SN</th><th>IP</th><th>آخر اتصال</th><th></th></tr></thead><tbody>{devs.map((d) => <tr key={d.id} style={{ opacity: d.is_active === false ? 0.5 : 1 }}><td>{d.name}</td><td>{d.brand} {d.model}</td><td>{d.serial_no}</td><td>{d.ip_address}{d.port ? ':' + d.port : ''}</td><td>{d.last_seen ? new Date(d.last_seen).toLocaleString('ar-EG') : '—'}</td><td><button onClick={() => startEdit(d)}>تعديل</button><button onClick={() => toggle(d)}>{d.is_active === false ? 'تفعيل' : 'إيقاف'}</button><button onClick={() => remove(d)}>حذف</button></td></tr>)}</tbody></table></div>);
}

const Copy = ({ label, value }: { label: string; value: string }) => { const [ok, setOk] = useState(false); return (<div className="row"><span style={{ minWidth: 150 }}>{label}</span><code dir="ltr" style={{ wordBreak: 'break-all' }}>{value}</code><button onClick={async () => { try { await navigator.clipboard.writeText(value); setOk(true); setTimeout(() => setOk(false), 1500); } catch { /* */ } }}>{ok ? 'اتنسخ' : 'نسخ'}</button></div>); };
/** الإعدادات اللي المشتري يكتبها جوه جهاز البصمة نفسه: عنوان الكمبيوتر على الشبكة المحلية (من غير دومين) */
function DeviceSetup() {
  const [info, setInfo] = useState<{ port: number; ips: string[] } | null>(null);
  useEffect(() => { if (hasBridge()) bridgeInfo().then(setInfo).catch(() => {}); }, []);
  if (!hasBridge()) return (<div className="card"><h4>الربط التلقائي بالجهاز</h4><p>الاستقبال التلقائي من جهاز البصمة بيشتغل من نسخة الويندوز المثبّتة على كمبيوتر المتجر (متصل بنفس شبكة الجهاز). من هنا على التليفون تقدر تضيف الأجهزة وتستورد ملف الحضور من «سجل الحضور».</p></div>);
  return (<div className="card"><h4>الإعدادات اللي تتكتب جوه الجهاز نفسه</h4><p>من قائمة الجهاز: الاتصال ← إعدادات السحابة (Cloud Server / ADMS)، واكتب القيم دي. الكمبيوتر ده لازم يفضل شغّال والبرنامج مفتوح ومسجّل دخول.</p>
    {(info?.ips || []).map((ip) => <Copy key={ip} label="عنوان السيرفر (IP الكمبيوتر)" value={ip} />)}{!info?.ips?.length && <div className="msg">الكمبيوتر مش متصل بشبكة.</div>}
    <Copy label="المنفذ (Port)" value={String(info?.port || 8081)} /><Copy label="البروتوكول" value="ADMS / Push (HTTP عادي، من غير HTTPS)" /><Copy label="الإرسال الفوري (Realtime)" value="تشغيل" />
    <small>أول مرة هيطلب ويندوز السماح للبرنامج بالشبكة: اضغط Allow. الجهاز بيبعت رقمه التسلسلي لوحده، وبيظهر هنا «بانتظار الاعتماد».</small></div>);
}

function Attendance({ ctx }: { ctx: Ctx }) {
  const { emps } = useEmps(ctx); const [from, setFrom] = useState(ymd(new Date(Date.now() - 6 * 864e5))); const [to, setTo] = useState(ymd(new Date())); const [emp, setEmp] = useState(''); const [rows, setRows] = useState<any[]>([]); const [msg, setMsg] = useState('');
  const load = async () => { let q = db().from('att_logs').select('employee_id,pin,ts').gte('ts', from + ' 00:00:00').lt('ts', ymd(new Date(new Date(to).getTime() + 864e5)) + ' 00:00:00').order('ts').limit(20000); if (emp) q = q.eq('employee_id', emp); const { data, error } = await q; if (error) setMsg(error.message); setRows(data || []); }; useEffect(() => { load(); }, [from, to, emp]);
  const view = useMemo(() => { const by = new Map<string, string[]>(); rows.forEach((r) => { const k = r.employee_id || 'pin:' + r.pin; by.set(k, [...(by.get(k) || []), String(r.ts).replace('T', ' ')]); });
    return [...by.entries()].flatMap(([k, ts]) => { const e = emps.find((x) => x.id === k); return dailyPunches(ts).map((d) => ({ name: e?.name || 'غير مربوط (بصمة ' + k.replace('pin:', '') + ')', ...d, wd: WEEKDAYS[new Date(d.date + 'T00:00:00Z').getUTCDay()] })); }).sort((a, b) => (a.date < b.date ? 1 : -1)); }, [rows, emps]);
  const importFile = async (file: File) => { const punches = parseLogFile(await file.text()); if (!punches.length) return setMsg('الملف مفيهوش بصمات مفهومة. الصيغة: رقم الموظف، التاريخ والوقت.');
    const pins = new Map(emps.filter((e) => e.fingerprint_pin).map((e) => [e.fingerprint_pin!, e])); const recs = punches.map((p) => ({ tenant_id: ctx.profile.tenant_id, branch_id: pins.get(p.pin)?.branch_id || ctx.profile.branch_ids?.[0] || null, employee_id: pins.get(p.pin)?.id || null, pin: p.pin, ts: p.ts, source: 'import', created_by: ctx.profile.user_id }));
    for (let i = 0; i < recs.length; i += 500) { const { error } = await db().from('att_logs').upsert(recs.slice(i, i + 500), { onConflict: 'tenant_id,pin,ts', ignoreDuplicates: true }); if (error) return setMsg(error.message); } setMsg(`اتستورد ${recs.length} بصمة (المكرر بيتجاهل)`); load(); };
  const [mp, setMp] = useState({ emp: '', dt: '' });
  const manual = async () => { const e = emps.find((x) => x.id === mp.emp); if (!e?.fingerprint_pin || !mp.dt) return setMsg('اختار موظف له رقم بصمة وحدد الوقت'); const { error } = await db().from('att_logs').insert({ tenant_id: ctx.profile.tenant_id, branch_id: e.branch_id, employee_id: e.id, pin: e.fingerprint_pin, ts: mp.dt.replace('T', ' ') + ':00', source: 'manual', created_by: ctx.profile.user_id }); if (error) return setMsg(error.message); setMsg('اتسجّلت البصمة'); load(); };
  return (<div className="pos"><h3>سجل الحضور والانصراف</h3>{msg && <div className="msg" onClick={() => setMsg('')}>{msg}</div>}
    <div className="row"><label>من <input type="date" value={from} onChange={(e) => setFrom(e.target.value)} /></label><label>إلى <input type="date" value={to} onChange={(e) => setTo(e.target.value)} /></label><select value={emp} onChange={(e) => setEmp(e.target.value)}><option value="">كل الموظفين</option>{emps.map((e) => <option key={e.id} value={e.id}>{e.name}</option>)}</select></div>
    <table><thead><tr><th>الموظف</th><th>التاريخ</th><th>اليوم</th><th>حضور</th><th>انصراف</th></tr></thead><tbody>{view.map((v, i) => <tr key={i}><td>{v.name}</td><td>{v.date}</td><td>{v.wd}</td><td>{v.in}</td><td>{v.out || '—'}</td></tr>)}</tbody></table>{!view.length && <div>مفيش بصمات في الفترة دي.</div>}
    <div className="card"><h4>استيراد ملف من الجهاز</h4><input type="file" accept=".csv,.txt,.dat,.log" onChange={(e) => e.target.files?.[0] && importFile(e.target.files[0])} /></div>
    <div className="card"><h4>تسجيل بصمة يدوي</h4><div className="row"><select value={mp.emp} onChange={(e) => setMp({ ...mp, emp: e.target.value })}><option value="">الموظف</option>{emps.map((e) => <option key={e.id} value={e.id}>{e.name}</option>)}</select><input type="datetime-local" value={mp.dt} onChange={(e) => setMp({ ...mp, dt: e.target.value })} /><button onClick={manual}>تسجيل</button></div></div></div>);
}

function Payroll({ ctx }: { ctx: Ctx }) {
  const { emps } = useEmps(ctx); const now = new Date(); const [ym, setYm] = useState(`${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}`); const [empId, setEmpId] = useState(''); const [branchId,setBranchId]=useState(ctx.profile.branch_ids?.[0]||ctx.branches[0]?.id||'');
  const [basis, setBasis] = useState<SalaryBasis>('thirty'); const [weekOff, setWeekOff] = useState<number[]>([5]); const [holidays, setHolidays] = useState(''); const [showPresent, setShowPresent] = useState(false); const [showAbsent, setShowAbsent] = useState(true);
  const [bonus, setBonus] = useState(''); const [other, setOther] = useState(''); const [res, setRes] = useState<any[]>([]); const [msg, setMsg] = useState('');
  useEffect(() => { db().from('tenants').select('settings').eq('id', ctx.profile.tenant_id!).single().then(({ data }) => { const s = data?.settings as any; if (s?.weekly_off) setWeekOff(s.weekly_off); if (s?.salary_basis) setBasis(s.salary_basis); }); }, []);
  const run = async () => {
    const [y, m] = ym.split('-').map(Number); const list = emps.filter((e) => e.is_active && (!branchId || e.branch_id===branchId) && (!empId || e.id === empId)); const first = `${ym}-01 00:00:00`; const next = ymd(new Date(Date.UTC(y, m, 1))) + ' 00:00:00';
    let attendanceQuery=db().from('att_logs').select('employee_id,ts').gte('ts', first).lt('ts', next).limit(50000); if(branchId) attendanceQuery=attendanceQuery.eq('branch_id',branchId); const { data, error } = await attendanceQuery; if (error) return setMsg(error.message);
    let adjustments:any[]=[]; let loans:any[]=[]; let leaves:any[]=[];
    if(list.length){
      let adjustmentQuery=db().from('hr_financial_items').select('employee_id,item_type,amount').eq('status','active').in('employee_id',list.map(e=>e.id)).gte('effective_date',first.slice(0,10)).lt('effective_date',next.slice(0,10)).in('item_type',['bonus','penalty','absence_deduction','late_deduction','other_deduction']);
      if(branchId) adjustmentQuery=adjustmentQuery.eq('branch_id',branchId);
      const {data:adjustmentRows,error:adjustmentError}=await adjustmentQuery;
      if(adjustmentError)return setMsg('تعذر تحميل مكافآت وخصومات الموارد البشرية: '+adjustmentError.message);
      adjustments=adjustmentRows||[];
      let loanQuery=db().from('hr_financial_items').select('employee_id,amount,remaining_amount,installments').eq('status','active').in('employee_id',list.map(e=>e.id)).in('item_type',['advance','loan']).lt('effective_date',next.slice(0,10)).gt('remaining_amount',0);
      if(branchId) loanQuery=loanQuery.eq('branch_id',branchId);
      const {data:loanRows,error:loanError}=await loanQuery;
      if(loanError)return setMsg('تعذر تحميل أقساط السلف والقروض: '+loanError.message);
      loans=loanRows||[];
      let leaveQuery=db().from('hr_leave_requests').select('employee_id,leave_type,start_date,end_date,days').eq('status','approved').in('employee_id',list.map(e=>e.id)).lt('start_date',next.slice(0,10)).gte('end_date',first.slice(0,10));
      if(branchId) leaveQuery=leaveQuery.eq('branch_id',branchId);
      const {data:leaveRows,error:leaveError}=await leaveQuery;
      if(leaveError)return setMsg('تعذر تحميل الإجازات المعتمدة: '+leaveError.message);
      leaves=leaveRows||[];
    }
    const hol = holidays.split(/[\s,]+/).filter((x) => /^\d{4}-\d{2}-\d{2}$/.test(x)); const today = ymd(new Date()); const out: any[] = [];
    const monthStart=ym+'-01'; const monthEnd=ymd(new Date(Date.UTC(y,m,0)));
    const scheduledInRange=(from:string,to:string)=>{let count=0;const d=new Date(from+'T00:00:00Z');const end=new Date(to+'T00:00:00Z');while(d<=end){const date=d.toISOString().slice(0,10);if(!weekOff.includes(d.getUTCDay())&&!hol.includes(date))count++;d.setUTCDate(d.getUTCDate()+1);}return count;};
    for (const e of list) {
      const attended=new Set((data || []).filter((r: any) => r.employee_id === e.id).map((r: any) => String(r.ts).slice(0, 10)));
      const employeeLeaves=leaves.filter((l:any)=>l.employee_id===e.id);
      const unpaidLeaveWeights=new Map<string,number>(); const paidLeaveDates=new Set<string>();
      for(const leave of employeeLeaves){
        const from=leave.start_date>monthStart?leave.start_date:monthStart;
        const to=leave.end_date<monthEnd?leave.end_date:monthEnd;
        if(from>to)continue;
        const fullScheduled=scheduledInRange(leave.start_date,leave.end_date);
        const monthScheduled=scheduledInRange(from,to);
        const requested=Number(leave.days)||fullScheduled;
        const monthDays=fullScheduled>0?requested*monthScheduled/fullScheduled:0;
        const weight=Math.min(1,monthDays/Math.max(1,monthScheduled));
        for(let d=new Date(from+'T00:00:00Z'),end=new Date(to+'T00:00:00Z');d<=end;d.setUTCDate(d.getUTCDate()+1)){
          const date=d.toISOString().slice(0,10);
          const scheduled=!weekOff.includes(d.getUTCDay())&&!hol.includes(date);
          if(scheduled){if(leave.leave_type==='unpaid'){if(!attended.has(date))unpaidLeaveWeights.set(date,Math.max(unpaidLeaveWeights.get(date)||0,weight));}else paidLeaveDates.add(date);}
          attended.add(date);
        }
      }
      for(const date of paidLeaveDates)unpaidLeaveWeights.delete(date);
      const unpaidLeaveDays=Array.from(unpaidLeaveWeights.values()).reduce((sum,n)=>sum+n,0);
      const st: MonthStats = monthStats(y, m, weekOff, hol, attended, today, e.hire_date || undefined);
      const dailyRate=basis==='thirty'?Number(e.salary)/30:Number(e.salary)/Math.max(1,st.scheduledDays);
      const unpaidLeaveDeduction=Math.round(dailyRate*unpaidLeaveDays);
      const employeeItems=adjustments.filter((a:any)=>a.employee_id===e.id);
      const recordedBonus=employeeItems.filter((a:any)=>a.item_type==='bonus').reduce((sum:number,a:any)=>sum+Number(a.amount||0),0);
      const recordedDeduction=employeeItems.filter((a:any)=>a.item_type!=='bonus').reduce((sum:number,a:any)=>sum+Number(a.amount||0),0);
      const loanInstallment=loans.filter((a:any)=>a.employee_id===e.id).reduce((sum:number,a:any)=>sum+Math.min(Number(a.remaining_amount||0),Math.ceil(Number(a.amount||0)/Math.max(1,Number(a.installments)||1))),0);
      out.push({e,st,recordedBonus,recordedDeduction,loanInstallment,unpaidLeaveDays,unpaidLeaveDeduction,slip:payroll(Number(e.salary),st,basis,toMinor(bonus||0)+recordedBonus,toMinor(other||0)+recordedDeduction+loanInstallment+unpaidLeaveDeduction)});
    }
    setRes(out); setMsg(out.length ? '' : 'مفيش موظفين');
  };
  const slipHtml = (r: any) => `<div style="width:80mm;padding:4mm;font-size:12px;line-height:1.6"><div style="text-align:center;font-weight:700;font-size:15px">قسيمة راتب</div><div style="text-align:center">${ym}</div><hr>
    <div>الموظف: ${r.e.name}</div><div>الوظيفة: ${r.e.job_title || ''}</div><hr><div>الراتب الأساسي: ${fmt(r.slip.salary, ctx.currency)}</div><div>أيام الحضور: ${r.st.presentDays} من ${r.st.scheduledDays}</div><div>أيام الغياب: ${r.slip.absentDays}</div><div>أجر اليوم: ${fmt(r.slip.dailyRate, ctx.currency)}</div><div>خصم الغياب التلقائي: ${fmt(r.slip.deduction, ctx.currency)}</div>${r.recordedBonus ? `<div>مكافآت مسجلة في HR: ${fmt(r.recordedBonus, ctx.currency)}</div>` : ''}${r.recordedDeduction ? `<div>جزاءات وخصومات مسجلة في HR: ${fmt(r.recordedDeduction, ctx.currency)}</div>` : ''}${r.loanInstallment ? `<div>قسط سلفة/قرض متوقع: ${fmt(r.loanInstallment,ctx.currency)}</div>` : ''}${r.unpaidLeaveDays ? `<div>إجازة بدون أجر: ${r.unpaidLeaveDays.toFixed(2)} يوم — ${fmt(r.unpaidLeaveDeduction,ctx.currency)}</div>` : ''}${r.slip.bonus-r.recordedBonus ? `<div>علاوة إضافية: ${fmt(r.slip.bonus-r.recordedBonus, ctx.currency)}</div>` : ''}${r.slip.otherDeduction-r.recordedDeduction-r.loanInstallment ? `<div>خصومات أخرى: ${fmt(r.slip.otherDeduction-r.recordedDeduction-r.loanInstallment, ctx.currency)}</div>` : ''}<div style="font-weight:700;font-size:14px">صافي الراتب: ${fmt(r.slip.net, ctx.currency)}</div>
    ${showAbsent && r.st.absentDates.length ? `<hr><div style="font-weight:700">أيام الغياب</div>${r.st.absentDates.map((a: any) => `<div>${a.date} — ${a.weekday}</div>`).join('')}` : ''}
    ${showPresent && r.st.presentDates.length ? `<hr><div style="font-weight:700">أيام الحضور</div>${r.st.presentDates.map((d: string) => `<div>${d} — ${WEEKDAYS[new Date(d + 'T00:00:00Z').getUTCDay()]}</div>`).join('')}` : ''}</div>`;
  const total = res.reduce((s, r) => s + r.slip.net, 0);
  return (<div className="pos"><h3>الرواتب</h3><small>المعاينة تراعي الإجازات المعتمدة (الإجازة بدون أجر تُخصم منفصلة)، وتشمل مكافآت وخصومات الشهر، وتقدّر قسط السلفة/القرض من الرصيد المتبقي. خصم الغياب اليدوي يضاف إلى الخصم التلقائي. لا يتم اعتماد المسير أو صرفه أو إنشاء قيد محاسبي من هذه الشاشة حتى الآن.</small>{msg && <div className="msg">{msg}</div>}
    <div className="card"><div className="row">{ctx.branches.length>0&&<label>الفرع <select value={branchId} onChange={e=>{setBranchId(e.target.value);setEmpId('');setRes([]);}}>{ctx.branches.map(b=><option key={b.id} value={b.id}>{b.name}</option>)}</select></label>}<label>الشهر <input type="month" value={ym} onChange={(e) => setYm(e.target.value)} /></label><select value={empId} onChange={(e) => setEmpId(e.target.value)}><option value="">كل الموظفين</option>{emps.map((e) => <option key={e.id} value={e.id}>{e.name}</option>)}</select></div>
      <div className="row"><label>أجر اليوم <select value={basis} onChange={(e) => setBasis(e.target.value as SalaryBasis)}><option value="thirty">الراتب ÷ 30</option><option value="scheduled">الراتب ÷ أيام العمل الفعلية</option></select></label></div>
      <div className="row">الإجازة الأسبوعية: {WEEKDAYS.map((n, i) => <label key={i}><input type="checkbox" checked={weekOff.includes(i)} onChange={(e) => setWeekOff(e.target.checked ? [...weekOff, i] : weekOff.filter((x) => x !== i))} />{n}</label>)}</div>
      <input dir="ltr" placeholder="عطلات رسمية: 2026-11-10, 2026-11-11" value={holidays} onChange={(e) => setHolidays(e.target.value)} />
      <div className="row"><input inputMode="decimal" placeholder="علاوة" value={bonus} onChange={(e) => setBonus(e.target.value)} /><input inputMode="decimal" placeholder="خصومات أخرى" value={other} onChange={(e) => setOther(e.target.value)} /></div>
      <div className="row"><label><input type="checkbox" checked={showAbsent} onChange={(e) => setShowAbsent(e.target.checked)} /> اطبع أيام الغياب (التاريخ واليوم)</label><label><input type="checkbox" checked={showPresent} onChange={(e) => setShowPresent(e.target.checked)} /> اطبع أيام الحضور</label></div>
      <button className="pay" onClick={run}>احسب الرواتب</button></div>
    {res.length > 0 && <><div className="card total">إجمالي الرواتب: {fmt(total, ctx.currency)}</div><table><thead><tr><th>الموظف</th><th>الأساسي</th><th>حضور</th><th>غياب</th><th>خصم الغياب</th><th>إجازة بدون أجر</th><th>مكافآت/خصومات HR</th><th>الصافي</th><th></th></tr></thead><tbody>{res.map((r) => <tr key={r.e.id}><td>{r.e.name}</td><td>{fmt(r.slip.salary, ctx.currency)}</td><td>{r.st.presentDays}</td><td>{r.slip.absentDays}</td><td>{fmt(r.slip.deduction, ctx.currency)}</td><td>{fmt(r.unpaidLeaveDeduction,ctx.currency)}</td><td>{fmt(r.recordedBonus-r.recordedDeduction-r.loanInstallment,ctx.currency)}</td><td><b>{fmt(r.slip.net, ctx.currency)}</b></td><td><button onClick={() => printHtml(slipHtml(r), 'size:80mm auto;margin:0')}>طباعة القسيمة</button></td></tr>)}</tbody></table></>}</div>);
}
export { hasScreen };
