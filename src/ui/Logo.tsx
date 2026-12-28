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
