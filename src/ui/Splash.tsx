import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { HeroArt, useBrandName } from './Hero'; import DeliveryScene from './DeliveryScene';
/** الافتتاح شغّال؟ (شاشة الدخول بتقراه عشان تستلم اللوجو ثابت من غير ما تعيد الأنيميشن) */
export const introState = { active: false };
const FULL_MS = 9500; const PLAY_MS = 2600
const dayKey = () => new Date().toISOString().slice(0, 10);
const seenToday = () => { try { return localStorage.getItem('sahla-intro-day') === dayKey(); } catch { return false; } };; const MORPH_MS = 900; const WAIT_CAP = 12000;
const SIZE = Math.round(Math.min(340, Math.max(230, (typeof window !== 'undefined' ? window.innerWidth : 390) * 0.84))); const SIZE_H = Math.round((SIZE * 600) / 564);
/**
 * افتتاح سهلة: لوجو المصافحة (الحلقة تتقفل، الصندوق والفلوس يتبادلوا، السكوتر يمشي يمين ويختفي).
 * وبعدين اللوجو بيصغر ويطير لحد ما يوقع بالظبط مكانه فوق بطاقة الدخول (أو يتلاشى لو المستخدم داخل التطبيق) والخلفية بتدوب، من غير أي قفزة.
 * ready: التطبيق جاهز (خلّص فحص الجلسة). بيستنى أقل مدة للأنيميشن وكمان ready. لمسة = تخطّي.
 */
export default function Intro({ ready, onDone }: { ready: boolean; onDone: () => void }) {
  const rootRef = useRef<HTMLDivElement>(null); const iconRef = useRef<HTMLDivElement>(null);
  const brand = useBrandName(); const full = useMemo(() => !seenToday() && !window.matchMedia?.('(prefers-reduced-motion: reduce)').matches, []); const reduce = useMemo(() => !!window.matchMedia?.('(prefers-reduced-motion: reduce)').matches, []);
  const [minDone, setMinDone] = useState(false); const [force, setForce] = useState(false); const [skip, setSkip] = useState(false); const [exit, setExit] = useState(false);
  useEffect(() => {
    introState.active = true; try { localStorage.setItem('sahla-intro-day', dayKey()); } catch { /* storage may be disabled */ } document.documentElement.classList.add('intro-on');
    const a = setTimeout(() => setMinDone(true), reduce ? 500 : (full ? FULL_MS : PLAY_MS)); const b = setTimeout(() => setForce(true), WAIT_CAP);
    return () => { clearTimeout(a); clearTimeout(b); introState.active = false; document.documentElement.classList.remove('intro-on'); };
  }, []);
  useEffect(() => { if (!exit && (skip || (minDone && (ready || force)))) setExit(true); }, [skip, minDone, ready, force, exit]);
  useLayoutEffect(() => {
    if (!exit) return; const root = rootRef.current, el = iconRef.current; if (!root || !el) return onDone();
    const dur = reduce ? 250 : MORPH_MS; const r = el.getBoundingClientRect(); const tgt = document.querySelector('[data-brand-logo]') as HTMLElement | null; const t = tgt?.getBoundingClientRect();
    root.classList.add('out'); root.style.setProperty('--mt', dur + 'ms'); el.style.transition = `transform ${dur}ms cubic-bezier(.65,0,.2,1), opacity ${Math.round(dur * 0.6)}ms ease ${Math.round(dur * 0.4)}ms`;
    if (t && t.width > 0 && t.height > 0) { const s = t.height / r.height; const dx = t.left + t.width / 2 - (r.left + r.width / 2); const dy = t.top + t.height / 2 - (r.top + r.height / 2); requestAnimationFrame(() => { el.style.transform = `translate(${dx}px,${dy}px) scale(${s})`; }); }
    else requestAnimationFrame(() => { el.style.transform = 'scale(.8)'; el.style.opacity = '0'; });
    const id = setTimeout(onDone, dur + 40); return () => clearTimeout(id);
  }, [exit]);
  return (<div ref={rootRef} className="sp sp2" role="img" aria-label={brand} onClick={() => setSkip(true)}>
    <div className="sp-bg" />
    <div ref={iconRef} className={"sp-hero" + (full ? " full" : "")}>{full ? <div className="dscene-wrap"><DeliveryScene /></div> : <HeroArt />}<div className="sp-word">{brand}</div></div>
    <div className="sp-skip">{brand === 'سهلة' ? 'المس للتخطي' : 'Tap to skip'}</div>
  </div>);
}
