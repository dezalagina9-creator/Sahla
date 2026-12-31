import 'package:sahla/core/logic/screens.dart';
import 'package:sahla/features/auth/domain/session_context.dart';

extension SessionAccess on SessionContext {
  /// الشاشات المسموحة للمستخدم: صلاحيات الدور/الموظف ← المديولات المفعّلة ← نوع النشاط والمحركات.
  List<String> get allowed => screensForBusiness(
        allowedScreens(profile.role, profile.screens),
        businessType,
        engines: engines.isEmpty ? null : engines,
        modules: modules,
      );

  bool canOpen(String screen) => allowed.contains(screen);
}
