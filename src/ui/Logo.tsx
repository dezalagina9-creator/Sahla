/** شعار سهلة: شنطة تسوّق فيها حرف «س» (أزرق + برتقاني). الصور في public/logo-*.png (طبقات شفافة). */
const u = (n: string) => `./logo-${n}.png`;
export const Mark = ({ size = 64, tile = true }: { size?: number; tile?: boolean }) => (
  <span role="img" aria-label="سهلة" style={{ display: 'inline-grid', placeItems: 'center', width: size, height: size, borderRadius: tile ? size * 0.22 : 0, background: tile ? '#fff' : 'transparent', boxShadow: tile ? '0 4px 14px rgba(34,80,215,.18)' : 'none', flex: 'none' }}>
    <img src={u('mark')} alt="" width={size * 0.72} height={size * 0.72} style={{ objectFit: 'contain' }} draggable={false} />
  </span>
);
/** لوجو متحرك بطبقتين. size = الارتفاع بالبكسل.
 *  still: ثابت من أول لحظة (لما يستلم من شاشة الافتتاح). loop: لمعة بتعدّي كل فترة. brand: علامة هدف انتقال الافتتاح. */
export const AnimatedLogo = ({ size = 120, loop = false, pop = false, still = false, brand = false }: { size?: number; loop?: boolean; pop?: boolean; still?: boolean; brand?: boolean }) => (
  <div className={`alogo${loop ? ' loop' : ''}${pop ? ' pop' : ''}${still ? ' still' : ''}`} role="img" aria-label="سهلة" style={{ height: size }} {...(brand ? { 'data-brand-logo': '' } : {})}>
    <img className="al-b" src={u('blue')} alt="" draggable={false} />
    <img className="al-o" src={u('orange')} alt="" draggable={false} />
    <div className="al-s" />
  </div>
);

/** لوجو المصافحة (شاشة الافتتاح + فوق بطاقة الدخول). طبقات PNG شفافة في public/lg-*.png، إحداثياتها على لوحة 564×600 (القص المحكم حوالين اللوجو؛ الأصل 1024 والإزاحة 230,240).
 *  play: الأنيميشن الكامل (الحلقة بتتقفل على المصافحة، الصندوق والفلوس بيتبادلوا، السكوتر يمشي يمين ويختفي).
 *  still: الحالة النهائية ثابتة (الصندوق عند اليسار والفلوس عند اليمين، من غير سكوتر). brand: هدف انتقال الافتتاح. */
const L = { ring: [242, 252, 540], pl: [298, 332, 120], pr: [590, 324, 119], money: [382, 338, 50], box: [595, 377, 55], sc: [448, 515, 114], text: [318, 546, 388] } as const;
const at = (k: keyof typeof L) => ({ left: `${(L[k][0] - 230) / 5.64}%`, top: `${(L[k][1] - 240) / 6}%`, width: `${L[k][2] / 5.64}%` });
const g = (n: string) => `./lg-${n}.png`;
export const HandshakeLogo = ({ size = 260, still = false, brand = false }: { size?: number; still?: boolean; brand?: boolean }) => (
  <div className={`hs ${still ? 'still' : 'play'}`} role="img" aria-label="سهلة — بين البائع والمشتري" style={{ width: size, height: Math.round((size * 600) / 564), ['--u' as any]: `${size / 564}px` }} {...(brand ? { 'data-brand-logo': '' } : {})}>
    <img className="hs-ring" src={g('ring')} alt="" style={at('ring')} draggable={false} />
    <img className="hs-p l" src={g('pl')} alt="" style={at('pl')} draggable={false} />
    <img className="hs-p r" src={g('pr')} alt="" style={at('pr')} draggable={false} />
    <span className="hs-it hs-money" style={at('money')}><img src={g('money')} alt="" draggable={false} /></span>
    <span className="hs-it hs-box" style={at('box')}><img src={g('box')} alt="" draggable={false} /></span>
    <img className="hs-text" src={g('text')} alt="" style={at('text')} draggable={false} />
    {!still && <img className="hs-sc" src={g('scooter')} alt="" style={at('sc')} draggable={false} />}
    {!still && <><i className="hs-pulse a" /><i className="hs-pulse b" /><i className="hs-pulse c" /></>}
  </div>
);
