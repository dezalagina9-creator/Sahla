# Sahla — سهلا

تطبيق Sahla متعدد المنصات لإدارة المحلات والمولات والصيدليات والمطاعم: كاشير، مخازن وجرد، باركود، تقارير، موظفين ورواتب، وللمطاعم: منيو QR وطلبات ومطبخ وتوصيل.

## إصدارات التطبيق
- **Windows:** ملف محمول `sahla.exe` يعمل على Windows x64 دون مُثبّت منفصل.
- **Android:** إصداران APK؛ Debug للاختبار وRelease محسّن وموقّع بمفتاح الاختبار للتثبيت المباشر. إصدار Release هذا ليس مفتاح نشر Google Play.
- **iOS:** بناء Simulator للاختبار على محاكي Xcode. ملف IPA قابل للتثبيت على أجهزة iPhone أو الرفع إلى TestFlight يحتاج شهادات Apple وملف Provisioning Profile ومفاتيح App Store Connect الصحيحة في GitHub Secrets.

## البناء والاختبارات
- GitHub Actions: `build-exe`, `build-apk`, `build-ios`.
- اختبارات المنطق: `npm test`.
- فحص TypeScript: `npm run typecheck`.
- بناء أصول التطبيق الأصلية: `npm run build`.

## قاعدة البيانات
- التحديثات الكاملة: `sql/all-updates.sql`.
- التثبيت من الصفر: `sql/schema.sql` ثم ملفات `patch-01` إلى `patch-04`.

## التوافق
اسم التطبيق الظاهر هو Sahla. تم الإبقاء على معرّف Android/iOS/Windows الحالي `com.nodeva.one` ومخطط تسجيل الدخول `com.nodeva.one` للحفاظ على توافق التثبيتات والروابط الحالية.
