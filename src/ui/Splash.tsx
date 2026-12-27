import { useEffect } from 'react';
import { AnimatedLogo } from './Logo';
/** شاشة الافتتاح: الشنطة الزرقا تتفتح، شريط البرتقاني يلف جواها ويكوّن حرف «س»، لمعة، وبعدين الاسم يطلع. بتتخطى بلمسة. */
export default function Splash({ onDone, ms = 3400 }: { onDone: () => void; ms?: number }) {
  useEffect(() => { const reduce = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches; const id = setTimeout(onDone, reduce ? 700 : ms); return () => clearTimeout(id); }, []);
  const word = 'sahla'.split('');
  return (<div className="sp" role="img" aria-label="سهلة" onClick={onDone}>
    <div className="sp-icon"><AnimatedLogo size={200} pop /></div>
    <div className="sp-ar">سهلة</div>
    <div className="sp-word" dir="ltr" aria-hidden="true">{word.map((c, i) => <span key={i} className="sp-ch" style={{ ['--i' as any]: i }}><i>{c}</i></span>)}</div>
    <div className="sp-tag">كاشير ومتجر</div>
    <div className="sp-skip">المس للتخطي</div>
  </div>);
}
