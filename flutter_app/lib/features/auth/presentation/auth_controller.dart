import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/features/auth/data/auth_repository.dart';
import 'package:sahla/features/auth/domain/session_context.dart';

sealed class SessionState {
  const SessionState();
}

/// بنستعيد الجلسة المحفوظة.
class SessionBooting extends SessionState {
  const SessionBooting();
}

class SessionSignedOut extends SessionState {
  const SessionSignedOut();
}

class SessionSignedIn extends SessionState {
  const SessionSignedIn(this.ctx);
  final SessionContext ctx;
}

class AuthController extends StateNotifier<SessionState> {
  AuthController(this._repo) : super(const SessionBooting()) {
    unawaited(_boot());
    // دخول جوجل بيرجع الجلسة هنا (OAuth redirect).
    _sub = _repo.authChanges.listen((dynamic e) async {
      if (state is SessionSignedIn) return;
      if (_repo.currentSession != null) {
        try {
          final c = await _repo.loadContext(_repo.currentSession!.user.email ?? '');
          state = SessionSignedIn(c);
        } catch (_) {/* الشاشة هتعرض الخطأ عند المحاولة اليدوية */}
      }
    });
  }

  final AuthRepository _repo;
  StreamSubscription<dynamic>? _sub;

  Future<void> _boot() async {
    try {
      final c = await _repo.restore();
      state = c == null ? const SessionSignedOut() : SessionSignedIn(c);
    } catch (_) {
      state = const SessionSignedOut();
    }
  }

  /// بترمي AuthFailure لو فشل، وإلا بتنقل التطبيق للوحة التحكم.
  Future<void> signIn(String login, String password) async {
    final c = await _repo.signIn(login, password);
    state = SessionSignedIn(c);
  }

  Future<void> offlineSignIn(String login, String password) async {
    final c = await _repo.offlineLogin(login, password);
    state = SessionSignedIn(c);
  }

  Future<void> google() => _repo.signInWithGoogle();

  Future<void> resetStart(String email) => _repo.resetStart(email);

  Future<void> resetFinish(String email, String code, String password) async {
    final c = await _repo.resetFinish(email, code, password);
    state = SessionSignedIn(c);
  }

  /// إعادة تحميل سياق الجلسة من السيرفر (بعد تغيير مديولات/أنشطة/فروع).
  Future<void> reload() async {
    final s = _repo.currentSession;
    if (s == null) return;
    try {
      final c = await _repo.loadContext(s.user.email ?? '');
      state = SessionSignedIn(c);
    } catch (_) {/* نكمل بالسياق الحالي */}
  }

  Future<void> signOut() async {
    await _repo.signOut();
    state = const SessionSignedOut();
  }

  String get cachedEmail => _repo.cachedEmail();

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }
}

final StateNotifierProvider<AuthController, SessionState> authControllerProvider =
    StateNotifierProvider<AuthController, SessionState>(
        (Ref ref) => AuthController(ref.watch(authRepositoryProvider)));

/// سياق المستخدم الحالي (null لو مش مسجّل دخول) — للشاشات اللي بتحتاج العملة والفروع والصلاحيات.
final Provider<SessionContext?> sessionContextProvider = Provider<SessionContext?>((Ref ref) {
  final s = ref.watch(authControllerProvider);
  return s is SessionSignedIn ? s.ctx : null;
});
