# سهلة (Sahla) — نسخة Flutter

Android + iOS + Windows (تطبيق أصلي، بدون Electron وبدون ويب). نفس مشروع Supabase ونفس الجداول والـ RPC.

## التشغيل لأول مرة
```bash
cd flutter_app
flutter pub get
bash tools/bootstrap_platforms.sh   # يولّد android/ios/windows + الخط + الأيقونات + شاشة الإقلاع
flutter pub get
flutter analyze && flutter test
flutter run -d windows              # أو -d <device>
```
إعدادات الاتصال (الرابط والمفتاح العام anon فقط) في `lib/core/config/app_config.dart`، وتتغيّر بـ `--dart-define=SUPABASE_URL=... --dart-define=SUPABASE_KEY=...`.

## الترجمة
`lib/core/localization/en_dictionary.dart` مولّد من قواميس الويب: `node flutter_app/tools/gen_dictionary.mjs` (من جذر المستودع).

## الحركة
لو حطيت ملف Rive اسمه `assets/animations/sahla_intro.riv` (State Machine اسمها `Main` ومدخل رقمي `mode`: 0 هادي، 1 بيتحقق، 2 نجاح) هيشتغل بدل المشهد المرسوم بالكود.

## المراحل
1 (دي) التأسيس + الدخول + البناء · 2 المحاسبة + Drift/المزامنة · 3 الكاشير · 4 المخازن · 5 الأنشطة · 6 المتجر · 7 الموارد البشرية + الإكسل · 8 المنصة + الراوتر النهائي.
