import { StrictMode, lazy, Suspense, useEffect, useRef, useState } from 'react';
import { pushBack, goBack, clearBack } from './nav';
import { createRoot } from 'react-dom/client';
import { parseGuestCode, subBanner, allowedScreens, screensForBusiness, MODULES } from '../core';
import { loadCfg, saveCfg, clearCfg, resetClient, db, isBaked } from './cloud';
import { googleSignIn, appleSignIn, listenNativeAuth } from './oauth'; import { signIn, signOut, offlineLogin, hasOfflinePassword, cachedEmail, loadContext, refreshSub, type Ctx } from './session';
import AppShell from './AppShell';


import { HandshakeLogo } from './Logo'; import Intro from './Splash'; import { RoleChoice } from './Activity'; import { HeroArt } from './Hero'; import { GI } from './icons';
import Discover from './Discover';
import { useT, useLang, setLang, startAutoTranslate } from './i18n';
import { useAdmsBridge } from './bridge';
import './style.css';
const Admin = lazy(() => import('./Admin'));
const PlatformDashboard = lazy(() => import('./PlatformDashboard'));
const StoreDesigner = lazy(() => import('./StoreDesigner'));
const StoreComposer = lazy(() => import('./StoreComposer'));
const Surveillance = lazy(() => import('./Surveillance'));
const HrExtras = lazy(() => import('./HrExtras'));
const Restaurant = lazy(() => import('./Restaurant'));
const Pos = lazy(() => import('./Pos'));
const Reports = lazy(() => import('./Reports'));
const Products = lazy(() => import('./Products'));
const Invoices = lazy(() => import('./Invoices'));
const Stocktake = lazy(() => import('./Stocktake'));
const BarcodePrint = lazy(() => import('./BarcodePrint'));
const Hr = lazy(() => import('./Hr'));
const Parties = lazy(() => import('./Parties'));
const Hardware = lazy(() => import('./Hardware'));
const Devices = lazy(() => import('./Devices'));
const DeviceAlerts = lazy(() => import('./Devices').then((m) => ({ default: m.DeviceAlerts })));
const StockView = lazy(() => import('./StockView'));
const Warehouses = lazy(() => import('./Warehouses'));
const Dashboard = lazy(() => import('./Dashboard'));
const Purchasing = lazy(() => import('./Purchasing'));
const Manufacturing = lazy(() => import('./Manufacturing'));
const Maintenance = lazy(() => import('./Maintenance'));
const CustomerMessages = lazy(() => import('./CustomerMessages'));
const LowStockAlert = lazy(() => import('./LowStockAlert'));
const Account = lazy(() => import('./Account'));
const Activity = lazy(() => import('./Activity'));
const OwnerSettings = lazy(() => import('./OwnerSettings'));
const Projects = lazy(() => import('./Projects'));
const Forgot = lazy(() => import('./Forgot'));
const Debts = lazy(() => import('./Debts'));
const Accounting = lazy(() => import('./Accounting'));
const PaymentSettings = lazy(() => import('./PaymentSettings'));
const PublicProfile = lazy(() => import('./PublicProfile'));
const Services = lazy(() => import('./Services'));
const StoreOrders = lazy(() => import('./StoreOrders'));
const ShippingCompanies = lazy(() => import('./ShippingCompanies'));
const StoreDashboard = lazy(() => import('./StoreDashboard'));
const CustomerApp = lazy(() => import('../order/main').then((m) => ({ default: m.CustomerApp })));
const CameraScanner = lazy(() => import('./CameraScanner'));
interface Guest { code: string; table: string; at: number }
function GuestEntry({ onGuest, onBack }: { onGuest: (g: Guest) => void; onBack: () => void }) {
  const [txt, setTxt] = useState(''); const [msg, setMsg] = useState(''); const [cam, setCam] = useState(true);
  const go = (c: string) => { const g = parseGuestCode(c); if (!g) return setMsg('ده مش كود طاولة صالح. امسح الـ QR المطبوع على طاولتك.'); onGuest({ ...g, at: Date.now() }); };
  return (<div className="login"><div className="box"><h3>دخول كزائر</h3><p>امسح QR الموجود على طاولتك. الجلسة بتنتهي بعد 30 دقيقة.</p>{cam ? <Suspense fallback={<div className="msg">جاري فتح الكاميرا…</div>}><CameraScanner onCode={go} onClose={() => setCam(false)} /></Suspense> : <button onClick={() => setCam(true)}>افتح الكاميرا</button>}<input dir="ltr" placeholder="أو اكتب كود الطاولة" value={txt} onChange={(e) => setTxt(e.target.value)} /><button className="pay" disabled={!txt} onClick={() => go(txt)}>دخول</button>{msg && <div className="msg">{msg}</div>}<button onClick={onBack}>رجوع</button></div></div>);
}

const GlobeIcon = () => (<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c2.6 2.7 3.9 5.7 3.9 9s-1.3 6.3-3.9 9c-2.6-2.7-3.9-5.7-3.9-9S9.4 5.7 12 3z"/></svg>);
const LangBtn = ({ cls = 'lang' }: { cls?: string }) => {
  const l = useLang(); const [open, setOpen] = useState(false); const ref = useRef<HTMLDivElement>(null);
  useEffect(() => { if (!open) return; const down = (e: Event) => { if (ref.current && !ref.current.contains(e.target as Node)) setOpen(false); }; const key = (e: KeyboardEvent) => { if (e.key === 'Escape') setOpen(false); }; document.addEventListener('pointerdown', down); document.addEventListener('keydown', key); return () => { document.removeEventListener('pointerdown', down); document.removeEventListener('keydown', key); }; }, [open]);
  const pick = (v: 'ar' | 'en') => { setLang(v); setOpen(false); };
  return (<div className={`langm ${cls === 'lang' ? '' : 'in-bar'}`} ref={ref}>
    <button type="button" className="langm-btn" aria-haspopup="menu" aria-expanded={open} aria-label={l === 'ar' ? 'اللغة' : 'Language'} onClick={() => setOpen((v) => !v)}><GlobeIcon /></button>
    {open && <div className="langm-menu" role="menu">
      <button type="button" role="menuitemradio" aria-checked={l === 'ar'} className={l === 'ar' ? 'on' : ''} onClick={() => pick('ar')}>عربي</button>
      <button type="button" role="menuitemradio" aria-checked={l === 'en'} className={l === 'en' ? 'on' : ''} onClick={() => pick('en')}>English</button>
    </div>}
  </div>);
};
function DeliveryEntry({ onPick, onBack }: { onPick: (code: string) => void; onBack: () => void }) {
  const [list, setList] = useState<{ name: string; code: string }[] | null>(null); const [q, setQ] = useState('');
  useEffect(() => { db().rpc('rs_list_restaurants').then(({ data }) => setList((data as any[]) || [])); }, []);
  const f = (list || []).filter((r) => r.name.toLowerCase().includes(q.toLowerCase()) || r.code.includes(q.toLowerCase()));
  return (<div className="login"><div className="box"><h3>اطلب لحد البيت</h3><p>اختار المطعم، وبعدها تحدد مكانك على الخريطة وتتابع طلبك.</p><input placeholder="ابحث باسم المطعم أو كوده" value={q} onChange={(e) => setQ(e.target.value)} />
    {list === null ? <p>جاري التحميل…</p> : f.length ? f.map((r) => <button key={r.code} onClick={() => onPick(r.code)}>{r.name}</button>) : <div className="msg">مفيش مطاعم متاحة للتوصيل دلوقتي.</div>}<button onClick={onBack}>رجوع</button></div></div>);
}
function Setup({ done }: { done: () => void }) {
  const [url, setUrl] = useState(''); const [key, setKey] = useState('');
  return (<div className="card"><h3>إعداد الاتصال</h3><p>الصق رابط مشروع Supabase والمفتاح العام (anon / publishable). ده مرة واحدة على الجهاز.</p>
    <input dir="ltr" placeholder="https://xxxx.supabase.co" value={url} onChange={(e) => setUrl(e.target.value)} /><input dir="ltr" placeholder="anon / publishable key" value={key} onChange={(e) => setKey(e.target.value)} />
    <button className="pay" disabled={!url || !key} onClick={() => { saveCfg({ url, key }); resetClient(); done(); }}>حفظ</button></div>);
}
function GoogleG() { return (<svg width="20" height="20" viewBox="0 0 48 48" aria-hidden="true"><path fill="#EA4335" d="M24 9.5c3.5 0 6.6 1.2 9 3.6l6.7-6.7C35.7 2.4 30.2 0 24 0 14.6 0 6.5 5.4 2.6 13.2l7.8 6.1C12.3 13.6 17.7 9.5 24 9.5z"/><path fill="#4285F4" d="M46.1 24.5c0-1.6-.1-3.1-.4-4.5H24v8.5h12.4c-.5 2.9-2.1 5.3-4.5 6.9l7.3 5.7c4.3-4 6.9-9.9 6.9-16.6z"/><path fill="#FBBC05" d="M10.4 28.7c-.5-1.4-.8-2.9-.8-4.7s.3-3.2.8-4.7l-7.8-6.1C1 16.4 0 20.1 0 24s1 7.6 2.6 10.8l7.8-6.1z"/><path fill="#34A853" d="M24 48c6.2 0 11.4-2 15.2-5.5l-7.3-5.7c-2 1.4-4.7 2.2-7.9 2.2-6.3 0-11.7-4.1-13.6-9.8l-7.8 6.1C6.5 42.6 14.6 48 24 48z"/></svg>); }
function Login({ onCtx, reset, onVisit, onNoInvite, initialMessage = '' }: { onCtx: (c: Ctx) => void; reset: () => void; onNoInvite: () => void; onVisit: () => void; initialMessage?: string }) {
  const t = useT();
  const [theme, setTheme] = useState<'light' | 'dark'>(() => { try { return localStorage.getItem('sahla-theme') === 'dark' ? 'dark' : 'light'; } catch { return 'light'; } });
  useEffect(() => { document.documentElement.dataset.theme = theme; document.documentElement.style.colorScheme = theme; try { localStorage.setItem('sahla-theme', theme); } catch { /* storage may be disabled */ } }, [theme]);
  const [email, setEmail] = useState(cachedEmail()); const [pw, setPw] = useState(''); const [msg, setMsg] = useState(initialMessage); const [busy, setBusy] = useState(false);
  useEffect(() => { if (initialMessage) setMsg(initialMessage); }, [initialMessage]); const [more, setMore] = useState(!navigator.onLine || hasOfflinePassword(cachedEmail()));
  const off = !navigator.onLine; const [forgot, setForgot] = useState(false);
  const fail = (e: any) => { if (e?.message === 'NO_INVITE') return onNoInvite(); const m = String(e?.message || e); setMsg(/provider is not enabled|Unsupported provider/i.test(m) ? t('الدخول بالطريقة دي لسه مش مفعّل. استخدم جوجل.') : t(m)); };
  const goGoogle = async (apple = false) => { setMsg(''); setBusy(true); try { await (apple ? appleSignIn() : googleSignIn()); const { data } = await db().auth.getSession(); if (data.session?.user.email) onCtx(await loadContext(data.session.user.email)); } catch (e: any) { fail(e); } finally { setBusy(false); } };
  const goPw = async () => { setMsg(''); setBusy(true); try { onCtx(off ? await offlineLogin(email.trim(), pw) : await signIn(email.trim(), pw)); } catch (e: any) { fail(e); } finally { setBusy(false); } };
  if (forgot) return <Suspense fallback={<div className="card">جاري تحميل استعادة كلمة السر…</div>}><Forgot onBack={() => setForgot(false)} onCtx={onCtx} /></Suspense>;
  return (<div className="login"><div className="login-top"><span className="login-top-sp" /><LangBtn cls="" /><button type="button" className="langm-btn theme-ic" onClick={() => setTheme(v => v === 'light' ? 'dark' : 'light')} aria-label={theme === 'light' ? 'تفعيل الوضع الليلي' : 'تفعيل وضع النهار'}><span aria-hidden="true">{theme === 'light' ? '☾' : '☀'}</span></button></div><div className="login-hero"><HeroArt /></div><h1 className="login-h">{t('أهلاً بيك تاني')}</h1><p className="login-sub">{t('سجّل دخولك وكمّل شغلك')}</p><form className="box flat" onSubmit={(e) => { e.preventDefault(); goPw(); }}>
    <input dir="ltr" autoComplete="username" autoCapitalize="none" autoCorrect="off" placeholder={t('اسم المستخدم أو البريد الإلكتروني')} value={email} onChange={(e) => setEmail(e.target.value)} />
    <input type="password" autoComplete="current-password" placeholder={t('كلمة السر')} value={pw} onChange={(e) => setPw(e.target.value)} />
    <button className="pay" type="submit" disabled={busy || !email || !pw}>{busy ? '…' : t('تسجيل الدخول')}</button>
    <button type="button" className="linkbtn" onClick={() => setForgot(true)} disabled={off}>{t('نسيت كلمة السر؟')}</button>
    {off && <small>{t('مفيش إنترنت: ادخل بالإيميل وكلمة السر اللي حددتها قبل كده.')}</small>}
    <button type="button" className="gbtn" disabled={busy || off} onClick={() => goGoogle()}><GoogleG /><span>{t('تسجيل الدخول بجوجل')}</span></button>
    <button type="button" className="gbtn abtn" disabled={busy || off} onClick={() => goGoogle(true)}><span aria-hidden="true"></span><span>{t('تسجيل الدخول بـ Apple')}</span></button>
    {msg && <div className="msg">{msg}</div>}
    {!isBaked && <small onClick={reset}>{t('تغيير إعدادات الاتصال')}</small>}</form></div>);
}
function NoInvite() { const [w, setW] = useState(''); useEffect(() => { db().rpc('nv_contact').then(({ data }) => setW(((data as any)?.whatsapp || '').replace(/\D/g, '')), () => {}); }, []); return (<div className="msg">حسابك لسه مش مفعّل في أي نشاط. تواصل مع الدعم عشان يفعّله بإيميلك.{w && <> <a href={`https://wa.me/${w}?text=${encodeURIComponent('عايز أفعّل حسابي على سهلا')}`} target="_blank" rel="noreferrer">واتساب الدعم</a></>}</div>); }
function LogoutBtn({ onOut, cls }: { onOut: () => void; cls?: string }) {
  const t = useT(); const [ask, setAsk] = useState(false);
  return (<><button type="button" className={cls} onClick={() => setAsk(true)}>{t('خروج')}</button>
    {ask && <div className="modal-bg" role="dialog" aria-modal="true" onClick={() => setAsk(false)}><div className="modal-card" onClick={(e) => e.stopPropagation()}><b>{t('تسجيل الخروج')}</b><p>{t('متأكد إنك عايز تخرج من حسابك؟')}</p><div className="row" style={{ justifyContent: 'center' }}><button type="button" className="pay" autoFocus onClick={() => { setAsk(false); onOut(); }}>{t('تأكيد')}</button><button type="button" onClick={() => setAsk(false)}>{t('إلغاء')}</button></div></div></div>}</>);
}
function AppInner({ onReady }: { onReady: () => void }) {
  const t = useT(); useLang();
  const [cfg, setCfg] = useState(!!loadCfg()); const [ctx, setCtx] = useState<Ctx | null>(null); const [tab, setTab] = useState(''); const [boot, setBoot] = useState(true); const [authIssue, setAuthIssue] = useState(''); const [guest, setGuest] = useState<Guest | null>(null); const [gScan, setGScan] = useState(false); const [noInv, setNoInv] = useState(false); const [view, setView] = useState<'login' | 'delivery'>('login'); const [dcode, setDcode] = useState<string | null>(() => new URLSearchParams(location.search).get('order')); const [visit, setVisit] = useState(false); const [roleTick, setRoleTick] = useState(0); const [work, setWork] = useState(false);
  const openOrder = (c: string) => { pushBack(() => { setDcode(null); const u = new URL(location.href); u.searchParams.delete('order'); history.replaceState(null, '', u.toString()); }); const u = new URL(location.href); u.searchParams.set('order', c); history.replaceState(null, '', u.toString()); setDcode(c); };
  // أحداث عامة من القائمة الجانبية: «ادخل» و«الدليل» من أي صفحة
  useEffect(() => {
    const clearUrl = () => { const u = new URL(location.href); ['store', 'branch', 'order', 'payment_return'].forEach((k) => u.searchParams.delete(k)); history.replaceState(null, '', u.toString()); };
    const login = () => { clearBack(); clearUrl(); setDcode(null); setGuest(null); setGScan(false); setNoInv(false); setVisit(false); setView('login'); if (ctx) setWork(true); };
    const home = () => { clearBack(); clearUrl(); setDcode(null); setGuest(null); setGScan(false); setWork(false); };
    window.addEventListener('sahla:login', login); window.addEventListener('sahla:home', home);
    return () => { window.removeEventListener('sahla:login', login); window.removeEventListener('sahla:home', home); };
  }, [ctx]);
  useEffect(() => { (async () => { try { if (cfg && navigator.onLine) { const { data } = await db().auth.getSession(); if (data.session?.user.email) setCtx(await loadContext(data.session.user.email)); } } catch (e: any) { if (e?.message === 'NO_INVITE') setNoInv(true); else setAuthIssue(String(e?.message || 'تعذر استكمال تسجيل الدخول بعد الرجوع من مزود الحساب.')); } setBoot(false); })(); }, [cfg]);
  useEffect(() => listenNativeAuth(async () => {
    try { const { data } = await db().auth.getSession(); if (data.session?.user.email) setCtx(await loadContext(data.session.user.email)); }
    catch (error: any) { setAuthIssue(String(error?.message || 'تم تسجيل الدخول بجوجل لكن تعذر تحميل ملف الحساب.')); }
  }, (message) => setAuthIssue(message)), []);
  useEffect(() => { if (!ctx) setWork(false); }, [ctx]);
  useEffect(() => { if (!ctx) return; const id = setInterval(() => setCtx((c) => (c ? refreshSub(c) : c)), 60000); const id2 = setInterval(async () => { if (!navigator.onLine) return; try { const r = await db().rpc('nv_my_subscription'); const sb = r.data as any; if (sb) setCtx((c) => (c ? refreshSub({ ...c, sub: { ...sb, base_state: sb.state } }) : c)); } catch { /* offline */ } }, 600000); return () => { clearInterval(id); clearInterval(id2); }; }, [!!ctx]);
  useAdmsBridge(ctx);
  const role = ctx?.profile.role;
  const allowed = ctx ? screensForBusiness(allowedScreens(role!, ctx.profile.screens), ctx.businessType, ctx.engines, ctx.modules) : [];
  const blocked = !!ctx && role !== 'super_admin' && (ctx.sub?.state === 'expired' || ctx.sub?.state === 'suspended');
  const tabs: [string, string][] = !ctx ? [] : blocked ? [['account', 'حسابي والاشتراك']] : role === 'super_admin' ? [['admin_dashboard', 'لوحة تحكم المنصة'], ['admin_owners', 'المستخدمين وأصحاب الأنشطة'], ['admin_visitors', 'الزوار والعملاء']] : MODULES.flatMap((m) => m.screens.filter((s) => allowed.includes(s.key) && !(s.key.startsWith('rep_') && s.key !== 'rep_sales')).map((s) => [s.key, s.key === 'rep_sales' ? 'التقارير' : s.name] as [string, string]));
  const allTabs: [string, string][] = ctx && role !== 'super_admin' && !blocked ? [...tabs, ['account', 'حسابي']] : tabs;
  useEffect(() => { if (ctx && !allTabs.find((x) => x[0] === tab)) setTab(allTabs[0]?.[0] || ''); }, [ctx]);
  useEffect(() => { if (!boot) onReady(); }, [boot]);
  if (boot) return <div className="splash plain" />;
  const roleKey = ctx ? 'sahla-role:' + ctx.email : ''; void roleTick; const roleSel = roleKey ? (() => { try { return localStorage.getItem(roleKey); } catch { return null; } })() : null; const setRole = (v: string | null) => { try { if (v) localStorage.setItem(roleKey, v); else localStorage.removeItem(roleKey); } catch { /* storage may be disabled */ } setRoleTick((x) => x + 1); }; const buyer = roleSel === 'buyer';
  const directStoreId = new URLSearchParams(location.search).get('store');
  if (directStoreId && cfg && !dcode && ctx) return <Discover initialStoreId={directStoreId} initialBranchId={new URLSearchParams(location.search).get('branch') || undefined} onBack={() => { const u = new URL(location.href); u.searchParams.delete('store'); u.searchParams.delete('branch'); history.replaceState(null, '', u.toString()); }} onOrder={openOrder} />;
  
  if (noInv && !dcode) return <Discover onOrder={openOrder} notice={<NoInvite />} top={<><LangBtn cls="" /><LogoutBtn onOut={async () => { await signOut(); setNoInv(false); }} /></>} />;
  if (!cfg) return <Setup done={() => setCfg(true)} />; if (boot) return <div className="card">{t('جاري التحميل…')}</div>;
  if (dcode && ctx) return <Suspense fallback={<div className="card">{t('جاري التحميل…')}</div>}><CustomerApp code={dcode} table={null} branchId={new URLSearchParams(location.search).get('branch') || undefined} onExit={() => goBack(() => { setDcode(null); const u = new URL(location.href); u.searchParams.delete('order'); u.searchParams.delete('payment_return'); history.replaceState(null, '', u.toString()); })} /></Suspense>;
  if (!ctx && view === 'delivery') return <DeliveryEntry onPick={setDcode} onBack={() => setView('login')} />;
  if (ctx && ctx.needsActivity && !ctx.offline && !roleSel) return <RoleChoice name={ctx.profile.full_name || ''} onPick={setRole} onOut={async () => { await signOut(); clearBack(); setCtx(null); }} />;
  if (ctx && !work && !ctx.offline && ctx.profile.role !== 'super_admin' && (!ctx.needsActivity || buyer)) return <Discover onOrder={openOrder} top={<><button type="button" className="pay" onClick={() => { if (ctx.needsActivity) setRole(null); else { pushBack(() => setWork(false)); setWork(true); } }}>{ctx.needsActivity ? t('عندي نشاط') : t('شغلي')}</button><LangBtn cls="" /><LogoutBtn onOut={async () => { await signOut(); clearBack(); setCtx(null); }} /></>} />;
  if (ctx && ctx.needsActivity && !ctx.offline && !buyer) return <Activity name={ctx.profile.full_name || ''} onDone={async () => setCtx(await loadContext(ctx.email))} onOut={async () => { await signOut(); clearBack(); setCtx(null); }} />;
  if (guest) return <Suspense fallback={<div className="card">{t('جاري التحميل…')}</div>}><CustomerApp code={guest.code} table={guest.table} startedMs={guest.at} onExit={() => setGuest(null)} /></Suspense>;
  if (!ctx && gScan) return <GuestEntry onGuest={(g) => { setGuest(g); setGScan(false); }} onBack={() => setGScan(false)} />;
  if (!ctx) return <Login onVisit={() => { pushBack(() => setVisit(false)); setVisit(true); }} onNoInvite={() => setNoInv(true)} onCtx={setCtx} initialMessage={authIssue} reset={() => { clearCfg(); resetClient(); setCfg(false); }} />;
  return (<div className="app">
    {ctx.sub?.clock && <div className="msg" style={{ margin: 8 }}>{t('ساعة الجهاز اتغيّرت لورا. اظبط التاريخ والوقت وادخل أونلاين مرة عشان التطبيق يكمّل.')}</div>}{ctx.sub && !blocked && role !== 'super_admin' && (() => { const b = subBanner(ctx.sub!.state, ctx.sub!.days_left); return b === 'none' ? null : <div className="msg" style={{ margin: 8, cursor: 'pointer' }} onClick={() => setTab('account')}>{b === 'trial' ? `تجربة مجانية: باقي ${ctx.sub!.days_left} يوم` : b === 'trial_warn' ? `التجربة قربت تخلص (باقي ${ctx.sub!.days_left} يوم). دوس هنا للاشتراك.` : `الاشتراك هيخلص بعد ${ctx.sub!.days_left} يوم. دوس هنا للتجديد.`}</div>; })()}
    {!blocked && !ctx.offline && allowed.includes('pur_orders') && <Suspense fallback={null}><LowStockAlert tid={ctx.profile.tenant_id!} onOpen={() => setTab('pur_orders')} /></Suspense>}
    <Suspense fallback={<div className="card" role="status">جاري تحميل الشاشة…</div>}>
      <>
    {tab === 'account' && <Account ctx={ctx} onRefresh={async () => setCtx(await loadContext(ctx.email))} onDeleted={() => { setCtx(null); setTab(''); }} />}{tab === 'ct_projects' && <Projects ctx={ctx} />}
    {tab === 'pos' && <Pos ctx={ctx} />}{tab === 'invoices' && <Invoices ctx={ctx} />}{tab === 'rep_sales' && <Reports ctx={ctx} allowed={allowed} />}{tab === 'products' && <Products ctx={ctx} onBack={allowed.includes('warehouses') ? () => setTab('warehouses') : undefined} />}{tab === 'parties' && <Parties ctx={ctx} />}{tab === 'owner_settings' && <OwnerSettings ctx={ctx} />}{tab === 'pay_settings' && <PaymentSettings ctx={ctx} />}{tab === 'debts' && <Debts ctx={ctx} />}{tab.startsWith('acc_') && <Accounting ctx={ctx} screen={tab as any} allowed={allowed} />}{tab === 'public_profile' && <PublicProfile ctx={ctx} />}{tab === 'store_designer' && <Suspense fallback={<div className="card">{t('جاري التحميل…')}</div>}><StoreDesigner ctx={ctx} /></Suspense>}{tab === 'store_builder' && <Suspense fallback={<div className="card">{t('جاري التحميل…')}</div>}><StoreComposer ctx={ctx} /></Suspense>}{tab === 'surveillance' && <Suspense fallback={<div className="card">{t('جاري التحميل…')}</div>}><Surveillance ctx={ctx} /></Suspense>}{(tab === 'hr_benefits' || tab === 'hr_leaves') && <Suspense fallback={<div className="card">{t('جاري التحميل…')}</div>}><HrExtras ctx={ctx} screen={tab} /></Suspense>}{tab.startsWith('svc_') && <Services ctx={ctx} screen={tab as any} />}{tab === 'stock' && <StockView ctx={ctx} />}{tab === 'stocktake' && <Stocktake ctx={ctx} />}{tab === 'dashboard' && <Dashboard ctx={ctx} />}{tab === 'devices' && <Devices ctx={ctx} />}{!blocked && !ctx.offline && ctx.profile.tenant_id && <DeviceAlerts tid={ctx.profile.tenant_id} />}{tab === 'warehouses' && <Warehouses ctx={ctx} onOpenProducts={allowed.includes('products') ? () => setTab('products') : undefined} />}{tab === 'pur_orders' && <Purchasing ctx={ctx} />}{(tab === 'manufacturing' || tab === 'manufacturing_bom') && <Manufacturing ctx={ctx} screen={tab} />}{(tab === 'maintenance_assets' || tab === 'maintenance_orders') && <Maintenance ctx={ctx} screen={tab} />}{tab === 'customer_messages' && <CustomerMessages ctx={ctx} />}{tab === 'barcode_print' && <BarcodePrint ctx={ctx} />}{tab.startsWith('hr_') && tab !== 'hr_benefits' && tab !== 'hr_leaves' && <Hr ctx={ctx} screen={tab as any} />}{tab === 'hardware' && <Hardware />}{tab === 'admin_dashboard' && <Suspense fallback={<div className="card">{t('جاري التحميل…')}</div>}><PlatformDashboard /></Suspense>}{tab === 'admin_owners' && <Suspense fallback={<div className="card">{t('جاري التحميل…')}</div>}><Admin key={tab} initialSection="owners" /></Suspense>}{tab === 'admin_visitors' && <Suspense fallback={<div className="card">{t('جاري التحميل…')}</div>}><Admin key={tab} initialSection="visitors" /></Suspense>}
    {tab === 'shipping_companies' && <Suspense fallback={null}><ShippingCompanies ctx={ctx} /></Suspense>}{tab === 'store_dashboard' && <StoreDashboard ctx={ctx} allowed={allowed} onGo={setTab} />}{tab.startsWith('rs_') && <Suspense fallback={<div className="card">{t('جاري التحميل…')}</div>}><Restaurant ctx={ctx} screen={tab as any} /></Suspense>}{(tab === 'store_orders' || tab === 'store_driver') && <StoreOrders ctx={ctx} screen={tab} />}{!tabs.length && <div className="card">{t('دورك مفيش له شاشات.')}</div>}      </>
    </Suspense>
    <AppShell name={ctx.profile.full_name || ''} sub={ctx.email} tabs={allTabs} tab={tab} setTab={setTab} extra={<><button type="button" onClick={() => { pushBack(() => setWork(true)); setWork(false); }}>{t('الدليل')}</button><LangBtn /><LogoutBtn onOut={async () => { await signOut(); setCtx(null); setWork(false); }} /></>} /></div>);
}
// Restore the saved Sahla color mode before the splash/login screen is painted.
try {
  const savedTheme = localStorage.getItem('sahla-theme') === 'dark' ? 'dark' : 'light';
  document.documentElement.dataset.theme = savedTheme;
  document.documentElement.style.colorScheme = savedTheme;
} catch { /* storage may be disabled */ }
function App() {
  const [intro, setIntro] = useState(() => { const q = new URLSearchParams(location.search); if (q.has('store') || q.has('order')) return false; try { return sessionStorage.getItem('nv_splash') !== '1'; } catch { return true; } }); const [ready, setReady] = useState(false);
  return (<><AppInner onReady={() => setReady(true)} />{intro && <Intro ready={ready} onDone={() => { try { sessionStorage.setItem('nv_splash', '1'); } catch { /* بدون تخزين */ } setIntro(false); }} />}</>);
}
startAutoTranslate();
createRoot(document.getElementById('root')!).render(<StrictMode><App /></StrictMode>);

// Installable web app: cache only same-origin static files, never Supabase/API responses.
if ((import.meta as any).env?.PROD && 'serviceWorker' in navigator) {
  window.addEventListener('load', () => {
    navigator.serviceWorker.register('./sw.js', { scope: './' }).catch(() => undefined);
  }, { once: true });
}
