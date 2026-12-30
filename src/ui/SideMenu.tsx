import { useEffect, useRef, useState, type ReactNode } from 'react';
import { Mark } from './Logo';
import { setLang, useLang } from './i18n';

const THEME_KEY = 'sahla-theme';
const readTheme = (): 'light' | 'dark' => { try { return localStorage.getItem(THEME_KEY) === 'dark' ? 'dark' : 'light'; } catch { return 'light'; } };
export const applyTheme = (t: 'light' | 'dark') => { document.documentElement.dataset.theme = t; document.documentElement.style.colorScheme = t; try { localStorage.setItem(THEME_KEY, t); } catch { /* storage may be disabled */ } window.dispatchEvent(new Event('sahla:theme')); };
/** أحداث عامة: أي صفحة تقدر تطلب «ادخل» أو «الدليل» من غير ما تعرف الصفحة اللي فوقها */
export const goLogin = () => window.dispatchEvent(new Event('sahla:login'));
export const goHome = () => window.dispatchEvent(new Event('sahla:home'));

const Ic = ({ d }: { d: string }) => (<svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d={d} /></svg>);
const P = { menu: 'M4 7h16M4 12h16M4 17h16', home: 'M3 11l9-8 9 8M5 10v10h14V10', user: 'M12 12a4 4 0 100-8 4 4 0 000 8zM4 21c0-4 4-6 8-6s8 2 8 6', moon: 'M21 13A9 9 0 1111 3a7 7 0 0010 10z', sun: 'M12 4V2M12 22v-2M4 12H2M22 12h-2M5.6 5.6L4.2 4.2M19.8 19.8l-1.4-1.4M5.6 18.4l-1.4 1.4M19.8 4.2l-1.4 1.4M12 17a5 5 0 100-10 5 5 0 000 10z', globe: 'M12 21a9 9 0 100-18 9 9 0 000 18zM3 12h18M12 3c2.6 2.7 3.9 5.7 3.9 9s-1.3 6.3-3.9 9c-2.6-2.7-3.9-5.7-3.9-9S9.4 5.7 12 3z', search: 'M11 18a7 7 0 100-14 7 7 0 000 14zM21 21l-4.3-4.3' };
export const NavIc = Ic; export const NAV_P = P;

/** القائمة الجانبية العامة (للزوّار والعملاء في أي صفحة): دخول، وضع ليلي، لغة، الدليل */
export function SideMenu({ loggedIn = false, extra }: { loggedIn?: boolean; extra?: ReactNode }) {
  const l = useLang(); const ar = l === 'ar'; const [open, setOpen] = useState(false); const [theme, setTheme] = useState<'light' | 'dark'>(readTheme); const btn = useRef<HTMLButtonElement>(null);
  useEffect(() => { const sync = () => setTheme(readTheme()); window.addEventListener('sahla:theme', sync); return () => window.removeEventListener('sahla:theme', sync); }, []);
  useEffect(() => { if (!open) return; const k = (e: KeyboardEvent) => { if (e.key === 'Escape') setOpen(false); }; document.addEventListener('keydown', k); return () => document.removeEventListener('keydown', k); }, [open]);
  const close = () => { setOpen(false); btn.current?.focus(); };
  const run = (f: () => void) => () => { setOpen(false); f(); };
  return (<>
    <button ref={btn} type="button" className="hamb" aria-label={ar ? 'القائمة' : 'Menu'} aria-expanded={open} onClick={() => setOpen(true)}><Ic d={P.menu} /></button>
    {open && <div className="drw-bg" onClick={close} />}
    <aside className={`drw sidem${open ? ' open' : ''}`} aria-hidden={!open} role="dialog" aria-label={ar ? 'القائمة' : 'Menu'}>
      <div className="drw-brand"><Mark size={40} /><div><b>{ar ? 'سهلة' : 'Sahla'}</b><small>{ar ? 'بين البائع والمشتري' : 'Between seller and buyer'}</small></div></div>
      <div className="drw-b">
        <button type="button" className="drw-i" onClick={run(goHome)}><Ic d={P.home} /><span>{ar ? 'دليل الأنشطة' : 'Business directory'}</span></button>
        {!loggedIn ? <button type="button" className="drw-i strong" onClick={run(goLogin)}><Ic d={P.user} /><span>{ar ? 'تسجيل الدخول' : 'Sign in'}</span></button> : <button type="button" className="drw-i" onClick={run(goLogin)}><Ic d={P.user} /><span>{ar ? 'حسابي وشغلي' : 'My account'}</span></button>}
        {extra}
        <h5>{ar ? 'المظهر' : 'Appearance'}</h5>
        <div className="seg" role="group" aria-label={ar ? 'المظهر' : 'Appearance'}>
          <button type="button" className={theme === 'light' ? 'on' : ''} onClick={() => { applyTheme('light'); setTheme('light'); }}><Ic d={P.sun} /><span>{ar ? 'نهاري' : 'Light'}</span></button>
          <button type="button" className={theme === 'dark' ? 'on' : ''} onClick={() => { applyTheme('dark'); setTheme('dark'); }}><Ic d={P.moon} /><span>{ar ? 'ليلي' : 'Dark'}</span></button></div>
        <h5>{ar ? 'اللغة' : 'Language'}</h5>
        <div className="seg" role="group" aria-label={ar ? 'اللغة' : 'Language'}>
          <button type="button" className={l === 'ar' ? 'on' : ''} onClick={() => setLang('ar')}><Ic d={P.globe} /><span>عربي</span></button>
          <button type="button" className={l === 'en' ? 'on' : ''} onClick={() => setLang('en')}><Ic d={P.globe} /><span>English</span></button></div>
      </div>
      <div className="drw-f"><small>{ar ? 'سهلة · كاشير ومتجر لكل نشاط' : 'Sahla · POS and store for every business'}</small></div>
    </aside>
  </>);
}

/** شريط سفلي للزوّار: الدليل / بحث / دخول */
export function VisitorNav({ loggedIn = false, onSearch }: { loggedIn?: boolean; onSearch?: () => void }) {
  const ar = useLang() === 'ar';
  return (<nav className="bnav vnav" aria-label={ar ? 'التنقل' : 'Navigation'}>
    <button type="button" onClick={goHome}><Ic d={P.home} /><span>{ar ? 'الدليل' : 'Directory'}</span></button>
    <button type="button" onClick={onSearch}><Ic d={P.search} /><span>{ar ? 'بحث' : 'Search'}</span></button>
    <button type="button" onClick={goLogin}><Ic d={P.user} /><span>{loggedIn ? (ar ? 'حسابي' : 'Account') : (ar ? 'دخول' : 'Sign in')}</span></button>
  </nav>);
}
