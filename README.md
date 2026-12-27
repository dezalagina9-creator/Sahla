# Sahla — سهلا
نظام واحد لإدارة المحلات والمولات والصيدليات والمطاعم: كاشير، مخازن وجرد، باركود، تقارير، موظفين ورواتب، وللمطاعم: منيو QR وطلبات ومطبخ وتوصيل.

## التطبيق والبناء
- Android: من GitHub Actions شغّل `build-apk`، والملف الناتج `sahla.apk` متاح كـ Artifact وإصدار Release.
- Windows: شغّل `build-exe`، والملف المحمول يظهر باسم `sahla.exe`.
- صفحة الطلبات العامة: `order.html`، وتنشر تلقائياً عبر GitHub Pages عند كل تحديث على `main`.
- اختبارات المنطق: `npm test`، وفحص TypeScript: `npm run typecheck`، وبناء الواجهة: `npm run build`.

## قاعدة البيانات
- التحديثات الكاملة: `sql/all-updates.sql`.
- التثبيت من الصفر: `sql/schema.sql` ثم ملفات `patch-01` إلى `patch-04`.

## التوافق
اسم التطبيق الظاهر هو Sahla. تم الإبقاء على معرّف Android/Electron الحالي `com.nodeva.one` ومخطط تسجيل الدخول `com.nodeva.one` للحفاظ على توافق التثبيتات والروابط الحالية.
