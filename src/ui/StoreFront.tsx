import { lazy, Suspense, useEffect, useMemo, useRef, useState } from 'react';
import { TEMPLATES, CTA_LABEL, SECTION_LABEL, fmt, bookingForm, nightsBetween, type StoreConfig, type SectionKey, type BookForm } from '../core';
import { db } from './cloud';
const MapView = lazy(() => import('./MapView'));
const CameraScanner = lazy(() => import('./CameraScanner'));
export interface StoreData { id?: string; name: string; code: string | null; description: string | null; logo_url: string | null; cover_url: string | null; phone: string | null; whatsapp: string | null; address: string | null; lat: number | null; lng: number | null; hours: string | null; delivers: boolean; show_catalog: boolean; category: string; activities?: string[] }
export interface SProd { id: string; name: string; price: number; category: string | null; unit: string; image_url?: string | null; available_qty?: number; is_available?: boolean }
interface StoreBranch { id: string; name: string; store_name: string; address: string | null; description?:string|null; logo_url?:string|null; cover_url?:string|null; phone?:string|null; whatsapp?:string|null; lat?:number|null; lng?:number|null; hours?:string|null; delivery_enabled: boolean; pickup_enabled: boolean; delivery_fee: number; minimum_order: number }
export interface SSvc { id: string; name: string; price: number; duration_min: number }
const digits = (s?: string | null) => (s || '').replace(/\D/g, '');
const safeImg = (u?: string | null) => (u && /^https:\/\//i.test(u) ? u : '');
const ERR: Record<string, string> = { bad_name: 'اكتب اسمك (حرفين على الأقل)', bad_phone: 'رقم التليفون غير صحيح', bad_time: 'اختار ميعاد صحيح في المستقبل', too_many: 'عندك طلبات كتير النهاردة. هنتواصل معاك قريب.', busy: 'النشاط عليه طلبات كتير دلوقتي. جرّب بعد شوية أو كلّمهم تليفون.', unavailable: 'النشاط مش بيستقبل طلبات دلوقتي', need_date: 'اختار تاريخ الوصول والمغادرة' };
const localInput = (d: Date) => new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 16);
interface Props { d: StoreData; cfg: StoreConfig; prods: SProd[]; svcs: SSvc[]; more?: boolean; busy?: boolean; onMore?: () => void; onOrder?: (code: string) => void; pos?: { lat: number; lng: number } | null; preview?: boolean; initialBranchId?: string }
/** المتجر العام: بيتغيّر شكله حسب القالب اللي صاحب النشاط اختاره (متجري ← الإعدادات). نفس المكوّن بيتستخدم للمعاينة الحية. */
export default function StoreFront({ d, cfg, prods, svcs, more, busy, onMore, onOrder, pos, preview, initialBranchId }: Props) {
  const [q, setQ] = useState(''); const [cat, setCat] = useState(''); const [pickd, setPickd] = useState<Record<string, boolean>>({}); const [book, setBook] = useState<SSvc | 'any' | null>(null);
  const [cart, setCart] = useState<Record<string,number>>({});
  const [checkout, setCheckout] = useState(false);
  const [customerToken, setCustomerToken] = useState(() => d.id ? lsGet('sahla-store-customer-' + d.id) : '');
  const [orderTrack, setOrderTrack] = useState(() => d.id ? lsGet('sahla-store-track-' + d.id) : '');
  const [customerName, setCustomerName] = useState('');
  const [customerPhone, setCustomerPhone] = useState('');
  const [oauthUser,setOauthUser]=useState<any>(null); const [oauthBusy,setOauthBusy]=useState(false);
  const [fulfillment, setFulfillment] = useState<'delivery'|'pickup'>(d.delivers ? 'delivery' : 'pickup');
  const [checkoutPayment, setCheckoutPayment] = useState<'cod'|'kashier'|'paymob'>('cod');
  const [branches, setBranches] = useState<StoreBranch[]>([]);
  const [branchesReady, setBranchesReady] = useState(false);
  const [selectedBranchId, setSelectedBranchId] = useState(initialBranchId || '');
  const [branchCatalog, setBranchCatalog] = useState<SProd[] | null>(null);
  const [branchCatalogId, setBranchCatalogId] = useState('');
  const [deliveryAddress, setDeliveryAddress] = useState('');
  const [orderInfo, setOrderInfo] = useState<any>(null);
  const [orderMsg, setOrderMsg] = useState('');
  const [orderBusy, setOrderBusy] = useState(false);
  const orderRequest=useRef<{signature:string;key:string}|null>(null); const orderInFlight=useRef(false);
  const [scan, setScan] = useState(false);
  const [qrToken, setQrToken] = useState('');
  const [confirmSession, setConfirmSession] = useState('');
  const [scannedAt, setScannedAt] = useState(0);
  const [now, setNow] = useState(Date.now());
  const [reviewRating, setReviewRating] = useState(5);
  const [reviewText, setReviewText] = useState('');
  const [reviewMsg, setReviewMsg] = useState('');
  const [returnReason, setReturnReason] = useState('');
  const [returnQtys, setReturnQtys] = useState<Record<string, number>>({});
  const [paymentMethods, setPaymentMethods] = useState<any>(null);
  const [payBusy, setPayBusy] = useState(false);
  const [transferMethod, setTransferMethod] = useState<'instapay'|'wallet'>('instapay');
  const [transferReference, setTransferReference] = useState('');
  const [transferBusy, setTransferBusy] = useState(false);
  const selectedBranch = branches.find((b) => b.id === selectedBranchId) || null;
  const branchName=selectedBranch?.store_name||d.name; const branchDescription=selectedBranch?.description??d.description; const branchLogo=selectedBranch?.logo_url??d.logo_url; const branchCover=selectedBranch?.cover_url??d.cover_url; const branchPhone=selectedBranch?.phone??d.phone; const branchWhatsapp=selectedBranch?.whatsapp??d.whatsapp; const branchAddress=selectedBranch?.address??d.address; const branchLat=selectedBranch?.lat??d.lat; const branchLng=selectedBranch?.lng??d.lng; const branchHours=selectedBranch?.hours??d.hours; const tpl = TEMPLATES.find((t) => t.key === cfg.template)!; const wa = digits(branchWhatsapp) || digits(branchPhone); const tel = digits(branchPhone) || digits(branchWhatsapp);
  // Public branch prices and stock must never fall back to the tenant-wide catalog while branches load.
  const branchCatalogPending = !preview && (!branchesReady || (!!selectedBranchId && branchCatalogId !== selectedBranchId));
  const needsBranchChoice = !preview && branchesReady && branches.length > 1 && !selectedBranchId;
  const activeProds = branchCatalogPending || needsBranchChoice ? [] : branchCatalogId === selectedBranchId && branchCatalog ? branchCatalog : prods;
  const branchLocked = !!initialBranchId;
  const cats = useMemo(() => [...new Set(activeProds.map((p) => p.category).filter(Boolean) as string[])], [activeProds]);
  const shown = activeProds.filter((p) => (!cat || p.category === cat) && (!q.trim() || p.name.includes(q.trim())));
  useEffect(() => { if (!preview && d.id && selectedBranchId && branchCatalogId===selectedBranchId) shown.forEach((p) => trackEvent('product_view', p.id)); }, [d.id, preview, selectedBranchId, branchCatalogId, shown.map((p) => p.id).join('|')]);
  const msg = (t: string) => `https://wa.me/${wa}?text=${encodeURIComponent(t)}`;
  const dir = branchLat != null && branchLng != null ? `https://www.google.com/maps/dir/?api=1${pos ? `&origin=${pos.lat},${pos.lng}` : ''}&destination=${branchLat},${branchLng}` : null;
  const quoteItems = prods.filter((p) => pickd[p.id]);
  const form = useMemo(() => bookingForm(d.activities || []), [d.activities]);
  const [resume, setResume] = useState(() => (d.id ? lsGet(bkKey(d.id)) : ''));
  const [ratingSummary, setRatingSummary] = useState<{ average: number; count: number } | null>(null);
  const [publicReviews, setPublicReviews] = useState<Array<{ rating: number; body: string | null; owner_reply: string | null; created_at: string; verified_purchase: boolean }>>([]);
  const visitorKeys = useMemo(() => {
    const make = () => typeof crypto !== 'undefined' && 'randomUUID' in crypto ? crypto.randomUUID() : String(Date.now()) + '-' + Math.random().toString(36).slice(2) + '-' + Math.random().toString(36).slice(2);
    const get = (key: string) => { try { let v = localStorage.getItem(key); if (!v) { v = make(); localStorage.setItem(key,v); } return v; } catch { return make(); } };
    return { visitor: get('sahla-store-visitor'), session: make() };
  }, [d.id]);
  const trackEvent = (event_type: string, product_ref?: string) => {
    if (preview || !d.id) return;
    const params = new URLSearchParams(location.search); const source = params.get('utm_source') || undefined; const campaign = params.get('utm_campaign') || undefined;
    let referrer_host = ''; try { referrer_host = document.referrer ? new URL(document.referrer).hostname : ''; } catch { /* ignore */ }
    const width = window.innerWidth; const device_type = width < 600 ? 'mobile' : width < 1024 ? 'tablet' : 'desktop';
    void db().rpc('store_track_event', { p_tenant_id: d.id, p_event_type: event_type, p_visitor_key: visitorKeys.visitor, p_session_key: visitorKeys.session, p_product_ref: product_ref || null, p_source: source || null, p_referrer_host: referrer_host || null, p_device_type: device_type, p_campaign: campaign || null, p_branch_id: selectedBranchId || null });
  };
  useEffect(() => { if (preview || !d.id || !selectedBranchId) return; trackEvent('store_view'); Promise.all([db().rpc('pub_store_rating', { p_tenant_id: d.id, p_branch_id: selectedBranchId }), db().rpc('pub_store_reviews', { p_tenant_id: d.id, p_limit: 6, p_branch_id: selectedBranchId })]).then(([rating, reviews]) => { if (rating.data) setRatingSummary(rating.data as any); setPublicReviews((reviews.data || []) as any); }); }, [d.id, preview, selectedBranchId]);
  useEffect(() => { if (!d.id) return; orderRequest.current=null; orderInFlight.current=false; setCustomerToken(lsGet('sahla-store-customer-' + d.id)); setOrderTrack(lsGet('sahla-store-track-' + d.id)); setOrderInfo(null); setCart({}); setFulfillment(d.delivers ? 'delivery' : 'pickup'); setCheckoutPayment('cod'); }, [d.id]);
  useEffect(()=>{if(!d.id||preview){setOauthUser(null);return;}let live=true;const sync=(user:any)=>{if(!live)return;const provider=String(user?.app_metadata?.provider||'').toLowerCase();setOauthUser(user&&['google','apple'].includes(provider)?user:null);if(user){const nm=user.user_metadata?.full_name||user.user_metadata?.name||user.user_metadata?.preferred_username;if(nm)setCustomerName((old)=>old||String(nm).slice(0,80));}};db().auth.getSession().then(({data})=>sync(data.session?.user||null));const {data:{subscription}}=db().auth.onAuthStateChange((_event,session)=>sync(session?.user||null));return()=>{live=false;subscription.unsubscribe();};},[d.id,preview]);
  useEffect(() => { if (!d.id || preview) { setBranches([]); setBranchesReady(true); return; } let active=true; setBranchesReady(false); db().rpc('store_public_branches',{p_tenant_id:d.id}).then(({data,error})=>{ if(!active)return; const list=(error?[]:(data||[])) as StoreBranch[]; setBranches(list); const requested=initialBranchId || new URLSearchParams(location.search).get('branch') || ''; const valid=requested && list.some(b=>b.id===requested) ? requested : list.length===1 ? list[0].id : ''; setSelectedBranchId(valid); setBranchesReady(true); }); return ()=>{active=false;}; },[d.id,preview,initialBranchId]);
  useEffect(() => { if (!d.id || !selectedBranchId || preview) { setBranchCatalog(null); setBranchCatalogId(''); return; } let active=true; setBranchCatalog(null); setBranchCatalogId(''); db().rpc('store_public_branch_catalog',{p_tenant_id:d.id,p_branch_id:selectedBranchId}).then(({data,error})=>{if(!active)return; if(error){setOrderMsg(error.message);setBranchCatalog([]);}else setBranchCatalog((data||[]) as SProd[]);setBranchCatalogId(selectedBranchId);}); return ()=>{active=false;}; },[d.id,selectedBranchId,preview]);
  useEffect(() => { if(selectedBranch){setCart({});setFulfillment(selectedBranch.delivery_enabled?'delivery':'pickup');setDeliveryAddress('');setOrderMsg('');} },[selectedBranchId]);
  useEffect(() => { if (!d.id) { setPaymentMethods(null); return; } let active=true; db().rpc('get_store_public_payment_methods',{p_store_id:d.id}).then(({data,error})=>{if(active)setPaymentMethods(error?null:data);}); return ()=>{active=false;}; },[d.id]);
  useEffect(() => { if(paymentMethods && !paymentMethods.instapay_address && paymentMethods.mobile_wallet_number) setTransferMethod('wallet'); else if(paymentMethods?.instapay_address) setTransferMethod('instapay'); },[paymentMethods]);
  useEffect(() => { if (!orderTrack) { setOrderInfo(null); return; } let on = true; const load = async () => { const { data, error } = await db().rpc('store_track_order', { p_track: orderTrack }); if (!on) return; if (!error && data) setOrderInfo(data); }; load(); const i = setInterval(load,5000); return () => { on=false; clearInterval(i); }; }, [orderTrack]);
  useEffect(() => { if (!scannedAt) return; const i=setInterval(()=>setNow(Date.now()),200); return ()=>clearInterval(i); },[scannedAt]);
  const cta = () => {
    if (preview) return <span className="sf-cta">{CTA_LABEL[cfg.cta]}</span>;
    if (cfg.cta === 'order' && cfg.template === 'resto' && d.code && onOrder) return <button type="button" className="sf-cta" onClick={() => onOrder(d.code!)}>{CTA_LABEL.order}</button>;
    if (cfg.cta === 'order' && cfg.template !== 'resto') return <button type="button" className="sf-cta" onClick={() => { trackEvent('checkout_started'); setCheckout(true); }}>{CTA_LABEL.order}</button>;
    if (cfg.cta === 'book') return <button type="button" className="sf-cta" onClick={() => setBook('any')}>{CTA_LABEL.book}</button>;
    if (cfg.cta === 'call' && tel) return <a className="sf-cta" href={`tel:${tel}`}>{CTA_LABEL.call}</a>;
    if (wa) return <a className="sf-cta" href={msg(cfg.cta === 'quote' ? `السلام عليكم، عايز عرض سعر من ${branchName}` : `السلام عليكم، عايز أستفسر من ${branchName}`)} target="_blank" rel="noreferrer">{cfg.cta === 'quote' ? CTA_LABEL.quote : CTA_LABEL.whatsapp}</a>;
    return null;
  };
  const price = (n: number) => (n > 0 ? fmt(n) : 'حسب المعاينة');
  const cartLines = activeProds.filter(p => (cart[p.id]||0)>0);
  const cartCount = cartLines.reduce((n,p)=>n+(cart[p.id]||0),0);
  const cartTotal = cartLines.reduce((n,p)=>n+p.price*(cart[p.id]||0),0);
  const startCustomerOAuth=async(provider:'google'|'apple')=>{setOauthBusy(true);setOrderMsg('');try{const {error}=await db().auth.signInWithOAuth({provider,options:{redirectTo:location.href,queryParams:provider==='google'?{prompt:'select_account'}:undefined}});if(error)throw error;}catch(error:any){setOauthBusy(false);setOrderMsg(error?.message||'تعذر بدء تسجيل الدخول. حاول مرة أخرى.');}};
  const printStoreInvoice=()=>{document.body.classList.add('print-sf-order');const done=()=>document.body.classList.remove('print-sf-order');window.addEventListener('afterprint',done,{once:true});window.print();};
  const saveCustomerProfile=async()=>{if(!oauthUser)return setOrderMsg('سجّل الدخول باستخدام Google أو Apple أولاً.');const phone=customerPhone.replace(/\D/g,'');if(phone.length<8||phone.length>16)return setOrderMsg('اكتب رقم موبايل صحيحاً لحفظ ملفك.');setOauthBusy(true);const {data,error}=await db().rpc('store_customer_oauth_auth',{p_tenant_id:d.id,p_phone:customerPhone,p_name:customerName||null});setOauthBusy(false);if(error)return setOrderMsg(error.message);const token=(data as any)?.token;if(token){setCustomerToken(token);lsSet('sahla-store-customer-'+d.id,token);setOrderMsg('تم حفظ ملفك الشخصي وربطه بحسابك.');}};
  const placeStoreOrder = async () => {
    if(orderInFlight.current)return;
    if (!d.id || !selectedBranchId || !cartLines.length) { setOrderMsg('اختار الفرع الذي تريد الشراء منه أولاً.'); return; }
    if (!oauthUser) { setOrderMsg('سجّل دخولك أولاً باستخدام Google أو Apple لإتمام الشراء.'); return; }
    if (customerPhone.replace(/\D/g,'').length<8 || customerPhone.replace(/\D/g,'').length>16) { setOrderMsg('اكتب رقم موبايل صحيحاً.'); return; }
    if (fulfillment==='delivery' && (!selectedBranch?.delivery_enabled || deliveryAddress.trim().length<6)) { setOrderMsg('التوصيل غير متاح من الفرع المختار أو العنوان غير مكتمل.'); return; }
    if (fulfillment==='pickup' && !selectedBranch?.pickup_enabled) { setOrderMsg('الاستلام من الفرع المختار غير متاح حالياً.'); return; }
    if (selectedBranch && cartTotal < selectedBranch.minimum_order) { setOrderMsg('الحد الأدنى للطلب من هذا الفرع هو '+fmt(selectedBranch.minimum_order)+'.'); return; }
    if (cartLines.some(p=>p.is_available===false || (p.available_qty!==undefined && (cart[p.id]||0)>p.available_qty))) { setOrderMsg('راجع الكميات؛ بعض الأصناف غير متاحة أو الكمية المطلوبة أكبر من رصيد الفرع.'); return; }
    if (checkoutPayment !== 'cod' && (!paymentMethods?.is_prepaid_enabled || !paymentMethods?.[checkoutPayment])) { setOrderMsg('الدفع بالبطاقة غير مفعّل لهذا النشاط حالياً.'); return; }
    const signature=JSON.stringify({tenant:d.id,branch:selectedBranchId,fulfillment,address:fulfillment==='delivery'?deliveryAddress.trim():'',phone:customerPhone.replace(/\D/g,''),payment:checkoutPayment,items:cartLines.map(p=>[p.id,cart[p.id]||0])});
    const requestKey=orderRequest.current?.signature===signature?orderRequest.current.key:crypto.randomUUID();
    orderRequest.current={signature,key:requestKey};
    orderInFlight.current=true; setOrderBusy(true); setOrderMsg('');
    try {
      const auth = await db().rpc('store_customer_oauth_auth',{p_tenant_id:d.id,p_phone:customerPhone,p_name:customerName||null});
      if (auth.error) throw auth.error;
      const token=(auth.data as any).token as string; setCustomerToken(token); lsSet('sahla-store-customer-'+d.id,token);
      const placed=await db().rpc('store_place_order_idempotent',{p_tenant_id:d.id,p_customer:token,p_fulfillment:fulfillment,p_address:fulfillment==='delivery'?deliveryAddress:null,p_notes:null,p_items:cartLines.map(p=>({id:p.id,qty:cart[p.id]})),p_branch_id:selectedBranchId,p_request_key:requestKey});
      if (placed.error) throw placed.error;
      const track=(placed.data as any).track as string;
      orderRequest.current=null;
      setOrderTrack(track); lsSet('sahla-store-track-'+d.id,track); setCart({}); setCheckout(false); setOrderMsg('تم استلام طلبك. تابع حالة الطلب من نفس الصفحة.'); setCheckoutPayment('cod');
      if (checkoutPayment !== 'cod') {
        const returnUrl = location.origin + location.pathname + location.search;
        const {data,error}=await db().functions.invoke('create-store-checkout',{body:{track,gateway:checkoutPayment,return_url:returnUrl}});
        if(error || !(data as any)?.url) { setOrderMsg((data as any)?.error || error?.message || 'تعذّر فتح بوابة الدفع. يمكنك متابعة الطلب أو الدفع عند الاستلام.'); return; }
        window.location.href=(data as any).url;
      }
    } catch(e:any) { setOrderMsg(e?.message||'تعذّر إنشاء الطلب.'); }
    finally { orderInFlight.current=false; setOrderBusy(false); }
  };
  const payStoreOrder = async (gateway:'kashier'|'paymob') => { if(!orderTrack||payBusy)return;setPayBusy(true);setOrderMsg('');const {data,error}=await db().functions.invoke('create-store-checkout',{body:{track:orderTrack,gateway,return_url:location.origin+location.pathname+location.search}});setPayBusy(false);if(error||!(data as any)?.url){setOrderMsg((data as any)?.error||error?.message||'تعذّر فتح بوابة الدفع. راجع إعدادات الدفع أو تواصل مع النشاط.');return;}window.location.href=(data as any).url; };
  const submitManualTransferProof = async () => { if(!orderTrack||!customerToken||transferBusy)return; if(transferReference.trim().length<4){setOrderMsg('اكتب رقم مرجع التحويل الصحيح.');return;}setTransferBusy(true);setOrderMsg('');const {error}=await db().rpc('store_submit_payment_proof',{p_track:orderTrack,p_customer:customerToken,p_method:transferMethod,p_reference:transferReference.trim()});setTransferBusy(false);if(error){setOrderMsg(error.message);return;}setTransferReference('');setOrderMsg('تم إرسال مرجع التحويل. سيُعتمد الدفع بعد مراجعة النشاط للعملية في حسابه.');const fresh=await db().rpc('store_track_order',{p_track:orderTrack});if(fresh.data)setOrderInfo(fresh.data); };
  const onStoreQr = async (value:string) => { const token=value.trim(); if(!/^[a-f0-9]{32}$/i.test(token)){setOrderMsg('رمز QR غير صالح.');return;} const {data,error}=await db().rpc('store_start_delivery_confirmation',{p_track:orderTrack,p_customer:customerToken,p_qr_token:token}); if(error){setOrderMsg(error.message);return;} setQrToken(token);setConfirmSession((data as any).session_id);setScannedAt(Date.now());setNow(Date.now());setScan(false);setOrderMsg('تمت قراءة رمز المندوب. راجع بيانات الطلب قبل التأكيد.'); };
  const confirmStoreDelivery = async () => { if(!customerToken||!orderTrack||!qrToken||now<scannedAt+5000||orderBusy)return;setOrderBusy(true);const {data,error}=await db().rpc('store_confirm_delivery',{p_track:orderTrack,p_customer:customerToken,p_session_id:confirmSession});setOrderBusy(false);if(error){setOrderMsg(error.message);return;}setQrToken('');setConfirmSession('');setScannedAt(0);setOrderMsg((data as any)?.settlement_status==='release_requested'?'تم تأكيد الاستلام وتسجيل طلب تحرير المستحقات.':'تم تأكيد استلام الطلب.');const r=await db().rpc('store_track_order',{p_track:orderTrack});if(r.data)setOrderInfo(r.data); };
  const submitStoreReview = async () => { if(!customerToken||!orderTrack)return;const {error}=await db().rpc('store_submit_review',{p_track:orderTrack,p_customer:customerToken,p_rating:reviewRating,p_body:reviewText});setReviewMsg(error?error.message:'وصل تقييمك وهو الآن قيد المراجعة. شكراً لك.'); };
  const submitStoreReturn = async () => { if(!customerToken||!orderTrack||orderBusy)return; const items=(orderInfo?.items||[]).filter((it:any)=>(returnQtys[it.id]||0)>0).map((it:any)=>({id:it.id,qty:returnQtys[it.id]})); if(!items.length){setOrderMsg('حدد صنفاً وكمية للإرجاع أولاً.');return;} if(returnReason.trim().length<5){setOrderMsg('اكتب سبب الإرجاع (5 أحرف على الأقل).');return;} setOrderBusy(true);setOrderMsg('');const {error}=await db().rpc('store_request_return',{p_track:orderTrack,p_customer:customerToken,p_reason:returnReason.trim(),p_items:items});setOrderBusy(false);if(error){setOrderMsg(error.message);return;}setReturnReason('');setReturnQtys({});setOrderMsg('تم إرسال طلب الإرجاع للنشاط. سيظهر تحديثه هنا بعد المراجعة.');const fresh=await db().rpc('store_track_order',{p_track:orderTrack});if(fresh.data)setOrderInfo(fresh.data); };
  const Prod = (p: SProd) => {
    const img = safeImg(p.image_url); const isCat = cfg.template === 'catalog' && !preview;
    return (<div key={p.id} className={`sf-pc${isCat && pickd[p.id] ? ' sel' : ''}`}><div className="sf-pimg">{img ? <img src={img} alt={p.name} loading="lazy" decoding="async" /> : <span className="sf-ph">{p.name.slice(0, 1)}</span>}{isCat && <label className="sf-chk"><input type="checkbox" aria-label="ضيف لطلب عرض السعر" checked={!!pickd[p.id]} onChange={(e) => setPickd({ ...pickd, [p.id]: e.target.checked })} /></label>}</div>
      <b>{p.name}</b>{p.category && <small className="sf-pcat">{p.category}</small>}
      <span className="sf-prc"><em>{fmt(p.price)}</em><small>/ {p.unit}</small></span>{p.available_qty!==undefined&&<small>{p.available_qty>0?'المتاح في الفرع: '+p.available_qty:'غير متوفر حالياً'}</small>}
      {!preview && cfg.template === 'resto' && d.code && onOrder && <button type="button" className="sf-add" onClick={() => onOrder(d.code!)}>اطلب</button>}
      {!preview && cfg.template === 'pharma' && wa && <a className="sf-add" href={msg(`السلام عليكم، هل ${p.name} متوفر؟`)} target="_blank" rel="noreferrer">اسأل عن التوفر</a>}
      {!preview && cfg.template !== 'resto' && <button type="button" className="sf-add" disabled={!selectedBranchId || branchCatalogId!==selectedBranchId || p.is_available===false || (p.available_qty!==undefined && p.available_qty<=0)} onClick={() => { setCart(v => ({ ...v, [p.id]: Math.min(p.available_qty ?? 99,(v[p.id]||0)+1) })); trackEvent('add_to_cart',p.id); }}>{branchCatalogId!==selectedBranchId?'جاري تحميل رصيد الفرع…':p.is_available===false || (p.available_qty!==undefined && p.available_qty<=0) ? 'غير متاح في هذا الفرع' : 'أضف للسلة'}</button>}{!preview && wa && cfg.template === 'pharma' && <a className="sf-add" href={msg(`السلام عليكم، هل ${p.name} متوفر؟`)} onClick={() => trackEvent('contact_click',p.id)} target="_blank" rel="noreferrer">استفسار</a>}</div>);
  };
  const block = (s: SectionKey) => {
    if (!cfg.sections[s]) return null;
    switch (s) {
      case 'offer': return cfg.announcement ? <div key={s} className="sf-offer">{cfg.announcement}</div> : null;
      case 'about': return branchDescription ? <section key={s} className="sf-sec"><h4>{SECTION_LABEL.about}</h4><p>{branchDescription}</p></section> : null;
      case 'products': return d.show_catalog ? (<section key={s} className="sf-sec"><h4>{SECTION_LABEL.products}</h4>
        {!preview && !branchesReady ? <small>جاري تحميل الفروع…</small> : needsBranchChoice ? <small>اختار الفرع الأول لعرض المنتجات والأسعار المتاحة فيه.</small> : branchCatalogPending ? <small>جاري تحميل منتجات الفرع…</small> : <>
          <input className="sf-search" placeholder={cfg.template === 'pharma' ? 'ابحث عن دواء أو منتج' : 'ابحث بالاسم'} value={q} onChange={(e) => setQ(e.target.value)} />
          {cats.length > 1 && <div className="sf-cats"><button type="button" className={!cat ? 'on' : ''} onClick={() => setCat('')}>الكل</button>{cats.map((c) => <button key={c} type="button" className={cat === c ? 'on' : ''} onClick={() => setCat(c)}>{c}</button>)}</div>}
          {cfg.layout === 'showroom' ? <Showroom list={shown} wa={wa} name={branchName} preview={!!preview} /> : <div className="sf-grid">{shown.map(Prod)}</div>}
          {!shown.length && <small>{busy ? 'جاري التحميل…' : 'مفيش منتجات معروضة لسه.'}</small>}
          {more && onMore && !selectedBranchId && <button type="button" disabled={busy} onClick={onMore}>{busy ? '…' : 'عرض المزيد'}</button>}
        </>}</section>) : null;
      case 'services': return svcs.length || preview ? (<section key={s} className="sf-sec"><h4>{SECTION_LABEL.services}</h4><div className="sf-list">{svcs.map((v) => (<div key={v.id} className="sf-sv"><span className="sf-nm"><b>{v.name}</b>{v.duration_min > 0 && v.duration_min < 1440 && <small>{v.duration_min} دقيقة</small>}</span><span className="sf-pp"><em>{price(v.price)}</em>{!preview && (cfg.cta === 'book' || cfg.template === 'booking') && <button type="button" onClick={() => setBook(v)}>احجز</button>}</span></div>))}{!svcs.length && <small>الخدمات اللي هتضيفها من شاشة الخدمات هتظهر هنا.</small>}</div></section>) : null;
      case 'gallery': return cfg.gallery.length ? <section key={s} className="sf-sec"><h4>{SECTION_LABEL.gallery}</h4><div className="sf-gal">{cfg.gallery.map((u) => <img key={u} src={u} alt="" loading="lazy" />)}</div></section> : null;
      case 'hours': return branchHours ? <section key={s} className="sf-sec"><h4>{SECTION_LABEL.hours}</h4><p>{branchHours}</p></section> : null;
      case 'contact': return (branchPhone || branchWhatsapp) ? <section key={s} className="sf-sec"><h4>{SECTION_LABEL.contact}</h4><div className="row">{tel && <a className="btnlink" href={preview ? undefined : `tel:${tel}`}>اتصال</a>}{wa && <a className="btnlink" href={preview ? undefined : msg(`السلام عليكم من دليل نوديفا: ${branchName}`)} target="_blank" rel="noreferrer">واتساب</a>}</div><small dir="ltr">{branchPhone}</small></section> : null;
      case 'map': return branchLat != null && branchLng != null ? <section key={s} className="sf-sec"><h4>{SECTION_LABEL.map}</h4>{branchAddress && <p>{branchAddress}</p>}{!preview && <Suspense fallback={<div className="sf-map-loading">جاري تحميل الخريطة…</div>}><MapView pins={[{ id: 'x', lat: branchLat, lng: branchLng, label: branchName, color: cfg.accent }]} height={180} /></Suspense>}{dir && !preview && <a className="btnlink" href={dir} target="_blank" rel="noreferrer">الاتجاهات</a>}</section> : null;
    }
  };
  const cover = safeImg(branchCover); const logo = safeImg(branchLogo);
  return (<div className={`sf sf-${cfg.template}`} style={{ ['--ac' as any]: cfg.accent }}>
    <header className="sf-hero"><div className="sf-hero-media">{cover && <img src={cover} alt="" fetchPriority="high" loading="eager" decoding="async" />}</div><div className="sf-hero-shade" />
      <div className="sf-id">{logo ? <img src={logo} alt="" className="sf-logo" /> : <span className="sf-logo lg">{branchName.slice(0, 1)}</span>}<div><h2>{branchName}</h2>{cfg.tagline && <p>{cfg.tagline}</p>}{oauthUser&&<small>مرحباً {customerName||oauthUser.user_metadata?.name||oauthUser.email}</small>}</div></div>{orderInfo?.status==="out"&&orderInfo?.fulfillment==="delivery"&&customerToken&&<button type="button" className="sf-cta" onClick={()=>{setOrderMsg("");setScan(true);}}>تأكيد شراء / استلام</button>}
    </header>
    <div className="sf-content-frame">
    {!preview && branches.length>0 && <div className="card" style={{margin:'12px 0',padding:12}}><b>متجر الفرع</b>{branchLocked && selectedBranch ? <p>{selectedBranch.store_name}{selectedBranch.address ? ' · '+selectedBranch.address : ''}</p> : <select aria-label="اختيار الفرع" value={selectedBranchId} onChange={e=>{setSelectedBranchId(e.target.value);const u=new URL(location.href);if(e.target.value)u.searchParams.set('branch',e.target.value);else u.searchParams.delete('branch');history.replaceState(null,'',u.toString());}}><option value="">اختار الفرع للتسوق منه</option>{branches.map(b=><option key={b.id} value={b.id}>{b.store_name}{b.address?' — '+b.address:''}</option>)}</select>}{selectedBranch && <small>{selectedBranch.delivery_enabled?'التوصيل متاح':'لا يوجد توصيل'} · {selectedBranch.pickup_enabled?'الاستلام متاح':'لا يوجد استلام'} · رسوم التوصيل: {fmt(selectedBranch.delivery_fee)}</small>}</div>}
    {!preview && !branches.length && <div className="msg">لا توجد فروع مفعّلة للمتجر حالياً.</div>}
    <div className="sf-cart-bar" style={{display:cartCount>0&&!preview?"flex":"none",alignItems:"center",justifyContent:"space-between",gap:12,padding:12,position:"sticky",bottom:8,zIndex:5,background:"var(--card,#fff)",border:"1px solid var(--line,#ddd)",borderRadius:12}}><b>{cartCount} صنف · {fmt(cartTotal)}</b><button type="button" className="sf-cta" onClick={()=>{trackEvent("checkout_started");setCheckout(true);}}>إتمام الطلب</button></div><div className="sf-badges">{ratingSummary && <span>★ {ratingSummary.average.toFixed(1)} · {ratingSummary.count} تقييم</span>}{d.delivers && <span>توصيل للمنزل</span>}{cfg.badges.map((b) => <span key={b}>{b}</span>)}</div><div className="sf-reviews" style={{ padding: "10px 16px" }}>{publicReviews.map((r, i) => <div key={i} className="card" style={{ marginBottom: 8 }}><b>{r.rating} ★</b>{r.verified_purchase && <small> · تجربة موثّقة</small>}{r.body && <p>{r.body}</p>}{r.owner_reply && <p><b>رد النشاط:</b> {r.owner_reply}</p>}</div>)}</div>
    <div className="sf-actions">{cta()}{dir && !preview && <a className="sf-sec2" href={dir} target="_blank" rel="noreferrer">الاتجاهات</a>}</div>
    {tpl.sections.map(block)}
    {quoteItems.length > 0 && wa && <div className="sf-bar"><b>{quoteItems.length} صنف</b><a className="sf-cta" href={msg(`السلام عليكم، عايز عرض سعر على:\n${quoteItems.map((p) => '- ' + p.name + ' (' + p.unit + ')').join('\n')}`)} target="_blank" rel="noreferrer">ابعت طلب عرض السعر</a></div>}
    </div>
    {checkout && <div className="modal-bg" role="dialog" aria-modal="true"><div className="modal-card" style={{maxWidth:560,maxHeight:"90vh",overflow:"auto"}}><h3>إتمام طلب المتجر</h3>{cartLines.map(p=><div className="row" key={p.id}><span>{p.name}</span><b>{cart[p.id]} × {fmt(p.price)}</b><button type="button" onClick={()=>setCart(v=>{const n={...v};if((n[p.id]||0)<=1)delete n[p.id];else n[p.id]--;return n;})}>−</button><button type="button" onClick={()=>setCart(v=>({...v,[p.id]:Math.min(99,(v[p.id]||0)+1)}))}>+</button></div>)}<b>الإجمالي: {fmt(cartTotal)}</b><div className="row"><button type="button" className={fulfillment==="delivery"?"on":""} disabled={!selectedBranch?.delivery_enabled} onClick={()=>setFulfillment("delivery")}>توصيل للمنزل</button><button type="button" className={fulfillment==="pickup"?"on":""} disabled={!selectedBranch?.pickup_enabled} onClick={()=>setFulfillment("pickup")}>استلام من النشاط</button></div>{fulfillment==="delivery"&&<textarea placeholder="عنوان التوصيل بالتفصيل" value={deliveryAddress} onChange={e=>setDeliveryAddress(e.target.value)} />}<input placeholder="اسم العميل" value={customerName} onChange={e=>setCustomerName(e.target.value)} /><input dir="ltr" inputMode="tel" placeholder="رقم الموبايل" value={customerPhone} onChange={e=>setCustomerPhone(e.target.value)} />{oauthUser ? <div className="card"><div className="row" style={{alignItems:'center'}}>{safeImg(oauthUser.user_metadata?.avatar_url||oauthUser.user_metadata?.picture) ? <img src={safeImg(oauthUser.user_metadata?.avatar_url||oauthUser.user_metadata?.picture)} alt="" style={{width:44,height:44,borderRadius:'50%',objectFit:'cover'}}/> : <span className="sf-logo">{String(customerName||'ز').slice(0,1)}</span>}<div><b>{customerName||oauthUser.user_metadata?.name||'حساب الزائر'}</b><small>{oauthUser.email||''} · {oauthUser.app_metadata?.provider==='apple'?'Apple':'Google'}</small></div><button type="button" onClick={async()=>{await db().auth.signOut();setOauthUser(null);setCustomerToken('');lsDel('sahla-store-customer-'+d.id);}}>تغيير الحساب</button></div><button type="button" disabled={oauthBusy} onClick={saveCustomerProfile}>حفظ الملف الشخصي</button></div> : <div className="card"><b>سجّل الدخول قبل الشراء</b><p>اختر حساب Google أو Apple لحفظ طلباتك وبياناتك وصورة حسابك.</p><div className="row"><button type="button" disabled={oauthBusy} onClick={()=>startCustomerOAuth('google')}>المتابعة باستخدام Google</button><button type="button" disabled={oauthBusy} onClick={()=>startCustomerOAuth('apple')}>المتابعة باستخدام Apple</button></div></div>}<div className="card"><b>طريقة الدفع</b><label><input type="radio" name="store-payment" checked={checkoutPayment==='cod'} onChange={()=>setCheckoutPayment('cod')} /> الدفع عند الاستلام برقم الهاتف</label>{paymentMethods?.is_prepaid_enabled && paymentMethods.kashier && <label><input type="radio" name="store-payment" checked={checkoutPayment==='kashier'} onChange={()=>setCheckoutPayment('kashier')} /> الدفع بالفيزا / البطاقة البنكية — Kashier</label>}{paymentMethods?.is_prepaid_enabled && paymentMethods.paymob && <label><input type="radio" name="store-payment" checked={checkoutPayment==='paymob'} onChange={()=>setCheckoutPayment('paymob')} /> الدفع بالفيزا / البطاقة البنكية — Paymob</label>}{!paymentMethods?.is_prepaid_enabled && <small>الدفع عند الاستلام متاح حالياً. الدفع الإلكتروني المسبق سيظهر بعد ربط مزود ضمان وتسوية معتمد يتيح حجز المبلغ ثم تحويله للبائع بعد تأكيد الاستلام.</small>}</div>{orderMsg&&<div className="msg">{orderMsg}</div>}<div className="row"><button type="button" onClick={()=>setCheckout(false)}>إلغاء</button><button type="button" className="pay" disabled={orderBusy||!selectedBranchId||!cartLines.length} onClick={placeStoreOrder}>{orderBusy?"جاري إنشاء الطلب…":"تأكيد الطلب"}</button></div></div></div>}
  {orderInfo && <div className="card" style={{margin:"12px 0",padding:14}}><div className="row"><b>متابعة طلبك #{orderInfo.order_no}</b><button type="button" onClick={printStoreInvoice}>طباعة فاتورة الطلب</button><span className="chip">{({new:"طلب جديد",preparing:"قيد التجهيز",ready:"جاهز",out:"مع المندوب",delivered:"تم التسليم",cancelled:"ملغي"} as any)[orderInfo.status]||orderInfo.status}</span></div><ul>{(orderInfo.items||[]).map((it:any,i:number)=><li key={i}>{it.qty} × {it.name} — {fmt(it.price*it.qty)}</li>)}</ul><b>الإجمالي: {fmt(orderInfo.total)}</b>{orderInfo.refunded_amount>0&&<><p>إجمالي ما تم استرداده: <b>{fmt(orderInfo.refunded_amount)}</b><small>{orderInfo.pre_delivery_refunds?.length>0?'استرداد كامل قبل التسليم، ويشمل رسوم التوصيل.':'استرداد مرتجعات المنتجات؛ رسوم التوصيل قد لا تكون مشمولة.'}</small></p>{orderInfo.pre_delivery_refunds?.length>0&&<div className="card"><h4>استرداد قبل التسليم</h4>{orderInfo.pre_delivery_refunds.map((r:any,i:number)=><div className="row" key={i}><span>مرجع الاسترداد: <b dir="ltr">{r.refund_reference}</b></span><b>{fmt(r.refund_amount)}</b></div>)}</div>}</>}{orderInfo.payment_status==="refunded"?<p className="ok">تم رد المبلغ بالكامل وإلغاء الطلب.</p>:orderInfo.payment_status==="paid"?<p className="ok">حالة الدفع: مدفوع</p>:orderInfo.status!=="delivered"&&orderInfo.status!=="cancelled"&&orderInfo.payment_method==="manual_transfer"?<div className="msg">تم إرسال مرجع التحويل، والطلب بانتظار مراجعة النشاط قبل اعتماد الدفع.</div>:orderInfo.status!=="delivered"&&orderInfo.status!=="cancelled"&&["kashier","paymob"].includes(orderInfo.payment_method)?<div className="msg">تم إنشاء محاولة دفع لهذا الطلب. إذا لم تكتمل العملية، تواصل مع النشاط لمراجعة المحاولة قبل إعادة الدفع حتى لا يتم خصم المبلغ مرتين.</div>:orderInfo.status!=="delivered"&&orderInfo.status!=="cancelled"&&paymentMethods?.is_prepaid_enabled&&(paymentMethods.paymob||paymentMethods.kashier)&&<div className="card"><h4>الدفع الإلكتروني الآمن</h4><p>الدفع يتم مباشرة لحساب النشاط لدى مزود الدفع، وليس عبر حساب وسيط للمنصة.</p><div className="row">{paymentMethods.kashier&&<button type="button" className="pay" disabled={payBusy} onClick={()=>payStoreOrder('kashier')}>{payBusy?"جاري التحويل…":"ادفع بالبطاقة / المحفظة — Kashier"}</button>}{paymentMethods.paymob&&<button type="button" className="pay" disabled={payBusy} onClick={()=>payStoreOrder('paymob')}>{payBusy?"جاري التحويل…":"ادفع بالبطاقة / المحفظة — Paymob"}</button>}</div></div>}{orderInfo.status!=="delivered"&&orderInfo.status!=="cancelled"&&orderInfo.payment_status!=="paid"&&orderInfo.payment_method!=="manual_transfer"&&paymentMethods?.manual_transfer&&<div className="card"><h4>التحويل المباشر</h4><p>حوّل قيمة الطلب إلى بيانات النشاط، ثم أدخل رقم مرجع العملية. لن يُعتمد الدفع إلا بعد مراجعة النشاط للتحويل في حسابه.</p>{paymentMethods.instapay_address&&<p>InstaPay: <b dir="ltr">{paymentMethods.instapay_address}</b></p>}{paymentMethods.mobile_wallet_number&&<p>المحفظة: <b dir="ltr">{paymentMethods.mobile_wallet_number}</b></p>}<select value={transferMethod} onChange={e=>setTransferMethod(e.target.value as 'instapay'|'wallet')}><option value="instapay" disabled={!paymentMethods.instapay_address}>InstaPay</option><option value="wallet" disabled={!paymentMethods.mobile_wallet_number}>محفظة إلكترونية</option></select><input dir="ltr" placeholder="رقم مرجع التحويل" value={transferReference} onChange={e=>setTransferReference(e.target.value)} /><button type="button" className="pay" disabled={transferBusy} onClick={submitManualTransferProof}>{transferBusy?"جاري الإرسال…":"إرسال مرجع التحويل"}</button></div>}{orderInfo.payment_proofs?.length>0&&<div className="card"><h4>حالة إثبات التحويل</h4>{orderInfo.payment_proofs.map((p:any,i:number)=><div className="row" key={i}><span>{p.method==="instapay"?"InstaPay":"محفظة"} · {p.reference}</span><b>{p.status==="pending"?"قيد المراجعة":p.status==="approved"?"تم الاعتماد":"مرفوض"}</b></div>)}</div>}{orderInfo.invoice_no&&<p>رقم الفاتورة: <b>{orderInfo.invoice_no}</b></p>}{orderInfo.status==="out"&&orderInfo.fulfillment==="delivery"&&customerToken&&<div><p>امسح رمز QR الذي يعرضه المندوب من حسابك لتأكيد الاستلام.</p>{scan?<Suspense fallback={<div className="msg">جاري فتح الكاميرا…</div>}><CameraScanner onCode={onStoreQr} onClose={()=>setScan(false)}/></Suspense>:<button type="button" className="pay" onClick={()=>{setOrderMsg("");setScan(true);}}>مسح QR الفاتورة</button>}{qrToken&&<div className="msg">{now>=scannedAt+5000?"انتهت مهلة المراجعة. يمكنك تأكيد الاستلام.":"يمكنك التأكيد بعد "+Math.ceil((scannedAt+5000-now)/1000)+" ثوانٍ."}</div>}{qrToken&&<button type="button" className="pay" disabled={now<scannedAt+5000||orderBusy} onClick={confirmStoreDelivery}>تأكيد استلام الطلب</button>}</div>}{orderInfo.status==="delivered"&&customerToken&&<div><h4>قيّم تجربتك</h4><div className="row">{[1,2,3,4,5].map(n=><button type="button" key={n} className={reviewRating===n?"on":""} onClick={()=>setReviewRating(n)}>{n} ★</button>)}</div><textarea placeholder="اكتب رأيك (اختياري)" maxLength={1200} value={reviewText} onChange={e=>setReviewText(e.target.value)}/><button type="button" className="pay" onClick={submitStoreReview}>إرسال التقييم</button>{reviewMsg&&<div className="msg">{reviewMsg}</div>}</div>}
    {orderInfo.status==="delivered"&&customerToken&&(orderInfo.invoice_posting_status!=="posted"||orderInfo.inventory_posting_status!=="posted")&&<div className="msg">طلب الإرجاع الإلكتروني غير متاح لهذا الطلب حالياً لأن ترحيل الفاتورة أو حركة المخزون لم يكتمل. تواصل مع النشاط لمراجعة الطلب يدوياً.</div>}
    {orderInfo.returns?.length>0&&<div className="card"><h4>طلبات الإرجاع السابقة</h4>{orderInfo.returns.map((r:any,i:number)=><div key={i} className="row"><span>{({requested:"بانتظار مراجعة النشاط",approved_pending_refund:"تم قبول الإرجاع — بانتظار رد المبلغ",completed:"اكتمل الإرجاع",rejected:"تم رفض الإرجاع"} as any)[r.status]||r.status}</span>{r.refund_amount>0&&<b>{fmt(r.refund_amount)}</b>}</div>)}</div>}
    {orderInfo.status==="delivered"&&customerToken&&(orderInfo.items||[]).some((it:any)=>it.returnable_qty>0)&&<div className="card"><h4>طلب إرجاع منتج</h4><p>حدد الكمية التي تريد إرجاعها. لا يمكن تجاوز الكمية المسموح بها لكل صنف.</p>{orderInfo.items.filter((it:any)=>it.returnable_qty>0).map((it:any)=><div className="row" key={it.id}><span>{it.name} · المتاح للإرجاع: {it.returnable_qty}</span><input aria-label={"كمية إرجاع "+it.name} type="number" min="0" max={it.returnable_qty} value={returnQtys[it.id]||0} onChange={e=>setReturnQtys(v=>({...v,[it.id]:Math.min(it.returnable_qty,Math.max(0,Number(e.target.value)||0))}))} style={{width:84}} /></div>)}<textarea placeholder="سبب الإرجاع (مطلوب)" maxLength={500} value={returnReason} onChange={e=>setReturnReason(e.target.value)}/><small>إرسال الطلب لا يعني تنفيذ رد المبلغ فوراً؛ النشاط سيراجع المنتج والطلب أولاً.</small><button type="button" className="pay" disabled={orderBusy} onClick={submitStoreReturn}>{orderBusy?"جاري الإرسال…":"إرسال طلب الإرجاع"}</button></div>}{orderMsg&&<div className="msg">{orderMsg}</div>}<button type="button" onClick={()=>{setOrderTrack("");setOrderInfo(null);lsDel('sahla-store-track-'+d.id);}}>إخفاء متابعة الطلب</button></div>}
  {orderInfo && <div className="sf-order-print"><div style={{textAlign:'center'}}><h2>{branchName}</h2><h3>فاتورة طلب إلكتروني</h3><b>طلب رقم: {orderInfo.order_no}</b></div><p>رقم الفاتورة: {orderInfo.invoice_no||orderInfo.order_no}</p><p>العميل: {customerName||oauthUser?.user_metadata?.name||'زائر'}</p><p>التاريخ: {orderInfo.created_at?new Date(orderInfo.created_at).toLocaleString('ar-EG'):new Date().toLocaleString('ar-EG')}</p><hr/>{(orderInfo.items||[]).map((it:any,i:number)=><div className="row" key={i}><span>{it.name} × {it.qty}</span><b>{fmt(it.price*it.qty)}</b></div>)}<hr/><div className="row"><b>الإجمالي</b><b>{fmt(orderInfo.total)}</b></div><p style={{textAlign:'center'}}>فاتورة إلكترونية صادرة من Sahla</p></div>}
  {book && <BookSheet d={d} cfg={cfg} form={form} svcs={svcs} first={book === 'any' ? null : book} onClose={() => setBook(null)} wa={wa} />}
    {resume && !book && !preview && <div className="modal-bg" role="dialog" aria-modal="true"><div className="modal-card" style={{ textAlign: 'start', maxWidth: 420 }}><BookingDone d={d} track={resume} wa={wa} onClose={() => { lsDel(bkKey(d.id)); setResume(''); }} /></div></div>}
  </div>);
}
const bkKey = (id?: string) => `nv-bk-${id || ''}`;
const lsGet = (k: string) => { try { return localStorage.getItem(k) || ''; } catch { return ''; } };
const lsSet = (k: string, v: string) => { try { localStorage.setItem(k, v); } catch { /* بدون تخزين */ } };
const lsDel = (k: string) => { try { localStorage.removeItem(k); } catch { /* بدون تخزين */ } };
const today = () => localInput(new Date()).slice(0, 10);
const addDays = (n: number) => localInput(new Date(Date.now() + n * 86400000)).slice(0, 10);
function BookSheet({ d, cfg, form, svcs, first, onClose, wa }: { d: StoreData; cfg: StoreConfig; form: BookForm; svcs: SSvc[]; first: SSvc | null; onClose: () => void; wa: string }) {
  const [f, setF] = useState({ svc: first?.id || (form.mode === 'stay' && svcs[0] ? svcs[0].id : ''), name: '', phone: '', at: localInput(new Date(Date.now() + 86400000)), note: '' });
  const [x, setX] = useState<Record<string, string>>(form.mode === 'stay' ? { checkin: addDays(1), checkout: addDays(2), rooms: '1', guests: '2' } : {});
  const [msg, setMsg] = useState(''); const [track, setTrack] = useState(''); const [busy, setBusy] = useState(false);
  const sv = svcs.find((v) => v.id === f.svc); const nights = form.mode === 'stay' ? nightsBetween(x.checkin || '', x.checkout || '') : 1; const units = Math.max(1, Number(x.rooms || 1));
  const est = sv && nights > 0 ? sv.price * nights * units : 0; const dep = Math.round(est * (cfg.deposit_pct || 0) / 100);
  const send = async () => {
    if (!d.id) return setMsg('ده وضع مراجعة: الإرسال متعطّل.'); setMsg('');
    for (const fl of form.fields) if (fl.req && !(x[fl.k] || '').trim()) return setMsg(`اكتب: ${fl.label}`);
    if (form.mode === 'stay' && nights < 1) return setMsg(ERR.need_date);
    setBusy(true);
    const details = Object.fromEntries(Object.entries(x).filter(([, v]) => v !== ''));
    const { data, error } = await db().rpc('pub_request_booking2', { p_id: d.id, p_service: f.svc || null, p_name: f.name, p_phone: f.phone, p_at: new Date(f.at).toISOString(), p_note: f.note || null, p_details: details });
    setBusy(false); if (error || !data) { const k = Object.keys(ERR).find((z) => (error?.message || '').includes(z)); return setMsg(k ? ERR[k] : 'تعذّر إرسال الطلب. جرّب تاني.'); }
    const t = (data as any).track as string; lsSet(bkKey(d.id), t); setTrack(t);
  };
  const fld = (fl: BookForm['fields'][number]) => { const v = x[fl.k] || ''; const on = (e: { target: { value: string } }) => setX({ ...x, [fl.k]: e.target.value });
    return (<label key={fl.k}>{fl.label}{fl.req ? ' *' : ''}{fl.type === 'area' ? <textarea maxLength={160} value={v} onChange={on} /> : fl.type === 'select' ? <select value={v} onChange={on}><option value="">—</option>{fl.opts!.map((o) => <option key={o}>{o}</option>)}</select> : <input type={fl.type === 'number' ? 'number' : fl.type === 'date' ? 'date' : 'text'} min={fl.type === 'date' ? (fl.k === 'checkout' ? x.checkin || today() : today()) : fl.type === 'number' ? 1 : undefined} inputMode={fl.type === 'number' ? 'numeric' : undefined} maxLength={fl.type === 'text' ? 120 : undefined} value={v} onChange={on} />}</label>); };
  return (<div className="modal-bg" role="dialog" aria-modal="true"><div className="modal-card" style={{ textAlign: 'start', maxWidth: 420, maxHeight: '92vh', overflowY: 'auto' }}>
    {track ? <BookingDone d={d} track={track} wa={wa} onClose={() => { lsDel(bkKey(d.id)); onClose(); }} /> : <>
      <b>{form.title} في {d.name}</b>
      {svcs.length > 0 && <label>{form.svcLabel}<select value={f.svc} onChange={(e) => setF({ ...f, svc: e.target.value })}>{form.mode !== 'stay' && <option value="">أي خدمة / استفسار</option>}{svcs.map((s) => <option key={s.id} value={s.id}>{s.name}{s.price > 0 ? ` — ${fmt(s.price)}${form.mode === 'stay' ? ' / ليلة' : ''}` : ''}</option>)}</select></label>}
      <input placeholder="اسمك" value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} /><input dir="ltr" inputMode="tel" placeholder="رقم التليفون" value={f.phone} onChange={(e) => setF({ ...f, phone: e.target.value })} />
      {form.mode !== 'stay' && <label>الميعاد المناسب<input type="datetime-local" value={f.at} onChange={(e) => setF({ ...f, at: e.target.value })} /></label>}
      {form.fields.map(fld)}
      <textarea placeholder="ملاحظات (اختياري)" maxLength={300} value={f.note} onChange={(e) => setF({ ...f, note: e.target.value })} />
      {est > 0 && <div className="card"><b>الإجمالي {fmt(est)}</b>{form.mode === 'stay' && <small> ({nights} ليلة × {units} غرفة)</small>}{dep > 0 && <div>العربون المطلوب ({cfg.deposit_pct}%): <b>{fmt(dep)}</b></div>}</div>}
      {msg && <div className="msg">{msg}</div>}<small>الطلب بيوصل للنشاط ويتأكد منه. السعر النهائي بيحسبه السيرفر.</small><div className="row"><button type="button" className="pay" disabled={busy} onClick={send}>{busy ? '…' : form.sendLabel}</button><button type="button" onClick={onClose}>إلغاء</button></div></>}
  </div></div>);
}

/** تأكيد الحجز + دفع العربون (بوابة التاجر نفسه). بيتفتح بعد الإرسال وبعد الرجوع من البوابة، وبيتابع حالة الدفع لحد ما يتأكد. */
function BookingDone({ d, track, wa, onClose }: { d: StoreData; track: string; wa: string; onClose: () => void }) {
  const [st, setSt] = useState<any>(null); const [pm, setPm] = useState<any>(null); const [busy, setBusy] = useState(false); const [err, setErr] = useState(''); const [gone, setGone] = useState(false);
  const [reviewPhone, setReviewPhone] = useState(''); const [reviewRating, setReviewRating] = useState(5); const [reviewBody, setReviewBody] = useState(''); const [reviewMsg, setReviewMsg] = useState(''); const [reviewBusy, setReviewBusy] = useState(false); const [reviewSent, setReviewSent] = useState(false);
  useEffect(() => { let on = true; let n = 0; const f = async () => { const r = await db().rpc('pub_booking_status', { p_track: track }); if (!on) return; if (!r.data) setGone(true); else setSt(r.data); n++; };
    f(); const i = setInterval(() => { if (n < 40) f(); }, 4000); return () => { on = false; clearInterval(i); }; }, [track]);
  useEffect(() => { if (d.id) db().rpc('get_store_public_payment_methods', { p_store_id: d.id }).then((r: any) => setPm(r.data)); }, [d.id]);
  const pay = async (g: 'kashier' | 'paymob') => { setBusy(true); setErr(''); const { data, error } = await db().functions.invoke('create-store-checkout', { body: { track, gateway: g, return_url: location.origin + location.pathname } }); setBusy(false); if (error || !(data as any)?.url) return setErr('تعذّر فتح بوابة الدفع. كلّم النشاط أو جرّب بعد شوية.'); window.location.href = (data as any).url; };
  const submitReview = async () => {
    if (reviewPhone.replace(/\D/g, '').length < 8) { setReviewMsg('اكتب رقم الهاتف المستخدم في طلب الحجز.'); return; }
    setReviewBusy(true); setReviewMsg('');
    const { error } = await db().rpc('pub_submit_service_review', { p_track: track, p_phone: reviewPhone, p_rating: reviewRating, p_body: reviewBody.trim() || null });
    setReviewBusy(false);
    if (!error) setReviewSent(true);
    setReviewMsg(error ? (error.message.includes('review_already_exists') ? 'تم إرسال تقييم لهذا الحجز من قبل.' : error.message.includes('booking_not_completed') ? 'التقييم متاح بعد إتمام الحجز فقط.' : 'تعذر التحقق من الحجز. راجع رقم الهاتف وحاول مرة أخرى.') : 'وصل تقييمك وهو الآن قيد المراجعة. شكراً لك.');
  };
  if (gone) return (<><b>الحجز مش موجود</b><div className="row"><button type="button" onClick={onClose}>إغلاق</button></div></>);
  if (!st) return <small>جاري التحميل…</small>;
  const gw = pm?.kashier ? 'kashier' : pm?.paymob ? 'paymob' : null; const due = Number(st.amount_due || 0); const paid = st.pay_status === 'paid';
  const det = st.details || {}; const rows: [string, string][] = ([['checkin', 'الوصول'], ['checkout', 'المغادرة'], ['rooms', 'الغرف'], ['guests', 'النزلاء'], ['device', 'الجهاز'], ['problem', 'المشكلة'], ['interest', 'اللي يهمك'], ['budget', 'الميزانية'], ['pay', 'طريقة الشراء'], ['requests', 'طلبات خاصة']] as [string, string][]).filter(([k]) => det[k]).map(([k, l]) => [l, String(det[k])]);
  return (<><b>{paid ? 'تم الحجز والدفع' : 'وصل طلب الحجز'}</b><p>رقم الحجز: <b dir="ltr">{track.slice(0, 8).toUpperCase()}</b> · {st.title}</p>
    {rows.length > 0 && <div className="card">{rows.map(([l, v]) => <div key={l}><small>{l}:</small> {v}</div>)}</div>}
    {Number(st.total) > 0 && <p>الإجمالي {fmt(Number(st.total))}{due > 0 && <> · العربون {fmt(due)} {paid ? <em className="ok">(مدفوع)</em> : '(لسه ما اتدفعش)'}</>}</p>}
    {!paid && due > 0 && gw && <button type="button" className="pay" disabled={busy} onClick={() => pay(gw)}>{busy ? '…' : 'ادفع العربون ' + fmt(due) + ' بالفيزا / المحفظة'}</button>}
    {!paid && due > 0 && !gw && <small>الدفع الأونلاين مش متاح عند النشاط دلوقتي. هيتواصل معاك لتأكيد الحجز.</small>}
    {err && <div className="msg">{err}</div>}
    <small>{st.status === 'requested' ? d.name + ' هيراجع الطلب ويأكده معاك على التليفون. لو الحجز مش هيتأكد، العربون بيرجعلك من النشاط.' : st.status === 'booked' ? 'الحجز اتأكد.' : st.status === 'cancelled' ? 'الحجز اتلغى.' : st.status === 'done' ? 'تم إتمام الحجز.' : ''}</small>
    {st.status === 'done' && <div className="card"><h4>قيّم تجربتك بعد إتمام الحجز</h4><p>التقييم مرتبط بالحجز ورقم الهاتف المستخدم، ولن يظهر للناس إلا بعد مراجعة النشاط.</p><input dir="ltr" inputMode="tel" placeholder="رقم الهاتف المستخدم في الحجز" value={reviewPhone} onChange={e => setReviewPhone(e.target.value)} /><div className="row">{[1,2,3,4,5].map(n => <button type="button" key={n} className={reviewRating===n?'on':''} onClick={() => setReviewRating(n)}>{n} ★</button>)}</div><textarea placeholder="اكتب رأيك (اختياري)" maxLength={1200} value={reviewBody} onChange={e => setReviewBody(e.target.value)} /><button type="button" className="pay" disabled={reviewBusy || reviewSent} onClick={submitReview}>{reviewBusy?'جاري الإرسال…':reviewSent?'تم إرسال التقييم':'إرسال التقييم'}</button>{reviewMsg&&<div className="msg">{reviewMsg}</div>}</div>}
    <div className="row">{wa && <a className="btnlink" href={'https://wa.me/' + wa + '?text=' + encodeURIComponent('السلام عليكم، بخصوص حجز رقم ' + track.slice(0, 8).toUpperCase())} target="_blank" rel="noreferrer">كلّمهم واتساب</a>}<button type="button" className="pay" onClick={onClose}>تمام</button></div></>);
}

/** معرض العرض: سهمين يقلّبوا بين المنتجات على المسرح الكبير، شريط مصغّرات، وحقيبة تتبعت طلب واتساب */
function Showroom({ list, wa, name, preview }: { list: SProd[]; wa: string; name: string; preview: boolean }) {
  const [i, setI] = useState(0); const [bag, setBag] = useState<Record<string, number>>({}); const n = list.length; const cur = list[Math.min(i, Math.max(0, n - 1))];
  const items = list.filter((p) => bag[p.id] > 0); const total = items.reduce((a, p) => a + p.price * bag[p.id], 0);
  if (!cur) return null; const img = safeImg(cur.image_url); const go = (d: number) => setI((x) => (x + d + n) % n);
  const text = `السلام عليكم، عايز أطلب من ${name}:\n${items.map((p) => `- ${p.name} × ${bag[p.id]}`).join('\n')}\nالإجمالي: ${fmt(total)}`;
  return (<div className="sf-show"><div className="sf-stage" onKeyDown={(e) => { if (e.key === 'ArrowRight') go(-1); if (e.key === 'ArrowLeft') go(1); }} tabIndex={0}>
    <button type="button" className="sf-arr" aria-label="السابق" onClick={() => go(1)}>›</button>
    {img ? <img src={img} alt={cur.name} /> : <span className="sf-ph big">{cur.name.slice(0, 1)}</span>}
    <button type="button" className="sf-arr" aria-label="التالي" onClick={() => go(-1)}>‹</button></div>
    <div className="sf-info"><b>{cur.name}</b><span><em>{fmt(cur.price)}</em><small> / {cur.unit}</small></span>
      {!preview && <button type="button" className="sf-cta" onClick={() => setBag({ ...bag, [cur.id]: (bag[cur.id] || 0) + 1 })}>أضف للحقيبة{bag[cur.id] ? ` (${bag[cur.id]})` : ''}</button>}</div>
    <div className="sf-thumbs">{list.map((p, k) => { const t = safeImg(p.image_url); return <button type="button" key={p.id} className={k === i ? 'on' : ''} onClick={() => setI(k)} aria-label={p.name}>{t ? <img src={t} alt="" loading="lazy" /> : p.name.slice(0, 1)}</button>; })}</div>
    {items.length > 0 && wa && <div className="sf-bar"><b>{items.reduce((a, p) => a + bag[p.id], 0)} · {fmt(total)}</b><a className="sf-cta" href={`https://wa.me/${wa}?text=${encodeURIComponent(text)}`} target="_blank" rel="noreferrer">اطلب الحقيبة على واتساب</a></div>}</div>);
}
