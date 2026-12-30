import { useLang } from './i18n';
/** رسمة المتجر والسكوتر (أصلية) — بتظهر في الدخلة وفوق شاشة الدخول */
export function HeroArt({ className = '' }: { className?: string }) {
  return (<svg className={'hero-art ' + className} viewBox="0 0 400 250" preserveAspectRatio="xMidYMax slice" aria-hidden="true">
    <defs><linearGradient id="hg-sky" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stopColor="var(--hero-a,#dbe7ff)" /><stop offset="1" stopColor="var(--hero-b,#f4f8ff)" /></linearGradient></defs>
    <rect width="400" height="250" fill="url(#hg-sky)" />
    <circle cx="326" cy="52" r="26" fill="#ffd9a8" opacity=".85" />
    <rect x="0" y="206" width="400" height="44" fill="#c9d6ee" opacity=".7" />
    <g transform="translate(70 48)"><rect x="0" y="34" width="150" height="124" rx="6" fill="#fff" /><rect x="14" y="74" width="72" height="84" rx="4" fill="#e8f0ff" /><rect x="100" y="74" width="36" height="84" rx="4" fill="#2b5ea7" />
      <path d="M-6 34h162l-10-34H4z" fill="#f0734f" /><g fill="#fff"><path d="M16 0h14l-3 34H10z" /><path d="M44 0h14l-1 34H41z" /><path d="M72 0h14v34H72z" /><path d="M100 0h14l2 34h-14z" /><path d="M128 0h14l4 34h-14z" /></g>
      <rect x="40" y="48" width="70" height="18" rx="9" fill="#17305a" /><circle cx="52" cy="57" r="4" fill="#ffd9a8" /><rect x="62" y="54" width="38" height="6" rx="3" fill="#fff" opacity=".85" />
      <g transform="translate(24 100)"><rect width="30" height="26" rx="4" fill="#ffd9a8" /><rect x="4" y="-9" width="22" height="9" rx="3" fill="#f0734f" /></g></g>
    <g className="hero-scooter"><ellipse cx="300" cy="214" rx="52" ry="6" fill="#17305a" opacity=".16" />
      <circle cx="262" cy="200" r="15" fill="#17305a" /><circle cx="262" cy="200" r="6" fill="#dbe7ff" /><circle cx="334" cy="200" r="15" fill="#17305a" /><circle cx="334" cy="200" r="6" fill="#dbe7ff" />
      <path d="M262 200l18-30h40l14 30" fill="none" stroke="#f0734f" strokeWidth="8" strokeLinecap="round" strokeLinejoin="round" /><path d="M318 170l6-30h14" fill="none" stroke="#17305a" strokeWidth="6" strokeLinecap="round" />
      <rect x="268" y="130" width="40" height="36" rx="6" fill="#2b5ea7" /><rect x="276" y="138" width="24" height="6" rx="3" fill="#fff" opacity=".8" />
      <circle cx="298" cy="104" r="12" fill="#ffd9a8" /><path d="M284 100a14 14 0 0128 0z" fill="#17305a" /><rect x="288" y="114" width="20" height="28" rx="8" fill="#f0734f" /></g>
  </svg>);
}
/** اسم البرنامج: سهلة بالعربي، Sahla بالإنجليزي */
export const useBrandName = () => (useLang() === 'ar' ? 'سهلة' : 'Sahla');
