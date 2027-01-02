import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart' show LaunchMode;

import 'package:sahla/core/config/app_config.dart';
import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/login.dart';
import 'package:sahla/core/logic/permissions.dart';
import 'package:sahla/core/logic/pin.dart';
import 'package:sahla/core/network/supabase_service.dart';
import 'package:sahla/features/auth/domain/session_context.dart';

/// مطابق لمنطق src/ui/session.ts: دخول (اسم مستخدم / تليفون / إيميل) + جوجل + نسيت كلمة السر + دخول بدون إنترنت.
class AuthRepository {
  AuthRepository(this._prefs, [SupabaseClient? client, FlutterSecureStorage? secure])
      : _client = client,
        _secure = secure ?? const FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));

  final SharedPreferences _prefs;
  final SupabaseClient? _client;
  final FlutterSecureStorage _secure;

  SupabaseClient get _db => _client ?? SupabaseService.client;

  static const String _ctxKey = 'nodeva-ctx';
  static const String _pinKey = 'nodeva-pin';
  static const String _seenKey = 'nodeva-seen';

  // ---------------------------------------------------------------- ساعة الجهاز (كشف التلاعب)
  int? _seen() {
    final v = _prefs.getInt(_seenKey);
    return v == null || v == 0 ? null : v;
  }

  void touchSeen() {
    final n = DateTime.now().millisecondsSinceEpoch;
    if (n > (_seen() ?? 0)) _prefs.setInt(_seenKey, n).ignore();
  }

  SessionContext refreshSub(SessionContext c) {
    final s = c.sub;
    if (s == null || c.role == Role.superAdmin) return c;
    final r = s.refreshed(DateTime.now().millisecondsSinceEpoch, _seen());
    if (!r.clock) touchSeen();
    return c.copyWith(sub: r);
  }

  // ---------------------------------------------------------------- الجلسة الحالية
  Session? get currentSession => _db.auth.currentSession;

  Stream<AuthState> get authChanges => _db.auth.onAuthStateChange;

  /// استرجاع جلسة محفوظة عند فتح التطبيق: أونلاين من Supabase، وإلا من الكاش المحلي.
  Future<SessionContext?> restore() async {
    final s = _db.auth.currentSession;
    if (s == null) return null;
    final email = s.user.email ?? '';
    try {
      return await loadContext(email);
    } on AuthFailure {
      rethrow;
    } catch (_) {
      final c = _cached();
      if (c != null && c.email.toLowerCase() == email.toLowerCase()) {
        return refreshSub(c.copyWith(offline: true));
      }
      return null;
    }
  }

  SessionContext? _cached() {
    final raw = _prefs.getString(_ctxKey);
    if (raw == null) return null;
    try {
      return SessionContext.fromJson((jsonDecode(raw) as Map<dynamic, dynamic>).cast<String, dynamic>());
    } catch (_) {
      return null;
    }
  }

  String cachedEmail() => _cached()?.email ?? '';

  // ---------------------------------------------------------------- تحميل سياق المستخدم
  Future<SessionContext> loadContext(String email) async {
    final s = _db;
    final u = s.auth.currentUser;
    if (u == null) throw const AuthFailure('مفيش جلسة');

    try {
      final c = await s.rpc<dynamic>('nv_claim_profile');
      if (c is Map && c['status'] == 'no_invite') {
        throw const AuthFailure('NO_INVITE', noInvite: true);
      }
    } on AuthFailure {
      rethrow;
    } catch (_) {/* الدالة اختيارية */}

    final Map<String, dynamic>? p = await s
        .from('profiles')
        .select('user_id,tenant_id,full_name,role,branch_ids,screens')
        .eq('user_id', u.id)
        .maybeSingle();
    if (p == null) throw const AuthFailure('الحساب ده مش متسجّل في أي شركة. كلّم مدير النظام.');
    final profile = Profile.fromJson(p);

    Subscription? sub;
    try {
      final r = await s.rpc<dynamic>('nv_my_subscription');
      if (r is Map) sub = Subscription.fromJson(r.cast<String, dynamic>());
    } catch (_) {/* أوفلاين */}

    if (sub != null &&
        (sub.state.name == 'expired' || sub.state.name == 'suspended') &&
        profile.role != Role.superAdmin) {
      return SessionContext(profile: profile, email: email, sub: sub);
    }

    var hasBranches = false;
    var currency = 'EGP';
    var businessType = 'retail';
    var settings = <String, dynamic>{};
    String? tenantCode;
    var engines = <String>[];
    var activities = <String>[];
    List<String>? modules;
    var needsActivity = false;
    var branches = <Branch>[];
    String? warehouseId;

    if (profile.tenantId != null) {
      final Map<String, dynamic>? t = await s
          .from('tenants')
          .select('has_branches,currency,is_active,business_type,settings,code,engines,activities,modules')
          .eq('id', profile.tenantId!)
          .maybeSingle();
      if (t != null && t['is_active'] == false) throw const AuthFailure('الشركة موقوفة');
      hasBranches = (t?['has_branches'] as bool?) ?? false;
      currency = (t?['currency'] as String?) ?? 'EGP';
      businessType = (t?['business_type'] as String?) ?? 'retail';
      settings = ((t?['settings'] as Map<dynamic, dynamic>?) ?? <dynamic, dynamic>{}).cast<String, dynamic>();
      tenantCode = t?['code'] as String?;
      engines = ((t?['engines'] as List<dynamic>?) ?? <dynamic>[]).cast<String>();
      activities = ((t?['activities'] as List<dynamic>?) ?? <dynamic>[]).cast<String>();
      modules = (t?['modules'] as List<dynamic>?)?.cast<String>();
      needsActivity = profile.role == Role.cfo && activities.isEmpty;

      final List<Map<String, dynamic>> b = await s
          .from('branches')
          .select('id,name')
          .eq('tenant_id', profile.tenantId!)
          .eq('is_active', true)
          .order('name');
      branches = b
          .map(Branch.fromJson)
          .where((Branch x) => !hasBranches || profile.role == Role.cfo || profile.branchIds.contains(x.id))
          .toList();

      final mine = (profile.role == Role.cashier || profile.role == Role.branchManager)
          ? (profile.branchIds.isNotEmpty ? profile.branchIds.first : (branches.isNotEmpty ? branches.first.id : null))
          : null;
      if (mine != null) {
        final List<Map<String, dynamic>> w = await s
            .from('warehouses')
            .select('id')
            .eq('branch_id', mine)
            .inFilter('kind', <String>['sales', 'branch'])
            .order('kind', ascending: false)
            .limit(1);
        warehouseId = w.isEmpty ? null : w.first['id'] as String?;
      }
    }

    final raw = sub == null
        ? null
        : Subscription.fromJson(<String, dynamic>{...sub.toJson(), 'base_state': sub.state.name});
    final ctx = refreshSub(SessionContext(
      profile: profile,
      email: email,
      hasBranches: hasBranches,
      businessType: businessType,
      settings: settings,
      tenantCode: tenantCode,
      branches: branches,
      warehouseId: warehouseId,
      currency: currency,
      sub: raw,
      engines: engines,
      needsActivity: needsActivity,
      activities: activities,
      modules: modules,
    ));
    await _prefs.setString(_ctxKey, jsonEncode(ctx.toJson()));
    return ctx;
  }

  // ---------------------------------------------------------------- الدخول
  /// دخول باسم مستخدم / رقم تليفون / إيميل + كلمة سر.
  Future<SessionContext> signIn(String login, String password) async {
    final String email;
    try {
      if (isUsernameLogin(login)) {
        final viaFn = await _signInViaUsername(login, password);
        if (viaFn != null) return viaFn;
      }
      email = loginToEmail(login);
    } on LoginFormatException catch (e) {
      throw AuthFailure(e.message);
    }
    try {
      await _db.auth.signInWithPassword(email: email, password: password);
    } on AuthException {
      throw const AuthFailure('بيانات الدخول غلط. لو أول مرة، ادخل بجوجل وحدد كلمة سر من «حسابي».');
    }
    final c = await loadContext(email);
    await _rememberPassword(email, password);
    return c;
  }

  Future<SessionContext?> _signInViaUsername(String login, String password) async {
    try {
      final res = await _db.functions.invoke(
        'login-username',
        body: <String, dynamic>{'username': login.trim().toLowerCase(), 'password': password},
      );
      final d = res.data;
      if (d is Map && d['refresh_token'] is String) {
        await _db.auth.setSession(d['refresh_token'] as String);
        final email = (d['email'] as String).toLowerCase();
        final c = await loadContext(email);
        await _rememberPassword(email, password, username: login.trim().toLowerCase());
        return c;
      }
    } on AuthFailure {
      rethrow;
    } catch (_) {/* نكمّل بالطريقة التانية */}
    return null;
  }

  /// دخول بجوجل (Supabase OAuth + PKCE). الجلسة بتوصل عن طريق authChanges.
  Future<void> signInWithGoogle() async {
    await _db.auth.signInWithOAuth(
      OAuthProvider.google,
      redirectTo: AppConfig.authRedirect,
      authScreenLaunchMode: LaunchMode.externalApplication,
    );
  }

  Future<void> signOut() async {
    try {
      await _db.auth.signOut();
    } catch (_) {/* أوفلاين */}
  }

  // ---------------------------------------------------------------- نسيت كلمة السر
  Future<void> resetStart(String email) async {
    final e = email.trim().toLowerCase();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(e)) throw const AuthFailure('اكتب إيميل صحيح');
    try {
      await _db.auth.signInWithOtp(email: e, shouldCreateUser: false);
    } on AuthException catch (x) {
      final m = x.message;
      throw AuthFailure(RegExp('rate|seconds|too many', caseSensitive: false).hasMatch(m)
          ? 'استنى شوية قبل ما تطلب كود تاني'
          : 'الإيميل ده مش مسجّل');
    }
  }

  Future<SessionContext> resetFinish(String email, String code, String password) async {
    final e = email.trim().toLowerCase();
    if (!validPassword(password)) throw const AuthFailure('كلمة السر 6 حروف على الأقل');
    try {
      await _db.auth.verifyOTP(email: e, token: code.replaceAll(RegExp(r'\s'), ''), type: OtpType.email);
    } on AuthException {
      throw const AuthFailure('الكود غلط أو انتهت صلاحيته');
    }
    await setMyPassword(e, password);
    return loadContext(e);
  }

  /// من «حسابي»: كلمة سر للدخول بالإيميل (أونلاين وأوفلاين).
  Future<void> setMyPassword(String email, String password) async {
    if (!validPassword(password)) throw const AuthFailure('كلمة السر 6 حروف على الأقل');
    try {
      await _db.auth.updateUser(UserAttributes(password: password));
    } on AuthException catch (x) {
      throw AuthFailure(x.message);
    }
    await _rememberPassword(email.toLowerCase(), password);
  }

  // ---------------------------------------------------------------- دخول أوفلاين
  Future<Map<String, dynamic>?> _readPin() async {
    final raw = await _secure.read(key: _pinKey);
    if (raw == null) return null;
    try {
      return (jsonDecode(raw) as Map<dynamic, dynamic>).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  Future<void> _rememberPassword(String email, String password, {String? username}) async {
    final old = await _readPin();
    final Object? prevUser = (old != null && old['email'] == email) ? old['username'] : null;
    final salt = newSalt();
    await _secure.write(
      key: _pinKey,
      value: jsonEncode(<String, dynamic>{
        'email': email,
        'salt': salt,
        'hash': hashPin(password, salt),
        'username': username ?? prevUser,
      }),
    );
  }

  Future<bool> hasOfflinePassword(String email) async =>
      (await _readPin())?['email'] == email.toLowerCase();

  Future<SessionContext> offlineLogin(String login, String password) async {
    final k = await _readPin();
    final c = _cached();
    String email;
    try {
      email = isUsernameLogin(login) && k?['username'] == login.trim().toLowerCase()
          ? k!['email'] as String
          : loginToEmail(login);
    } on LoginFormatException catch (e) {
      throw AuthFailure(e.message);
    }
    if (c == null || k == null || k['email'] != email || c.email.toLowerCase() != email) {
      throw const AuthFailure(
          'الدخول بدون إنترنت غير مفعّل على الجهاز ده. ادخل أونلاين مرة الأول وحدد كلمة سر من «حسابي».');
    }
    if (!canLoginOffline(c.role.wire)) throw const AuthFailure('الدخول بدون إنترنت غير متاح لهذا الحساب.');
    if (!verifyPin(password, k['salt'] as String, k['hash'] as String)) {
      throw const AuthFailure('كلمة السر غلط');
    }
    return refreshSub(c.copyWith(offline: true));
  }
}

final Provider<AuthRepository> authRepositoryProvider =
    Provider<AuthRepository>((Ref ref) => AuthRepository(ref.watch(sharedPrefsProvider)));
