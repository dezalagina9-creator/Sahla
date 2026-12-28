import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { AnimatedLogo } from './Logo';
/** الافتتاح شغّال؟ (شاشة الدخول بتقراه عشان تستلم اللوجو ثابت من غير ما تعيد الأنيميشن) */
export const introState = { active: false };
const PLAY_MS = 3000; const MORPH_MS = 900; const WAIT_CAP = 7000;
const SPARKS = Array.from({ length: 16 }, (_, i) => { const a = (i / 16) * Math.PI * 2 + (i % 2 ? 0.2 : 0); const r = 78 + (i % 3) * 26; return { x: Math.round(Math.cos(a) * r), y: Math.round(Math.sin(a) * r), d: 1450 + (i % 5) * 40, c: i % 2 ? '#f97516' : '#2250d7', s: 5 + (i % 3) * 2 }; });
/**
 * افتتاح سهلة: الشنطة الزرقا بتترسم بلفّة، الشريط البرتقاني بيلف جواها ويكوّن «س»، فرقعة شرارات ولمعة، والاسم يطلع.
 * وبعدين اللوجو بيطير ويصغر لحد ما يوقع بالظبط مكانه في الشاشة اللي تحت (الدخول أو التطبيق) والخلفية بتدوب، من غير أي قفزة.
 * ready: التطبيق جاهز (خلّص فحص الجلسة). بيستنى أقل مدة للأنيميشن وكمان ready. لمسة = تخطّي.
 */
export default function Intro({ ready, onDone }: { ready: boolean; onDone: () => void }) {
  const rootRef = useRef<HTMLDivElement>(null); const iconRef = useRef<HTMLDivElement>(null);
  const reduce = useMemo(() => !!window.matchMedia?.('(prefers-reduced-motion: reduce)').matches, []);
  const [minDone, setMinDone] = useState(false); const [force, setForce] = useState(false); const [skip, setSkip] = useState(false); const [exit, setExit] = useState(false);
  useEffect(() => {
    introState.active = true; document.documentElement.classList.add('intro-on');
    const a = setTimeout(() => setMinDone(true), reduce ? 500 : PLAY_MS); const b = setTimeout(() => setForce(true), WAIT_CAP);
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
  const word = 'sahla'.split('');
  return (<div ref={rootRef} className="sp" role="img" aria-label="سهلة" onClick={() => setSkip(true)}>
    <div className="sp-bg" />
    <div className="sp-stage">
      <i className="sp-ring b" /><i className="sp-ring o" />
      <div ref={iconRef} className="sp-icon"><div className="sp-pop"><div className="sp-persp"><AnimatedLogo size={200} epic /></div></div>
        <div className="sp-sparks" aria-hidden="true">{SPARKS.map((p, i) => <i key={i} style={{ ['--x' as any]: p.x + 'px', ['--y' as any]: p.y + 'px', ['--d' as any]: p.d + 'ms', background: p.c, width: p.s, height: p.s }} />)}</div></div>
      <i className="sp-floor" />
    </div>
    <div className="sp-ar">سهلة</div>
    <div className="sp-bar" />
    <div className="sp-word" dir="ltr" aria-hidden="true">{word.map((c, i) => <span key={i} className="sp-ch" style={{ ['--i' as any]: i }}><i>{c}</i></span>)}</div>
    <div className="sp-tag">كاشير ومتجر</div>
    <div className="sp-skip">المس للتخطي</div>
  </div>);
}
