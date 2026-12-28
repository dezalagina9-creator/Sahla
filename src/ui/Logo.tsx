/** شعار سهلة: شنطة تسوّق فيها حرف «س» (أزرق + برتقاني). الصور في public/logo-*.png (طبقات شفافة). */
const u = (n: string) => `./logo-${n}.png`;
export const Mark = ({ size = 64, tile = true }: { size?: number; tile?: boolean }) => (
  <span role="img" aria-label="سهلة" style={{ display: 'inline-grid', placeItems: 'center', width: size, height: size, borderRadius: tile ? size * 0.22 : 0, background: tile ? '#fff' : 'transparent', boxShadow: tile ? '0 4px 14px rgba(34,80,215,.18)' : 'none', flex: 'none' }}>
    <img src={u('mark')} alt="" width={size * 0.72} height={size * 0.72} style={{ objectFit: 'contain' }} draggable={false} />
  </span>
);
/** لوجو متحرك بطبقتين. size = الارتفاع بالبكسل.
 *  epic: أنيميشن الافتتاح الكبير. still: ثابت من أول لحظة (لما يستلم من شاشة الافتتاح). loop: لمعة بتعدّي كل فترة. brand: علامة هدف انتقال الافتتاح. */
export const AnimatedLogo = ({ size = 120, loop = false, pop = false, still = false, epic = false, brand = false }: { size?: number; loop?: boolean; pop?: boolean; still?: boolean; epic?: boolean; brand?: boolean }) => (
  <div className={`alogo${loop ? ' loop' : ''}${pop ? ' pop' : ''}${still ? ' still' : ''}${epic ? ' epic' : ''}`} role="img" aria-label="سهلة" style={{ height: size }} {...(brand ? { 'data-brand-logo': '' } : {})}>
    <img className="al-b" src={u('blue')} alt="" draggable={false} />
    <img className="al-o" src={u('orange')} alt="" draggable={false} />
    <div className="al-s" />
  </div>
);
