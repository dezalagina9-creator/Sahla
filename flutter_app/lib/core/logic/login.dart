// تسجيل الدخول باسم مستخدم + كلمة سر (مطابق حرفيًا لـ src/core/login.ts).
// Supabase بيحتاج إيميل، فبنولّد إيميل داخلي ثابت مش بيتبعتله حاجة.

final RegExp kUserRe = RegExp(r'^[a-z0-9._-]{2,30}$');
final RegExp kCodeRe = RegExp(r'^[a-z0-9-]{2,20}$');

class LoginFormatException implements Exception {
  const LoginFormatException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// رقم تليفون (مصري افتراضيًا): أرقام عربي/هندي، مسافات، + أو 00.
bool looksLikePhone(String input) =>
    RegExp(r'^\+?[\d٠-٩۰-۹][\d٠-٩۰-۹\s\-().]{6,18}$').hasMatch(input.trim());

String _toLatinDigits(String s) {
  final b = StringBuffer();
  for (final r in s.runes) {
    if (r >= 0x0660 && r <= 0x0669) {
      b.write(r - 0x0660);
    } else if (r >= 0x06F0 && r <= 0x06F9) {
      b.write(r - 0x06F0);
    } else {
      b.writeCharCode(r);
    }
  }
  return b.toString();
}

/// 01012345678 ← 201012345678
String canonPhone(String input) {
  var d = _toLatinDigits(input).replaceAll(RegExp(r'\D'), '');
  if (d.startsWith('00')) {
    d = d.substring(2);
  } else if (d.startsWith('0') && d.length == 11) {
    d = '2$d';
  }
  if (d.length < 8 || d.length > 15) {
    throw const LoginFormatException('رقم التليفون غلط');
  }
  return d;
}

String phoneToEmail(String input) => '${canonPhone(input)}@phone.nodeva.app';

String loginToEmail(String input) {
  final s = input.trim().toLowerCase();
  if (s.isEmpty) throw const LoginFormatException('اكتب اسم المستخدم');
  if (looksLikePhone(s)) return phoneToEmail(s);
  if (RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(s)) return s;
  final parts = s.split('@');
  if (parts.length > 2) {
    throw const LoginFormatException('صيغة غلط. مثال: ahmed@mall1');
  }
  final u = parts[0];
  if (!kUserRe.hasMatch(u)) {
    throw const LoginFormatException('اسم المستخدم حروف إنجليزي وأرقام فقط');
  }
  if (parts.length == 1) return '$u@platform.nodeva.app';
  final code = parts[1];
  if (!kCodeRe.hasMatch(code)) {
    throw const LoginFormatException('كود الشركة غلط');
  }
  return '$u@$code.nodeva.app';
}

String usernameFromEmail(String email) {
  final i = email.indexOf('@');
  final u = i < 0 ? email : email.substring(0, i);
  final d = i < 0 ? '' : email.substring(i + 1);
  if (d == 'phone.nodeva.app') return '+$u';
  final m = RegExp(r'^(.+)\.nodeva\.app$').firstMatch(d);
  return m != null && m.group(1) != 'platform' ? '$u@${m.group(1)}' : u;
}

/// نفس شرط session.ts: اسم مستخدم مش رقم تليفون (3-30 حرف).
bool isUsernameLogin(String login) {
  final x = login.trim();
  return RegExp(r'^[a-zA-Z0-9._-]{3,30}$').hasMatch(x) && !looksLikePhone(x);
}
