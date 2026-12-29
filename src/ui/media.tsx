import { useRef, useState } from 'react';
import { db } from './cloud';
/** ضغط الصور محلياً قبل الرفع: WebP مع الحفاظ على الأبعاد حتى 4096px ما لم يطلب المستدعي مقاساً أصغر. إعادة الترميز تزيل بيانات EXIF، واسم الملف يعتمد على بصمة المحتوى لتجنب إنشاء نسخ مكررة. */
export const uploadImage = async (file: File, tenantId: string, folder: string, max = 0): Promise<string> => {
  if (!/^image\/(jpeg|png|webp)$/.test(file.type)) throw new Error('الصورة لازم تكون JPG أو PNG أو WebP');
  if (file.size > 25 * 1024 * 1024) throw new Error('حجم الصورة أكبر من 25 ميجابايت. قلّل الحجم أو اختر صورة أصغر.');
  const bmp = await createImageBitmap(file);
  const cap = max > 0 ? Math.min(max, 4096) : 4096;
  const scale = Math.min(1, cap / Math.max(bmp.width, bmp.height));
  const width = Math.max(1, Math.round(bmp.width * scale));
  const height = Math.max(1, Math.round(bmp.height * scale));
  const cv = document.createElement('canvas'); cv.width = width; cv.height = height;
  const g = cv.getContext('2d');
  if (!g) { bmp.close?.(); throw new Error('الجهاز مش بيدعم معالجة الصور'); }
  g.drawImage(bmp, 0, 0, width, height); bmp.close?.();
  const encode = (type: string, quality: number) => new Promise<Blob>((resolve, reject) => {
    cv.toBlob(blob => blob ? resolve(blob) : reject(new Error('تعذّر تجهيز الصورة')), type, quality);
  });
  let blob = await encode('image/webp', 0.84);
  if (blob.type !== 'image/webp') blob = await encode('image/jpeg', 0.88);
  const ext = blob.type === 'image/webp' ? 'webp' : 'jpg';
  let hash = '';
  try {
    const digest = await crypto.subtle.digest('SHA-256', await blob.arrayBuffer());
    hash = Array.from(new Uint8Array(digest)).map(x => x.toString(16).padStart(2, '0')).join('');
  } catch {
    hash = crypto.randomUUID();
  }
  const path = `${tenantId}/${folder}/${hash}.${ext}`;
  const { error } = await db().storage.from('store-media').upload(path, blob, { contentType: blob.type, upsert: true });
  if (error) throw new Error(error.message.includes('row-level') ? 'مفيش صلاحية رفع (لصاحب الحساب الرئيسي بس)' : error.message);
  return db().storage.from('store-media').getPublicUrl(path).data.publicUrl;
};
/** زرار اختيار صورة من الجاهز/الكاميرا */
export function ImagePick({ tid, folder, label, onUrl, onError, max }: { tid: string; folder: string; label: string; onUrl: (u: string) => void; onError?: (m: string) => void; max?: number }) {
  const ref = useRef<HTMLInputElement>(null); const [busy, setBusy] = useState(false);
  const pick = async (f?: File) => { if (!f) return; setBusy(true); try { onUrl(await uploadImage(f, tid, folder, max)); } catch (e: any) { onError?.(e.message || 'فشل رفع الصورة'); } setBusy(false); if (ref.current) ref.current.value = ''; };
  return (<><input ref={ref} type="file" accept="image/jpeg,image/png,image/webp" hidden onChange={(e) => pick(e.target.files?.[0])} /><button type="button" disabled={busy} onClick={() => ref.current?.click()}>{busy ? 'جاري الرفع…' : label}</button></>);
}
