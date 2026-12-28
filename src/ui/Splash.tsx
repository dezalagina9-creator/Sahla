import { useEffect } from 'react';
/** شاشة افتتاح Sahla بهوية الكاشير والمتجر الجديدة. */
export default function Splash({ onDone, ms = 2200 }: { onDone: () => void; ms?: number }) {
  useEffect(() => {
    const reduce = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;
    const id = window.setTimeout(onDone, reduce ? 500 : ms);
    return () => window.clearTimeout(id);
  }, [onDone, ms]);
  return <div className="sp sahla-splash" role="img" aria-label="سهلة Sahla — Cashier & E-Commerce" onClick={onDone}>
    <div className="sahla-splash-art" aria-hidden="true">
      <img className="sahla-splash-logo" src="./sahla-logo.svg" alt="" />
      <img className="sahla-handoff sahla-handoff-left" src="./sahla-logo.svg" alt="" />
      <img className="sahla-handoff sahla-handoff-right" src="./sahla-logo.svg" alt="" />
      <span className="sahla-handshake-pulse" />
    </div>
    <div className="sp-skip">المس للمتابعة</div>
  </div>;
}
