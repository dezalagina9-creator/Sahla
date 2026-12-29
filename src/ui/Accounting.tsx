import { useEffect, useMemo, useState } from 'react';
import { fmt, journalTotals, validateJournal } from '../core';
import { db } from './cloud';
import type { Ctx } from './session';

type Screen = 'acc_accounts' | 'acc_journals' | 'acc_expenses' | 'acc_transfers' | 'acc_trial_balance' | 'acc_profit_loss' | 'acc_balance_sheet';
type Account = { id: string; parent_id: string | null; code: string; name: string; name_en: string | null; account_type: string; normal_balance: string; is_group: boolean; is_active: boolean; allow_manual_entry: boolean };
type Balance = { account_id: string; code: string; name: string; parent_id: string | null; account_type: string; normal_balance: string; debit: number; credit: number; debit_balance: number; credit_balance: number };
type DraftLine = { account_id: string; debit: string; credit: string; description: string };
const SCREENS: { key: Screen; name: string }[] = [
  { key: 'acc_accounts', name: 'شجرة الحسابات' },
  { key: 'acc_journals', name: 'القيود اليومية' },
  { key: 'acc_expenses', name: 'سندات المصروفات' },
  { key: 'acc_transfers', name: 'تحويلات الخزينة والبنوك' },
  { key: 'acc_trial_balance', name: 'ميزان المراجعة' },
  { key: 'acc_profit_loss', name: 'قائمة الدخل' },
  { key: 'acc_balance_sheet', name: 'الميزانية العمومية' },
];
const TYPE: Record<string, string> = { asset: 'أصول', liability: 'التزامات', equity: 'حقوق ملكية', revenue: 'إيرادات', expense: 'مصروفات' };
const minor = (value: string) => { const normalized = String(value).replace(/[٠-٩]/g, (d) => String('٠١٢٣٤٥٦٧٨٩'.indexOf(d))).replace(/[٬,]/g, '').replace('٫', '.').trim(); const n = Number(normalized); return Number.isFinite(n) && n > 0 ? Math.round(n * 100) : 0; };
const today = () => { const d = new Date(); return [d.getFullYear(), String(d.getMonth() + 1).padStart(2, '0'), String(d.getDate()).padStart(2, '0')].join('-'); };
const blankLine = (): DraftLine => ({ account_id: '', debit: '', credit: '', description: '' });

export default function Accounting({ ctx, screen, allowed }: { ctx: Ctx; screen: Screen; allowed: string[] }) {
  const [section, setSection] = useState<Screen>(screen);
  const [accounts, setAccounts] = useState<Account[]>([]);
  const [journals, setJournals] = useState<any[]>([]);
  const [balances, setBalances] = useState<Balance[]>([]);
  const [expenses, setExpenses] = useState<any[]>([]);
  const [transfers, setTransfers] = useState<any[]>([]);
  const [dailyCosts,setDailyCosts]=useState<any[]>([]);
  const [transferDate, setTransferDate] = useState(today());
  const [fromAccountId, setFromAccountId] = useState('');
  const [toAccountId, setToAccountId] = useState('');
  const [transferAmount, setTransferAmount] = useState('');
  const [transferDescription, setTransferDescription] = useState('');
  const [expenseDate, setExpenseDate] = useState(today());
  const [expenseAccountId, setExpenseAccountId] = useState('');
  const [paymentAccountId, setPaymentAccountId] = useState('');
  const [expenseAmount, setExpenseAmount] = useState('');
  const [expenseDescription, setExpenseDescription] = useState('');
  const [receiptUrl, setReceiptUrl] = useState('');
  const [from, setFrom] = useState(() => new Date(new Date().getFullYear(), 0, 1).toISOString().slice(0, 10));
  const [to, setTo] = useState(today());
  const [branch, setBranch] = useState('');
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState('');
  const [description, setDescription] = useState('');
  const [entryDate, setEntryDate] = useState(today());
  const [lines, setLines] = useState<DraftLine[]>([blankLine(), blankLine()]);
  const [newAccount, setNewAccount] = useState({ code: '', name: '', name_en: '', parent_id: '', normal_balance: 'debit' });
  const canPost = ctx.profile.role === 'cfo' || ctx.profile.role === 'accountant';
  const visibleScreens = SCREENS.filter((item) => allowed.includes(item.key));
  useEffect(() => setSection(screen), [screen]);

  const load = async () => {
    setBusy(true); setMsg('');
    const seeded = await db().rpc('finance_ensure_chart');
    if (seeded.error) { setBusy(false); setMsg(seeded.error.message); return; }
    const journalQuery = db().from('finance_journals').select('id,entry_no,entry_date,description,status,branch_id,total_debit,total_credit,created_at').gte('entry_date', from || '1900-01-01').lte('entry_date', to || today()).order('entry_date', { ascending: false }).limit(200);
    const expenseQuery = db().from('finance_expenses').select('id,expense_no,expense_date,description,amount,expense_account_id,payment_account_id,branch_id,receipt_url,journal_id').gte('expense_date', from || '1900-01-01').lte('expense_date', to || today()).order('expense_date', { ascending: false }).limit(100);
    const transferQuery = db().from('finance_cash_transfers').select('id,transfer_no,transfer_date,from_account_id,to_account_id,amount,description,branch_id,journal_id').gte('transfer_date', from || '1900-01-01').lte('transfer_date', to || today()).order('transfer_date', { ascending: false }).limit(100);
    if (branch) { journalQuery.eq('branch_id', branch); expenseQuery.eq('branch_id', branch); transferQuery.eq('branch_id', branch); }
    const dailyQuery = section === 'acc_profit_loss' ? db().rpc('finance_daily_cost_report',{p_from:from||null,p_to:to||today(),p_branch_id:branch||null}) : Promise.resolve({data:[],error:null});
    const [a, j, b, e, tr, dr] = await Promise.all([
      db().from('finance_accounts').select('id,parent_id,code,name,name_en,account_type,normal_balance,is_group,is_active,allow_manual_entry').order('code'),
      journalQuery,
      db().rpc('finance_trial_balance', { p_from: section === 'acc_profit_loss' ? (from || null) : null, p_to: to || today(), p_branch_id: branch || null }),
      expenseQuery,
      transferQuery,
      dailyQuery,
    ]);
    setBusy(false);
    if (a.error) return setMsg(a.error.message);
    if (j.error) return setMsg(j.error.message);
    if (b.error) return setMsg(b.error.message);
    if (e.error) return setMsg(e.error.message);
    if (tr.error) return setMsg(tr.error.message);
    if (dr.error) return setMsg(dr.error.message);
    setAccounts((a.data || []) as Account[]);
    setJournals((j.data || []) as any[]);
    setBalances((b.data || []) as Balance[]);
    setExpenses((e.data || []) as any[]);
    setTransfers((tr.data || []) as any[]);
    setDailyCosts((dr.data || []) as any[]);
  };
  useEffect(() => { void load(); }, [section, from, to, branch]);

  const leafAccounts = useMemo(() => accounts.filter((a) => !a.is_group && a.is_active && a.allow_manual_entry), [accounts]);
  const groupAccounts = useMemo(() => accounts.filter((a) => a.is_group && a.is_active), [accounts]);
  const expenseAccounts = useMemo(() => leafAccounts.filter((a) => a.account_type === 'expense'), [leafAccounts]);
  const cashBankParentId = accounts.find((a) => a.code === '1100')?.id;
  const paymentAccounts = useMemo(() => leafAccounts.filter((a) => a.account_type === 'asset' && a.normal_balance === 'debit' && (a.code === '1110' || a.code === '1120' || a.parent_id === cashBankParentId)), [leafAccounts, cashBankParentId]);
  const cashBankAccounts = paymentAccounts;
  useEffect(() => { if (!paymentAccountId) setPaymentAccountId(accounts.find((a) => a.code === '1110')?.id || ''); if (!fromAccountId) setFromAccountId(accounts.find((a) => a.code === '1110')?.id || ''); if (!toAccountId) setToAccountId(accounts.find((a) => a.code === '1120')?.id || ''); }, [accounts, paymentAccountId, fromAccountId, toAccountId]);
  const totals = useMemo(() => journalTotals(lines.map((l) => ({ account_id: l.account_id, debit: minor(l.debit), credit: minor(l.credit) }))), [lines]);
  const depth = (account: Account) => {
    let d = 0, parent = account.parent_id; const seen = new Set<string>();
    while (parent && !seen.has(parent)) { seen.add(parent); const p = accounts.find((a) => a.id === parent); if (!p) break; d++; parent = p.parent_id; }
    return d;
  };
  const updateLine = (index: number, patch: Partial<DraftLine>) => setLines((old) => old.map((line, i) => i === index ? { ...line, ...patch } : line));
  const post = async () => {
    const payload = lines.map((l) => ({ account_id: l.account_id, debit: minor(l.debit), credit: minor(l.credit), description: l.description.trim() || null }));
    const validation = validateJournal(payload);
    if (validation) return setMsg(validation);
    if (!description.trim()) return setMsg('اكتب شرح القيد');
    setBusy(true); setMsg('');
    const { data, error } = await db().rpc('finance_post_journal', {
      p_entry_date: entryDate, p_description: description.trim(), p_branch_id: branch || null,
      p_lines: payload, p_idempotency_key: crypto.randomUUID(),
    });
    setBusy(false);
    if (error) return setMsg(error.message);
    setDescription(''); setLines([blankLine(), blankLine()]); await load();
    setMsg((data as any)?.duplicate ? 'القيد مسجل بالفعل' : 'تم ترحيل القيد بنجاح');
  };
  const addAccount = async () => {
    const parent = groupAccounts.find((a) => a.id === newAccount.parent_id);
    if (!newAccount.code.trim() || !newAccount.name.trim() || !parent) return setMsg('أكمل كود واسم الحساب واختار الحساب الأب');
    setBusy(true); setMsg('');
    const { error } = await db().rpc('finance_create_account', {
      p_code: newAccount.code.trim(), p_name: newAccount.name.trim(), p_name_en: newAccount.name_en.trim() || null,
      p_parent_id: parent.id, p_account_type: parent.account_type, p_normal_balance: newAccount.normal_balance,
    });
    setBusy(false);
    if (error) return setMsg(error.message);
    setNewAccount({ code: '', name: '', name_en: '', parent_id: '', normal_balance: 'debit' });
    await load(); setMsg('تم إضافة الحساب');
  };
  const addExpense = async () => {
    const amount = minor(expenseAmount);
    if (!expenseAccountId || !paymentAccountId || amount <= 0 || expenseDescription.trim().length < 2) return setMsg('اختار حساب المصروف وحساب السداد واكتب المبلغ والبيان');
    setBusy(true); setMsg('');
    const { data, error } = await db().rpc('finance_record_expense', {
      p_expense_date: expenseDate, p_branch_id: branch || null, p_expense_account_id: expenseAccountId,
      p_payment_account_id: paymentAccountId, p_amount: amount, p_description: expenseDescription.trim(),
      p_receipt_url: receiptUrl.trim() || null, p_idempotency_key: crypto.randomUUID(),
    });
    setBusy(false);
    if (error) return setMsg(error.message);
    setExpenseAmount(''); setExpenseDescription(''); setReceiptUrl(''); await load();
    setMsg('تم تسجيل المصروف ' + String((data as any)?.expense_no || ''));
  };
  const addTransfer = async () => {
    const amount = minor(transferAmount);
    if (!fromAccountId || !toAccountId || fromAccountId === toAccountId || amount <= 0 || transferDescription.trim().length < 2) return setMsg('اختار حسابين مختلفين من الخزينة أو البنوك، واكتب المبلغ والبيان');
    setBusy(true); setMsg('');
    const { data, error } = await db().rpc('finance_record_transfer', {
      p_transfer_date: transferDate, p_branch_id: branch || null, p_from_account_id: fromAccountId,
      p_to_account_id: toAccountId, p_amount: amount, p_description: transferDescription.trim(), p_idempotency_key: crypto.randomUUID(),
    });
    setBusy(false);
    if (error) return setMsg(error.message);
    setTransferAmount(''); setTransferDescription(''); await load();
    setMsg('تم تسجيل التحويل ' + String((data as any)?.transfer_no || ''));
  };
  const sum = (type: string, side: 'debit' | 'credit') => balances.filter((b) => b.account_type === type).reduce((s, b) => s + Number(b[side + '_balance' as 'debit_balance' | 'credit_balance']), 0);
  const revenue = sum('revenue', 'credit') - sum('revenue', 'debit');
  const expense = sum('expense', 'debit') - sum('expense', 'credit');
  const net = revenue - expense;
  const assets = sum('asset', 'debit') - sum('asset', 'credit');
  const liabilities = sum('liability', 'credit') - sum('liability', 'debit');
  const equity = sum('equity', 'credit') - sum('equity', 'debit');

  return <div className="pos">
    <div className="row" style={{ alignItems: 'center' }}><h3>المحاسبة العامة</h3><span style={{ flex: 1 }} /><small>نظام القيد المزدوج · {ctx.currency}</small></div>
    <div className="row" style={{ flexWrap: 'wrap' }}>{visibleScreens.map((item) => <button key={item.key} className={section === item.key ? 'on' : ''} onClick={() => setSection(item.key)}>{item.name}</button>)}</div>
    {msg && <div className="msg" role="status">{msg}</div>}
    <div className="row" style={{ flexWrap: 'wrap' }}>
      {['acc_profit_loss','acc_journals','acc_expenses','acc_transfers'].includes(section) && <label>من <input type="date" value={from} onChange={(e) => setFrom(e.target.value)} /></label>}{section !== 'acc_accounts' && <label>إلى <input type="date" value={to} onChange={(e) => setTo(e.target.value)} /></label>}
      {ctx.branches.length > 1 && <label>الفرع <select value={branch} onChange={(e) => setBranch(e.target.value)}><option value="">كل الفروع المتاحة</option>{ctx.branches.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}</select></label>}
      <button type="button" disabled={busy} onClick={() => void load()}>تحديث</button>
    </div>
    {busy && <small>جاري التحميل…</small>}
    {section === 'acc_accounts' && <>
      <div className="card"><b>شجرة الحسابات</b><p>الشجرة الافتراضية تُنشأ لكل شركة عند فتح المحاسبة، ويمكن إضافة حسابات فرعية تحت المجموعات.</p>
        <table><thead><tr><th>الكود</th><th>اسم الحساب</th><th>التصنيف</th><th>طبيعته</th><th>الحالة</th></tr></thead><tbody>
          {accounts.map((a) => <tr key={a.id}><td dir="ltr">{a.code}</td><td style={{ paddingInlineStart: 12 + depth(a) * 18 }}><b>{a.is_group ? '▸ ' : ''}{a.name}</b></td><td>{TYPE[a.account_type] || a.account_type}</td><td>{a.normal_balance === 'debit' ? 'مدين' : 'دائن'}</td><td>{a.is_group ? 'مجموعة' : a.allow_manual_entry ? 'يقبل القيود' : 'غير قابل للترحيل'}</td></tr>)}
        </tbody></table>
      </div>
      {canPost && <div className="card"><b>إضافة حساب فرعي</b><div className="row" style={{ flexWrap: 'wrap' }}>
        <input dir="ltr" placeholder="كود الحساب" value={newAccount.code} onChange={(e) => setNewAccount({ ...newAccount, code: e.target.value })} />
        <input placeholder="اسم الحساب" value={newAccount.name} onChange={(e) => setNewAccount({ ...newAccount, name: e.target.value })} />
        <input placeholder="الاسم بالإنجليزية (اختياري)" value={newAccount.name_en} onChange={(e) => setNewAccount({ ...newAccount, name_en: e.target.value })} />
        <select value={newAccount.parent_id} onChange={(e) => { const p = groupAccounts.find((a) => a.id === e.target.value); setNewAccount({ ...newAccount, parent_id: e.target.value, normal_balance: p?.normal_balance || 'debit' }); }}><option value="">الحساب الأب</option>{groupAccounts.map((a) => <option key={a.id} value={a.id}>{a.code} · {a.name}</option>)}</select>
        <button className="pay" disabled={busy} onClick={() => void addAccount()}>إضافة الحساب</button>
      </div></div>}
    </>}
    {section === 'acc_journals' && <>
      {canPost && <div className="card"><b>الأرصدة الافتتاحية</b><p>نفّذ هذا الترحيل مرة واحدة بعد إدخال أرصدة العملاء والموردين الافتتاحية. أي تعديل لاحق يُسجل بقيد تسوية.</p><button disabled={busy} onClick={async () => { setBusy(true); const { data, error } = await db().rpc('finance_post_opening_balances'); setBusy(false); if (error) return setMsg(error.message); await load(); setMsg((data as any)?.duplicate ? 'الأرصدة الافتتاحية سبق ترحيلها.' : (data as any)?.skipped ? 'لا توجد أرصدة افتتاحية لترحيلها.' : 'تم ترحيل الأرصدة الافتتاحية بنجاح.'); }}>ترحيل الأرصدة الافتتاحية</button></div>}
      {canPost && <div className="card"><b>قيد يومية جديد</b><div className="row" style={{ flexWrap: 'wrap' }}>
        <label>التاريخ <input type="date" value={entryDate} onChange={(e) => setEntryDate(e.target.value)} /></label>
        <input style={{ flex: 1, minWidth: 180 }} placeholder="شرح القيد" value={description} onChange={(e) => setDescription(e.target.value)} />
      </div>
      {lines.map((line, i) => <div key={i} className="row" style={{ flexWrap: 'wrap', marginTop: 8 }}>
        <select style={{ flex: 2, minWidth: 180 }} value={line.account_id} onChange={(e) => updateLine(i, { account_id: e.target.value })}><option value="">اختار الحساب</option>{leafAccounts.map((a) => <option key={a.id} value={a.id}>{a.code} · {a.name}</option>)}</select>
        <input style={{ width: 125 }} inputMode="decimal" placeholder="مدين" value={line.debit} onChange={(e) => updateLine(i, { debit: e.target.value, credit: '' })} />
        <input style={{ width: 125 }} inputMode="decimal" placeholder="دائن" value={line.credit} onChange={(e) => updateLine(i, { credit: e.target.value, debit: '' })} />
        <input style={{ flex: 1, minWidth: 130 }} placeholder="بيان السطر" value={line.description} onChange={(e) => updateLine(i, { description: e.target.value })} />
        <button type="button" disabled={lines.length <= 2} onClick={() => setLines((old) => old.filter((_, n) => n !== i))}>حذف</button>
      </div>)}
      <div className="row" style={{ flexWrap: 'wrap', marginTop: 10 }}><button onClick={() => setLines((old) => [...old, blankLine()])} disabled={lines.length >= 100}>إضافة سطر</button><b>المدين: {fmt(totals.debit, ctx.currency)}</b><b>الدائن: {fmt(totals.credit, ctx.currency)}</b><b className={totals.difference === 0 && totals.debit > 0 ? 'ok' : 'bad'}>الفرق: {fmt(Math.abs(totals.difference), ctx.currency)}</b><button className="pay" disabled={busy} onClick={() => void post()}>ترحيل القيد</button></div>
      </div>}
      <div className="card"><b>آخر القيود المرحلة</b><table><thead><tr><th>رقم القيد</th><th>التاريخ</th><th>البيان</th><th>مدين</th><th>دائن</th><th>الحالة</th></tr></thead><tbody>{journals.map((j) => <tr key={j.id}><td dir="ltr">{j.entry_no}</td><td>{j.entry_date}</td><td>{j.description}</td><td>{fmt(j.total_debit, ctx.currency)}</td><td>{fmt(j.total_credit, ctx.currency)}</td><td>{j.status === 'posted' ? 'مرحّل' : j.status}</td></tr>)}</tbody></table>{!journals.length && <small>لا توجد قيود بعد.</small>}</div>
    </>}
    {section === 'acc_expenses' && <>
      {canPost && <div className="card"><b>سند مصروف جديد</b><div className="row" style={{ flexWrap: 'wrap' }}>
        <label>التاريخ <input type="date" value={expenseDate} onChange={(e) => setExpenseDate(e.target.value)} /></label>
        <select value={expenseAccountId} onChange={(e) => setExpenseAccountId(e.target.value)}><option value="">حساب المصروف</option>{expenseAccounts.map((a) => <option key={a.id} value={a.id}>{a.code} · {a.name}</option>)}</select>
        <select value={paymentAccountId} onChange={(e) => setPaymentAccountId(e.target.value)}><option value="">حساب السداد</option>{paymentAccounts.map((a) => <option key={a.id} value={a.id}>{a.code} · {a.name}</option>)}</select>
        <input inputMode="decimal" style={{ width: 130 }} placeholder="المبلغ" value={expenseAmount} onChange={(e) => setExpenseAmount(e.target.value)} />
      </div><div className="row" style={{ flexWrap: 'wrap' }}><input style={{ flex: 1, minWidth: 200 }} placeholder="بيان المصروف" value={expenseDescription} onChange={(e) => setExpenseDescription(e.target.value)} /><input style={{ flex: 1, minWidth: 180 }} placeholder="رابط الإيصال (اختياري)" value={receiptUrl} onChange={(e) => setReceiptUrl(e.target.value)} /><button className="pay" disabled={busy} onClick={() => void addExpense()}>حفظ وترحيل</button></div><small>يتم إنشاء سند المصروف وقيده في الأستاذ العام في نفس العملية.</small></div>}
      <div className="card"><b>سجل المصروفات</b><table><thead><tr><th>رقم السند</th><th>التاريخ</th><th>البيان</th><th>حساب المصروف</th><th>السداد من</th><th>المبلغ</th></tr></thead><tbody>{expenses.map((e) => <tr key={e.id}><td dir="ltr">{e.expense_no}</td><td>{e.expense_date}</td><td>{e.description}</td><td>{accounts.find((a) => a.id === e.expense_account_id)?.name || '—'}</td><td>{accounts.find((a) => a.id === e.payment_account_id)?.name || '—'}</td><td>{fmt(e.amount, ctx.currency)}</td></tr>)}</tbody></table>{!expenses.length && <small>لا توجد مصروفات مسجلة.</small>}</div>
    </>}
    {section === 'acc_transfers' && <>
      {canPost && <div className="card"><b>تحويل بين الخزينة والحسابات البنكية</b><div className="row" style={{ flexWrap: 'wrap' }}>
        <label>التاريخ <input type="date" value={transferDate} onChange={(e) => setTransferDate(e.target.value)} /></label>
        <select value={fromAccountId} onChange={(e) => setFromAccountId(e.target.value)}><option value="">من حساب</option>{cashBankAccounts.map((a) => <option key={a.id} value={a.id}>{a.code} · {a.name}</option>)}</select>
        <select value={toAccountId} onChange={(e) => setToAccountId(e.target.value)}><option value="">إلى حساب</option>{cashBankAccounts.map((a) => <option key={a.id} value={a.id}>{a.code} · {a.name}</option>)}</select>
        <input inputMode="decimal" style={{ width: 130 }} placeholder="المبلغ" value={transferAmount} onChange={(e) => setTransferAmount(e.target.value)} />
      </div><div className="row" style={{ flexWrap: 'wrap' }}><input style={{ flex: 1, minWidth: 200 }} placeholder="بيان التحويل" value={transferDescription} onChange={(e) => setTransferDescription(e.target.value)} /><button className="pay" disabled={busy} onClick={() => void addTransfer()}>حفظ وترحيل التحويل</button></div><small>يُسجل التحويل مديناً في الحساب المستلم ودائناً في الحساب المحوّل منه.</small></div>}
      <div className="card"><b>سجل التحويلات</b><table><thead><tr><th>رقم التحويل</th><th>التاريخ</th><th>من حساب</th><th>إلى حساب</th><th>البيان</th><th>المبلغ</th></tr></thead><tbody>{transfers.map((t) => <tr key={t.id}><td dir="ltr">{t.transfer_no}</td><td>{t.transfer_date}</td><td>{accounts.find((a) => a.id === t.from_account_id)?.name || '—'}</td><td>{accounts.find((a) => a.id === t.to_account_id)?.name || '—'}</td><td>{t.description}</td><td>{fmt(t.amount, ctx.currency)}</td></tr>)}</tbody></table>{!transfers.length && <small>لا توجد تحويلات مسجلة.</small>}</div>
    </>}
    {section === 'acc_trial_balance' && <div className="card"><b>ميزان المراجعة</b><p>الأرصدة المعروضة ناتجة عن القيود المرحلة فقط.</p><table><thead><tr><th>الكود</th><th>الحساب</th><th>مدين</th><th>دائن</th><th>رصيد مدين</th><th>رصيد دائن</th></tr></thead><tbody>{balances.map((b) => <tr key={b.account_id}><td dir="ltr">{b.code}</td><td>{b.name}</td><td>{fmt(b.debit, ctx.currency)}</td><td>{fmt(b.credit, ctx.currency)}</td><td>{fmt(b.debit_balance, ctx.currency)}</td><td>{fmt(b.credit_balance, ctx.currency)}</td></tr>)}</tbody><tfoot><tr><th colSpan={2}>الإجمالي</th><th>{fmt(balances.reduce((s,b)=>s+Number(b.debit),0),ctx.currency)}</th><th>{fmt(balances.reduce((s,b)=>s+Number(b.credit),0),ctx.currency)}</th><th>{fmt(balances.reduce((s,b)=>s+Number(b.debit_balance),0),ctx.currency)}</th><th>{fmt(balances.reduce((s,b)=>s+Number(b.credit_balance),0),ctx.currency)}</th></tr></tfoot></table></div>}
    {section === 'acc_profit_loss' && <div className="card"><b>قائمة الدخل</b><p>الفترة: {from || 'من البداية'} — {to}</p>
      <div className="row"><span>صافي الإيرادات</span><b>{fmt(revenue, ctx.currency)}</b></div><div className="row"><span>التكاليف والمصروفات</span><b>{fmt(expense, ctx.currency)}</b></div><hr /><div className="row"><b>صافي الربح / (الخسارة)</b><b>{fmt(net, ctx.currency)}</b></div>
      <table><thead><tr><th>الحساب</th><th>التصنيف</th><th>الرصيد</th></tr></thead><tbody>{balances.filter((b) => b.account_type === 'revenue' || b.account_type === 'expense').map((b) => <tr key={b.account_id}><td>{b.code} · {b.name}</td><td>{TYPE[b.account_type]}</td><td>{fmt(b.account_type === 'revenue' ? b.credit_balance - b.debit_balance : b.debit_balance - b.credit_balance, ctx.currency)}</td></tr>)}</tbody></table>
      <div className="card"><b>التكلفة اليومية</b><p>تكلفة اليوم تشمل تكلفة البضاعة المباعة والمصروفات المرحلة. المشتريات ومدفوعات الموردين ظاهرة منفصلة ولا تُضاف مرة ثانية إلى التكلفة؛ لأن المشتريات تدخل المخزون أولاً.</p><table><thead><tr><th>اليوم</th><th>الإيرادات</th><th>تكلفة المبيعات</th><th>الصيانة</th><th>مصروفات أخرى</th><th>إجمالي التكلفة</th><th>المشتريات (مخزون)</th><th>ديون العملاء الجديدة</th><th>تحصيلات العملاء</th><th>مستحقات الموردين الجديدة</th><th>سداد الموردين</th></tr></thead><tbody>{dailyCosts.map((d:any)=><tr key={d.date}><td>{d.date}</td><td>{fmt(d.sales_revenue,ctx.currency)}</td><td>{fmt(d.cost_of_goods_sold,ctx.currency)}</td><td>{fmt(d.maintenance_expenses,ctx.currency)}</td><td>{fmt(d.other_operating_expenses,ctx.currency)}</td><td><b>{fmt(d.total_cost,ctx.currency)}</b></td><td>{fmt(d.inventory_purchases,ctx.currency)}</td><td>{fmt(d.customer_debt_added,ctx.currency)}</td><td>{fmt(d.customer_collections,ctx.currency)}</td><td>{fmt(d.supplier_debt_added,ctx.currency)}</td><td>{fmt(d.supplier_payments,ctx.currency)}</td></tr>)}</tbody></table>{!dailyCosts.length&&<small>لا توجد قيود مالية مرحلة في الفترة المحددة.</small>}</div>
    </div>}
    {section === 'acc_balance_sheet' && <div className="card"><b>الميزانية العمومية</b><p>كما في {to}، مع نتيجة الأعمال المتراكمة حتى التاريخ المحدد.</p>
      <div className="row"><span>إجمالي الأصول</span><b>{fmt(assets, ctx.currency)}</b></div><div className="row"><span>إجمالي الالتزامات</span><b>{fmt(liabilities, ctx.currency)}</b></div><div className="row"><span>حقوق الملكية قبل نتيجة الفترة</span><b>{fmt(equity, ctx.currency)}</b></div><div className="row"><span>الأرباح / (الخسائر) المتراكمة</span><b>{fmt(net, ctx.currency)}</b></div><hr /><div className="row"><b>الالتزامات وحقوق الملكية</b><b>{fmt(liabilities + equity + net, ctx.currency)}</b></div><div className="row"><b>فرق التوازن</b><b>{fmt(assets - liabilities - equity - net, ctx.currency)}</b></div>
    </div>}
  </div>;
}
