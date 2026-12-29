/** Sahla brand mark and animated mark wrapper. */
export const Mark = ({ size = 64, tile = false }: { size?: number; tile?: boolean }) => (
  <img src="./sahla-mark.svg" width={size} height={size} alt="Sahla — سهلة"
    className={tile ? 'sahla-mark tile' : 'sahla-mark'} draggable={false} />
);
export const AnimatedLogo = ({ size = 120, loop = false }: { size?: number; loop?: boolean }) => (
  <span className={loop ? 'sahla-mark-wrap loop' : 'sahla-mark-wrap'} style={{ width: size, height: size }}>
    <Mark size={size} />
  </span>
);

/** لوجو المصافحة (شاشة الافتتاح + فوق بطاقة الدخول). طبقات PNG شفافة في public/lg-*.png، إحداثياتها على لوحة 564×600 (القص المحكم حوالين اللوجو؛ الأصل 1024 والإزاحة 230,240).
 *  play: الأنيميشن الكامل (الحلقة بتتقفل على المصافحة، الصندوق والفلوس بيتبادلوا، السكوتر يمشي يمين ويختفي).
 *  still: الحالة النهائية ثابتة (الصندوق عند اليسار والفلوس عند اليمين، من غير سكوتر). brand: هدف انتقال الافتتاح. */
const L = { ring: [242, 252, 540], pl: [314, 333, 88], pr: [622, 333, 89], money: [382, 338, 50], box: [595, 377, 55], sc: [448, 515, 114], text: [318, 546, 388], ho: [433, 292, 135], hn: [428, 283, 172] } as const;
const at = (k: keyof typeof L) => ({ left: `${(L[k][0] - 230) / 5.64}%`, top: `${(L[k][1] - 240) / 6}%`, width: `${L[k][2] / 5.64}%` });
const g = (n: string) => `./lg-${n}.png`;
export const HandshakeLogo = ({ size = 260, still = false, brand = false }: { size?: number; still?: boolean; brand?: boolean }) => (
  <div className={`hs ${still ? 'still' : 'play'}`} role="img" aria-label="سهلة — بين البائع والمشتري" style={{ width: size, height: Math.round((size * 600) / 564), ['--u' as any]: `${size / 564}px` }} {...(brand ? { 'data-brand-logo': '' } : {})}>
    <img className="hs-ring" src={g('ring')} alt="" style={at('ring')} draggable={false} />
    <span className="hs-h o" style={at('ho')}><img src={g('hand-o')} alt="" draggable={false} /></span>
    <span className="hs-h n" style={at('hn')}><img src={g('hand-n')} alt="" draggable={false} /></span>
    <img className="hs-p l" src={g('pl')} alt="" style={at('pl')} draggable={false} />
    <img className="hs-p r" src={g('pr')} alt="" style={at('pr')} draggable={false} />
    <span className="hs-it hs-money" style={at('money')}><img src={g('money')} alt="" draggable={false} /></span>
    <span className="hs-it hs-box" style={at('box')}><img src={g('box')} alt="" draggable={false} /></span>
    <img className="hs-text" src={g('text')} alt="" style={at('text')} draggable={false} />
    {!still && <img className="hs-sc" src={g('scooter')} alt="" style={at('sc')} draggable={false} />}
    {!still && <><i className="hs-pulse a" /><i className="hs-pulse b" /><i className="hs-pulse c" /></>}
  </div>
);
