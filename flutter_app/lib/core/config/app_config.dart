/// إعدادات الاتصال بـ Supabase. الرابط والمفتاح العام (anon / publishable) فقط — مفتاح service_role ممنوع تمامًا في التطبيق.
/// تقدر تغيّرهم وقت البناء:  flutter build ... --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_KEY=...
abstract final class AppConfig {
  static const String supabaseUrl = String.fromEnvironment('SUPABASE_URL', defaultValue: 'https://vkauznevqsxwbwwlaptv.supabase.co');
  static const String supabaseKey = String.fromEnvironment('SUPABASE_KEY', defaultValue: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InZrYXV6bmV2cXN4d2J3d2xhcHR2Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTc3MTIzMDAsImV4cCI6MjExMzI4ODMwMH0.46Jqi6SDLH5DBoPfGTyNkAG3iEl7TMidBmuRBLdnpQ0');

  /// نفس الـ scheme المستخدم في تسجيل الدخول بجوجل (مطابق لتطبيق الويب/أندرويد الحالي).
  static const String authScheme = 'com.nodeva.one';
  static const String authRedirect = '$authScheme://login-callback';

  static const String appName = 'Sahla';
  static const int trialDays = 15;
}
