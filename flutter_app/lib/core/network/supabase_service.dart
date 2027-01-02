import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:sahla/core/config/app_config.dart';

/// تخزين الجلسة في Keychain / Keystore / Windows Credential Locker بدل التخزين العادي.
class SecureSessionStorage extends LocalStorage {
  const SecureSessionStorage();

  static const FlutterSecureStorage _s = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  static const String _k = 'sahla-session';

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() => _s.containsKey(key: _k);

  @override
  Future<String?> accessToken() => _s.read(key: _k);

  @override
  Future<void> persistSession(String persistSessionString) => _s.write(key: _k, value: persistSessionString);

  @override
  Future<void> removePersistedSession() => _s.delete(key: _k);
}

/// نقطة الدخول الوحيدة لـ Supabase (نفس المشروع والجداول والـ RPC بتاعة نسخة الويب).
abstract final class SupabaseService {
  static Future<void> init() => Supabase.initialize(
        url: AppConfig.supabaseUrl,
        anonKey: AppConfig.supabaseKey,
        authOptions: FlutterAuthClientOptions(
          authFlowType: AuthFlowType.pkce,
          localStorage: const SecureSessionStorage(),
        ),
      );

  static SupabaseClient get client => Supabase.instance.client;
}
