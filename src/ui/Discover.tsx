import { SideMenu, VisitorNav } from './SideMenu';
import { getPosition, geoError } from './geo';
import { lazy, Suspense, useEffect, useState, type ReactNode } from 'react';
import { DIR_SECTIONS, searchActivities, fmtKm, normalizeStore, type PubCategory, type DirSection } from '../core';
import { Mark } from './Logo';
import { GI } from './icons';
import { pushBack, hasBack as navHas, goBack } from './nav';
import type { SProd, SSvc } from './StoreFront';
const StoreFront = lazy(() => import('./StoreFront'));
import { db } from './cloud';
import { useLang } from './i18n';
interface Item { id: string; name: string; code: string | null; category: PubCategory; subcategory: string | null; logo_url: string | null; cover_url?: string | null; gallery_urls?: string[]; recommendation_score?: number; business_type?: string; address: string | null; phone: string | null; whatsapp: string | null; delivers: boolean; hours: string | null; distance_km: number | null; rating_average?: number; rating_count?: number; visits_30d?: number; orders_30d?: number; sold_units_30d?: number; rank_score?: number }
interface Prof extends Item { description: string | null; cover_url: string | null; lat: number | null; lng: number | null; show_catalog: boolean; activities: string[] | null; store: unknown }
const PAGE = 20;
const digits = (s: string | null) => (s || '').replace(/\D/g, '');
const RADIUS_KEY = 'nv_radius';
const getRadius = (): number | null => { try { const v = localStorage.getItem(RADIUS_KEY); return v === null ? 10 : v === 'all' ? null : Number(v) || 10; } catch { return 10; } };
const saveRadius = (r: number | null) => { try { localStorage.setItem(RADIUS_KEY, r == null ? 'all' : String(r)); } catch { /* ignore */ } };
interface Sel { acts: string[] | null; q: string; label: string; tone?: string }
/** تنقّل الدليل بيتحفظ طول الجلسة: لما تدخل صفحة الطلب وترجع تلاقي نفس المتجر مفتوح */
const NAV: { cat: string | null; sel: Sel | null; pick: string | null } = { cat: null, sel: null, pick: null };
const PUB_CARD_CACHE = new Map<string, Item>();
const secOfAct = (k: string): DirSection | undefined => DIR_SECTIONS.find((s) => s.subs.some((b) => b.acts.includes(k)));
let navDir: 'fwd' | 'back' = 'fwd';
/** دليل الزوّار: بيشتغل من غير حساب. بطاقات الأقسام ← بطاقات أنواع المحلات ← بطاقات الأنشطة بالأقرب ← صفحة المتجر. */
export default function Discover({ onBack, onOrder, top, notice, initialStoreId, initialBranchId }: { onBack?: () => void; onOrder: (code: string) => void; top?: ReactNode; notice?: ReactNode; initialStoreId?: string; initialBranchId?: string }) {
  const l = useLang(); const [cat, setCatS] = useState<string | null>(NAV.cat); const [sel, setSelS] = useState<Sel | null>(NAV.sel); const [pick, setPickS] = useState<string | null>(initialStoreId || NAV.pick);
  const setCat = (v: string | null) => { NAV.cat = v; setCatS(v); }; const setSel = (v: Sel | null) => { NAV.sel = v; setSelS(v); }; const setPick = (v: string | null) => { NAV.pick = v; setPickS(v); };
  const [pos, setPos] = useState<{ lat: number; lng: number } | null>(null); const [locMsg, setLocMsg] = useState(''); const [radius, setRadiusS] = useState<number | null>(getRadius()); const [q, setQ] = useState('');
  const setRadius = (r: number | null) => { setRadiusS(r); saveRadius(r); };
  const locate = async () => { setLocMsg(''); try { const x = await getPosition(); setPos({ lat: x.lat, lng: x.lng }); } catch (e) { setLocMsg(l === 'ar' ? geoError(e, 'ar') + ' هنعرض النتائج من غير ترتيب بالمسافة.' : geoError(e, 'en') + ' Results will be shown without distance sorting.'); } };
  useEffect(() => { if (!pos) locate(); }, []);
  useEffect(() => { const h = () => { setCatS(NAV.cat); setSelS(NAV.sel); setPickS(NAV.pick); }; window.addEventListener('nv-nav', h); return () => window.removeEventListener('nv-nav', h); }, []);
  const fwd = <T,>(f: (v: T) => void) => (v: T) => { const snap = { ...NAV }; pushBack(() => { Object.assign(NAV, snap); navDir = 'back'; window.dispatchEvent(new Event('nv-nav')); }); navDir = 'fwd'; f(v); };
  const back = () => { navDir = 'back'; if (navHas()) return goBack(); if (pick) return setPick(null); if (sel) return setSel(null); if (cat) return setCat(null); NAV.cat = NAV.sel = NAV.pick = null; onBack?.(); };
  const hasBack = !!(pick || sel || cat || onBack);
  const ar = l === 'ar'; const hits = q.trim().length >= 2 ? searchActivities(q) : [];
  const search = (
    <div className="dsearch"><span className="si"><GI k="search" size={18} /></span><input type="search" enterKeyHint="search" placeholder={ar ? 'ابحث: محل موبايل، حلاق، قطع غيار، صيدلية…' : 'Search: phone shop, barber, spare parts…'} value={q} onChange={(e) => setQ(e.target.value)} aria-label={ar ? 'بحث' : 'Search'} />
      {q.trim().length >= 2 && <div className="dres">{hits.map((h) => <button key={h.key} type="button" onClick={() => fwd(setSel)({ acts: [h.key], q: '', label: h[l], tone: secOfAct(h.key)?.tone })}><b>{h[l]}</b><small>{secOfAct(h.key)?.[l]}</small></button>)}
        <button type="button" className="all" onClick={() => fwd(setSel)({ acts: hits.length ? hits.map((h) => h.key) : null, q: q.trim(), label: q.trim() })}>{ar ? `كل نتائج «${q.trim()}»` : `All results for “${q.trim()}”`}</button></div>}</div>);
  if (pick) return <Detail id={pick} onBack={back} onOrder={onOrder} pos={pos} initialBranchId={initialBranchId} />;
  if (sel) return <List cat={null} acts={sel.acts} q0={sel.q} title={sel.label} tone={sel.tone} pos={pos} locMsg={locMsg} locate={locate} radius={radius} setRadius={setRadius} onBack={back} onPick={fwd(setPick)} />;
  const sec = cat ? DIR_SECTIONS.find((x) => x.key === cat) : undefined;
  if (sec) return (<Shell title={sec[l]} onBack={back}>{search}<RadiusBar radius={radius} setRadius={setRadius} />
    <button type="button" className="oall" style={{ ['--tone' as any]: sec.tone }} onClick={() => fwd(setSel)({ acts: sec.subs.flatMap((b) => b.acts), q: '', label: sec[l], tone: sec.tone })}><span className="oi"><GI k={sec.icon} size={22} duo /></span><b>{ar ? `كل ${sec.ar}` : `All ${sec.en}`}</b><span className="arr"><GI k="chevron" size={16} /></span></button>
    <div className="ogrid">{sec.subs.map((b) => <button key={b.key} type="button" className="ocard" style={{ ['--tone' as any]: sec.tone }} onClick={() => fwd(setSel)({ acts: b.acts, q: '', label: b[l], tone: sec.tone })}><span className="oi"><GI k={b.icon} size={26} duo /></span><b>{b[l]}</b></button>)}</div></Shell>);
  return (<Shell title={ar ? 'إيه اللي بتدور عليه؟' : 'What are you looking for?'} onBack={hasBack ? back : undefined} right={top}>{notice}{search}<RadiusBar radius={radius} setRadius={setRadius} />
    <div className="ogrid">{DIR_SECTIONS.map((c) => <button key={c.key} type="button" className="ocard" style={{ ['--tone' as any]: c.tone }} onClick={() => fwd(setCat)(c.key)}><span className="oi"><GI k={c.icon} size={28} duo /></span><b>{c[l]}</b><small>{c.subs.slice(0, 3).map((x) => x[l]).join(ar ? '، ' : ', ')}…</small></button>)}</div></Shell>);
}
function RadiusBar({ radius, setRadius }: { radius: number | null; setRadius: (r: number | null) => void }) {
  const l = useLang(); return (<div className="row rad"><small>{l === 'ar' ? 'المحيط حواليك:' : 'Within:'}</small>{[1, 3, 5, 10, 25].map((k) => <button key={k} type="button" className={radius === k ? 'on' : ''} onClick={() => setRadius(k)}>{k} {l === 'ar' ? 'كم' : 'km'}</button>)}<button type="button" className={radius == null ? 'on' : ''} onClick={() => setRadius(null)}>{l === 'ar' ? 'الكل' : 'All'}</button></div>);
}
function Shell({ title, onBack, right, children }: { title: string; onBack?: () => void; right?: ReactNode; children: ReactNode }) {
  const dir = navDir; useEffect(() => { navDir = 'fwd'; }, []);
  useEffect(() => { window.scrollTo(0, 0); }, [title]);
  return (<div className="dpage has-vnav"><div className="dbox" key={title} data-nav={dir}><div className="dhead">{!onBack && <Mark size={36} />}{onBack && <button type="button" className="dback" onClick={onBack} aria-label="رجوع"><GI k="chevron" size={20} /></button>}<h3>{title}</h3>{right && <div className="dright">{right}</div>}<SideMenu /></div>{children}</div><VisitorNav onSearch={() => { const el = document.querySelector<HTMLInputElement>('.dpage input[type=search],.dpage input[type=text]'); if (el) { el.scrollIntoView({ block: 'center' }); el.focus(); } else window.scrollTo({ top: 0, behavior: 'smooth' }); }} /></div>);
}
function List({ cat, acts, q0, title, tone, pos, locMsg, locate, radius, setRadius, onBack, onPick }: { cat: PubCategory | null; acts: string[] | null; q0: string; title: string; tone?: string; pos: { lat: number; lng: number } | null; locMsg: string; locate: () => void; radius: number | null; setRadius: (r: number | null) => void; onBack: () => void; onPick: (id: string) => void }) {
  const ar = useLang() === 'ar'; const [rows, setRows] = useState<Item[]>([]); const [q, setQ] = useState(q0); const [more, setMore] = useState(false); const [busy, setBusy] = useState(true); const [err, setErr] = useState(''); const [onlyDeliver, setOnlyDeliver] = useState(false);
  const [sort, setSort] = useState<'recommended'|'nearby'|'rating'|'visits'|'sales'>('recommended');
  const load = async (off: number, reset: boolean) => { setBusy(true); setErr(''); const { data, error } = await db().rpc('pub_search2', { p_category: cat, p_acts: acts, p_lat: pos?.lat ?? null, p_lng: pos?.lng ?? null, p_q: q.trim() || null, p_limit: PAGE, p_offset: off, p_radius_km: pos ? radius : null, p_sort: sort }); setBusy(false); if (error) return setErr(ar ? 'تعذّر التحميل. اتأكد من الإنترنت.' : 'Could not load businesses. Check your connection.');
    const list = (data as Item[]) || []; list.forEach((item) => PUB_CARD_CACHE.set(item.id, item)); setRows((r) => (reset ? list : [...r, ...list])); setMore(list.length === PAGE); };
  useEffect(() => { const id = setTimeout(() => load(0, true), 250); return () => clearTimeout(id); }, [cat, acts?.join(','), pos?.lat, pos?.lng, q, radius, sort]);
  const shown = onlyDeliver ? rows.filter((r) => r.delivers) : rows;
  return (<Shell title={title} onBack={onBack}>
    <input placeholder={ar ? "ابحث بالاسم" : "Search by name"} value={q} onChange={(e) => setQ(e.target.value)} />
    <div className="row"><label><input type="checkbox" checked={onlyDeliver} onChange={(e) => setOnlyDeliver(e.target.checked)} /> {ar ? "فيه توصيل للمنزل بس" : "Home delivery only"}</label>{!pos && <button type="button" onClick={locate}>{ar ? "رتّب بالأقرب ليّ" : "Sort by distance"}</button>}</div><div className="row rad"><small>{ar ? "ترتيب الأنشطة:" : "Sort by:"}</small>{([{k:'recommended',ar:'الأنسب ليك',en:'Best match'},{k:'nearby',ar:'الأقرب',en:'Nearest'},{k:'rating',ar:'الأعلى تقييماً',en:'Top rated'},{k:'visits',ar:'الأكثر زيارة',en:'Most visited'},{k:'sales',ar:'الأكثر مبيعاً',en:'Best selling'}] as const).map(x=><button key={x.k} type="button" className={sort===x.k?'on':''} onClick={()=>setSort(x.k)}>{ar ? x.ar : x.en}</button>)}</div>
    {pos ? <RadiusBar radius={radius} setRadius={setRadius} /> : null}{locMsg && <small>{locMsg}</small>}{err && <div className="msg">{err}</div>}
    {busy && !rows.length ? <div className="skel"><i /><i /><i /></div> : shown.length ? shown.map((r) => {
      const gallery = Array.isArray(r.gallery_urls) ? r.gallery_urls : [];
      const images = [...new Set([r.cover_url, ...gallery].filter((x): x is string => !!x))].slice(0, 3);
      return (<article key={r.id} className="shopc" style={{ ['--tone' as any]: tone || '#2b5ea7' }}>
        <div className="shopc-visual" aria-label={r.name}>
          {images.length ? images.map((src, i) => <img key={src} className={'shopc-photo ' + (images.length > 1 ? 'cycle' : 'solo')} style={images.length > 1 ? { animationDelay: '-' + (i * 18 / images.length) + 's' } : undefined} src={src} alt="" loading="lazy" />) : <div className="shopc-placeholder"><GI k="store" size={42} duo /><span className="shopc-placeholder-label">{ar ? "لا توجد صور مضافة للنشاط" : "No business photos yet"}</span></div>}
          <div className="shopc-shade" />
          {r.logo_url && <span className="shopc-brand"><img src={r.logo_url} alt="" loading="lazy" /></span>}
          {r.recommendation_score != null && sort === 'recommended' && <span className="shopc-feature">✦ {ar ? 'اختيار مناسب ليك' : 'Recommended for you'}</span>}
          <div className="shopc-visual-title"><b>{r.name}</b><small>{r.subcategory || (ar ? 'نشاط محلي' : 'Local business')}</small></div>
        </div>
        <div className="shopc-body">
          {r.address && <div className="shopc-address"><GI k="pin" size={13} /> <span>{r.address}</span></div>}
          <div className="chips">
            {r.distance_km != null && <em className="distance"><GI k="pin" size={12} /> {fmtKm(r.distance_km)}</em>}
            {sort === 'recommended' && r.recommendation_score != null && <em className="match">✦ {ar ? `ملاءمة ${Math.round(r.recommendation_score)}٪` : `${Math.round(r.recommendation_score)}% match`}</em>}
            {r.rating_count ? <em className="rating">★ {Number(r.rating_average || 0).toFixed(1)} <small>({r.rating_count})</small></em> : <em>{ar ? 'لسه مفيش تقييمات' : 'No reviews yet'}</em>}
            {r.visits_30d ? <em>{r.visits_30d} {ar ? 'زيارة / 30 يوم' : 'visits / 30d'}</em> : null}
            {r.orders_30d ? <em>{r.orders_30d} {ar ? 'طلب آخر 30 يوم' : 'orders / 30d'}</em> : null}
            {r.sold_units_30d ? <em>{Number(r.sold_units_30d).toLocaleString(ar ? 'ar-EG' : 'en-US')} {ar ? 'وحدة مباعة' : 'units sold'}</em> : null}
            {r.delivers && <em className="ok"><GI k="truck" size={12} /> {ar ? 'توصيل' : 'Delivery'}</em>}
            {r.hours && <em>{r.hours}</em>}
          </div>
          <button type="button" className="go" onClick={() => onPick(r.id)}><GI k="store" size={18} /> {ar ? 'ادخل المتجر' : 'Enter store'}<span className="arr"><GI k="chevron" size={16} /></span></button>
        </div>
      </article>);
    }) : !busy && <div className="msg">{pos && radius ? (ar ? 'مفيش أنشطة في المحيط ده. جرّب محيط أكبر.' : 'No businesses in this radius. Try a wider area.') : (ar ? 'مفيش أنشطة هنا لسه.' : 'No businesses found yet.')}</div>}
    {more && <button type="button" disabled={busy} onClick={() => load(rows.length, false)}>{busy ? '…' : (ar ? 'عرض المزيد' : 'Show more')}</button>}
  </Shell>);
}
function Detail({ id, onBack, onOrder, pos, initialBranchId }: { id: string; onBack: () => void; onOrder: (code: string) => void; pos: { lat: number; lng: number } | null; initialBranchId?: string }) {
  const [p, setP] = useState<Prof | null | undefined>(undefined); const [prods, setProds] = useState<SProd[]>([]); const [svcs, setSvcs] = useState<SSvc[]>([]); const [more, setMore] = useState(false); const [busy, setBusy] = useState(false); const [detailError, setDetailError] = useState('');
  const loadP = async (off: number) => {
    setBusy(true);
    const { data, error } = await db().rpc('pub_catalog', { p_id: id, p_limit: 30, p_offset: off });
    setBusy(false);
    if (error) { setDetailError('تعذر تحميل منتجات النشاط. حاول تحديث الصفحة.'); return; }
    const d = (data as SProd[]) || [];
    setProds((x) => (off ? [...x, ...d] : d)); setMore(d.length === 30);
  };
  useEffect(() => {
    let active = true;
    setP(undefined); setProds([]); setSvcs([]); setDetailError(''); setBusy(true);
    // These public RPCs are independent. Fetch profile, products and services together
    // so the storefront does not wait for the profile round-trip before requesting its catalog.
    Promise.all([
      db().rpc('pub_profile', { p_id: id }),
      db().rpc('pub_catalog', { p_id: id, p_limit: 30, p_offset: 0 }),
      db().rpc('pub_services', { p_id: id }),
    ]).then(([profileResult, catalogResult, servicesResult]) => {
      if (!active) return;
      if (profileResult.error || !profileResult.data) {
        setP(null);
        setDetailError('النشاط غير متاح حالياً أو تعذر تحميل بياناته.');
        return;
      }
      const profile = profileResult.data as Prof;
      setP(profile);
      setSvcs((servicesResult.data as SSvc[]) || []);
      const catalog = profile.show_catalog && !catalogResult.error ? (catalogResult.data as SProd[]) || [] : [];
      setProds(catalog); setMore(catalog.length === 30);
      if (profile.show_catalog && catalogResult.error) setDetailError('تعذر تحميل منتجات النشاط. حاول تحديث الصفحة.');
    }).catch(() => {
      if (active) { setP(null); setDetailError('تعذر الاتصال ببيانات النشاط. تحقق من الإنترنت وحاول مرة أخرى.'); }
    }).finally(() => { if (active) setBusy(false); });
    return () => { active = false; };
  }, [id]);
  if (p === undefined) {
    const card = PUB_CARD_CACHE.get(id);
    return <Shell title={card?.name || 'جاري فتح المتجر…'} onBack={onBack}>
      <div className="sf-quick-hero">
        {card?.cover_url && <img src={card.cover_url} alt="" fetchPriority="high" loading="eager" decoding="async" />}
        <div className="sf-quick-shade" />
        <div className="sf-quick-brand">{card?.logo_url && <img src={card.logo_url} alt="" />}<b>{card?.name || 'جاري تجهيز صفحة المتجر'}</b></div>
      </div>
      <div className="sf-quick-frame"><i /><i /><i /><div className="skel"><i /><i /></div></div>
    </Shell>;
  }
  if (!p) return <Shell title="مش متاح" onBack={onBack}><div className="msg">النشاط ده مش متاح دلوقتي.</div></Shell>;
  const cfg = normalizeStore(p.store, p.activities || []);
  return (<Shell title={p.name} onBack={onBack}>{detailError && <div className="msg">{detailError}</div>}
    <Suspense fallback={<div className="sf-quick-hero">{p.cover_url && <img src={p.cover_url} alt="" fetchPriority="high" loading="eager" decoding="async" />}<div className="sf-quick-shade" /><div className="sf-quick-brand">{p.logo_url && <img src={p.logo_url} alt="" />}<b>{p.name}</b></div></div>}>
      <StoreFront d={{ ...p, id: p.id, description: p.description, show_catalog: p.show_catalog, activities: p.activities || [] }} cfg={cfg} prods={prods} svcs={svcs} more={more} busy={busy} onMore={() => loadP(prods.length)} onOrder={onOrder} pos={pos} initialBranchId={initialBranchId} />
    </Suspense>
  </Shell>);
}
