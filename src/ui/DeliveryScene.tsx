/** مشهد افتتاح سهلة: الكابتن يخرج من المتجر، يحمّل الطلب، يركب السكوتر، يوصل البيت، يسلّم ويمشي. (رسم SVG أصلي بحركة CSS) */
const Walker = ({ cls, box = true }: { cls: string; box?: boolean }) => (
  <g className={cls}><ellipse cx="0" cy="0" rx="17" ry="3.5" fill="#17305a" opacity=".18" />
    <g transform="translate(-1 -34)"><g className="leg b"><rect x="-4.5" y="0" width="9" height="32" rx="4" fill="#16254a" /><path d="M-5 30h14a3 3 0 013 3v1H-5z" fill="#0f1830" /></g></g>
    <g transform="translate(2 -34)"><g className="leg f"><rect x="-4.5" y="0" width="9" height="32" rx="4" fill="#1d3262" /><path d="M-5 30h14a3 3 0 013 3v1H-5z" fill="#0f1830" /></g></g>
    <rect x="-24" y="-70" width="15" height="32" rx="4" fill="#f0734f" /><rect x="-22" y="-66" width="11" height="4" rx="2" fill="#fff" opacity=".85" />
    <rect x="-12" y="-72" width="24" height="42" rx="9" fill="#2b5ea7" /><rect x="-12" y="-52" width="24" height="5" fill="#fff" opacity=".7" />
    <circle cx="3" cy="-84" r="10.5" fill="#e9b98f" /><path d="M-8 -86a11 11 0 0122 0z" fill="#17305a" /><rect x="9" y="-87" width="7" height="3" rx="1.5" fill="#17305a" /><circle cx="9" cy="-82" r="1.3" fill="#2a1a10" />
    <path d="M2 -66l16 12" stroke="#2b5ea7" strokeWidth="8" strokeLinecap="round" />
    {box && <g className="wbox"><rect x="10" y="-62" width="26" height="20" rx="3" fill="#f6d9ae" /><rect x="10" y="-54" width="26" height="4" fill="#f0734f" /><rect x="21" y="-62" width="4" height="20" fill="#e9c288" /></g>}
    <circle cx="19" cy="-54" r="4" fill="#e9b98f" />
  </g>);
const Wheel = ({ x }: { x: number }) => (<g transform={`translate(${x} -17)`}><circle r="17" fill="#141a2b" /><g className="spin"><circle r="10.5" fill="#cfd8ea" /><circle r="3.5" fill="#17305a" />{[0, 60, 120].map((a) => <rect key={a} x="-1.2" y="-10" width="2.4" height="20" fill="#8da0c4" transform={`rotate(${a})`} />)}</g></g>);
export default function DeliveryScene() {
  return (<svg className="dscene" viewBox="0 0 390 470" preserveAspectRatio="xMidYMax slice" aria-hidden="true">
    <defs><linearGradient id="ds-sky" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stopColor="#bcd3ff" /><stop offset="1" stopColor="#fdf3e6" /></linearGradient>
      <linearGradient id="ds-road" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stopColor="#5b6684" /><stop offset="1" stopColor="#434c66" /></linearGradient></defs>
    <rect width="390" height="470" fill="url(#ds-sky)" /><circle cx="300" cy="70" r="30" fill="#fff4d6" opacity=".95" />
    <g className="cam far"><g fill="#cdd9f2">{[0, 140, 300, 470, 640, 800, 980, 1150, 1320, 1500].map((x, i) => <rect key={x} x={x} y={250 - (i % 3) * 26} width={90 + (i % 2) * 30} height={200} rx="4" />)}</g>
      <g fill="#b9c8e6">{[60, 230, 400, 560, 730, 900, 1080, 1250, 1420].map((x, i) => <rect key={x} x={x} y={290 - (i % 2) * 24} width={70} height={200} rx="4" />)}</g></g>
    <g className="cam mid"><g fill="#7fb38a">{[330, 700, 940, 1300].map((x) => <g key={x}><rect x={x - 3} y="330" width="6" height="60" fill="#6b4a36" /><circle cx={x} cy="312" r="30" /><circle cx={x - 18} cy="330" r="20" /><circle cx={x + 18} cy="330" r="20" /></g>)}</g></g>
    <g className="cam">
      <rect x="-200" y="388" width="2200" height="22" fill="#e7e1d6" /><rect x="-200" y="410" width="2200" height="70" fill="url(#ds-road)" />
      <g fill="#fff" opacity=".8">{Array.from({ length: 40 }, (_, i) => <rect key={i} x={-120 + i * 60} y="443" width="30" height="4" rx="2" />)}</g>
      {/* المتجر */}
      <g><rect x="20" y="238" width="230" height="150" rx="6" fill="#fbf7ef" /><rect x="20" y="238" width="230" height="22" rx="6" fill="#e8dfcf" />
        <rect x="52" y="186" width="166" height="32" rx="9" fill="#17305a" /><text x="135" y="209" textAnchor="middle" fontSize="20" fontWeight="800" fill="#fff" fontFamily="system-ui,sans-serif">سهلة · Sahla</text>
        <path d="M12 262h246l-12-34H24z" fill="#f0734f" /><g fill="#fff">{[0, 1, 2, 3, 4, 5].map((i) => <path key={i} d={`M${24 + i * 41} 228h20l-2 34h-20z`} opacity=".92" />)}</g>
        <path d="M12 262h246q-5 14-20.5 14T217 262q-5 14-20.5 14T176 262q-5 14-20.5 14T135 262q-5 14-20.5 14T94 262q-5 14-20.5 14T53 262q-5 14-20.5 14T12 262z" fill="#d95f3d" />
        <rect x="36" y="292" width="88" height="70" rx="4" fill="#cfe3ff" /><rect x="36" y="292" width="88" height="70" rx="4" fill="none" stroke="#17305a" strokeWidth="3" /><path d="M42 355l30-50h14l-30 50z" fill="#fff" opacity=".35" />
        <rect x="46" y="338" width="20" height="24" rx="3" fill="#f6d9ae" /><rect x="72" y="344" width="22" height="18" rx="3" fill="#f0734f" />
        <rect x="140" y="292" width="62" height="96" rx="4" fill="#17305a" /><rect x="146" y="298" width="50" height="90" rx="3" className="sdoor" fill="#2b5ea7" /><circle cx="190" cy="346" r="3" fill="#ffd9a8" />
        <rect x="214" y="330" width="30" height="58" rx="4" fill="#e9e1d1" /><circle cx="229" cy="318" r="14" fill="#6aa97a" /></g>
      {/* البيت */}
      <g><path d="M1070 280l110-70 110 70z" fill="#a8483a" /><rect x="1086" y="280" width="188" height="108" fill="#f6ead7" />
        <rect x="1104" y="304" width="42" height="42" rx="3" fill="#cfe3ff" stroke="#17305a" strokeWidth="3" /><path d="M1104 304h18v42h-18z" fill="#f0734f" opacity=".85" /><rect x="1222" y="304" width="42" height="42" rx="3" fill="#cfe3ff" stroke="#17305a" strokeWidth="3" /><path d="M1264 304h-18v42h18z" fill="#f0734f" opacity=".85" />
        <rect x="1155" y="316" width="50" height="72" rx="4" fill="#7a4b32" /><rect x="1160" y="321" width="40" height="67" rx="3" className="hdoor" fill="#8f5a3d" /><rect x="1160" y="321" width="40" height="67" rx="3" className="hopen" fill="#f3d9b0" /><circle cx="1195" cy="356" r="2.6" fill="#ffd9a8" /><rect x="1170" y="298" width="20" height="12" rx="2" fill="#17305a" /><text x="1180" y="308" textAnchor="middle" fontSize="9" fill="#fff" fontFamily="system-ui">12</text>
        <rect x="1040" y="362" width="260" height="6" rx="3" fill="#d9cfbd" />{[1050, 1070, 1090, 1260, 1280].map((x) => <rect key={x} x={x} y="350" width="6" height="38" rx="2" fill="#fbf7ef" />)}
        <circle cx="1325" cy="340" r="26" fill="#6aa97a" /><rect x="1322" y="360" width="6" height="28" fill="#6b4a36" /></g>
      <Walker cls="walker w1" />
      <g className="resident"><g transform="translate(1180 388)"><ellipse rx="14" ry="3" fill="#17305a" opacity=".16" /><rect x="-9" y="-36" width="18" height="36" rx="6" fill="#3b4a73" /><rect x="-12" y="-66" width="24" height="34" rx="10" fill="#7c5cbf" /><circle cx="0" cy="-76" r="10" fill="#d9a77d" /><path d="M-10 -78q10 -14 20 0v-4q-10 -12 -20 0z" fill="#2a1a10" /><path d="M10 -58l18 8" stroke="#7c5cbf" strokeWidth="7" strokeLinecap="round" /><circle cx="29" cy="-50" r="4" fill="#d9a77d" /></g></g>
      <Walker cls="walker w2" />
      <g className="scooter"><ellipse cx="0" cy="-1" rx="62" ry="4" fill="#17305a" opacity=".2" /><Wheel x={-44} /><Wheel x={46} />
        <path d="M-66 -34c0-20 18-30 36-30h34c10 0 14 6 18 16l12 22h-22l-8-12h-42c-8 0-14 6-14 14z" fill="#f0734f" /><path d="M30 -48l8-30" stroke="#17305a" strokeWidth="5" strokeLinecap="round" /><path d="M30 -78h14" stroke="#17305a" strokeWidth="5" strokeLinecap="round" /><path d="M46 -22l-10 -26" stroke="#9fb1d3" strokeWidth="5" strokeLinecap="round" />
        <rect x="-70" y="-84" width="44" height="36" rx="6" fill="#2b5ea7" /><rect x="-70" y="-84" width="44" height="9" rx="4" fill="#17305a" /><text x="-48" y="-56" textAnchor="middle" fontSize="18" fontWeight="800" fill="#fff" fontFamily="system-ui">س</text>
        <path d="M-30 -58h30v10h-30z" fill="#17305a" opacity=".85" /><circle cx="52" cy="-50" r="4" fill="#fff6c9" />
        <g className="rider"><rect x="-6" y="-120" width="22" height="42" rx="9" fill="#2b5ea7" transform="rotate(8 0 -80)" /><circle cx="8" cy="-130" r="10.5" fill="#e9b98f" /><path d="M-3 -132a11 11 0 0122 0z" fill="#17305a" /><rect x="14" y="-134" width="7" height="3" rx="1.5" fill="#17305a" /><path d="M10 -108l22 22" stroke="#2b5ea7" strokeWidth="8" strokeLinecap="round" /><circle cx="34" cy="-84" r="4" fill="#e9b98f" /><path d="M0 -80l22 24l-6 22" fill="none" stroke="#1d3262" strokeWidth="10" strokeLinecap="round" strokeLinejoin="round" /></g>
        <g className="cbox"><rect x="-64" y="-100" width="30" height="16" rx="3" fill="#f6d9ae" /><rect x="-64" y="-94" width="30" height="4" fill="#f0734f" /></g></g>
    </g></svg>);
}
