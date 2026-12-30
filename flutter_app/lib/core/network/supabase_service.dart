import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:sahla/core/config/app_config.dart';

/// تخزين الجلسة في Keychain / Keystore / Windows Credential Locker بدل التخزين العادي.
class SecureSessionStorage extends LocalStorage {
  SecureSessionStorage()
      : super(
          initialize: () async {},
          hasAccessToken: () => _s.containsKey(key: _k),
          accessToken: () => _s.read(key: _k),
          persistSession: (String v) => _s.write(key: _k, value: v),
          removePersistedSession: () => _s.delete(key: _k),
        );

  static const FlutterSecureStorage _s = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  static const String _k = 'sahla-session';
}

/// نقطة الدخول الوحيدة لـ Supabase (نفس المشروع والجداول والـ RPC بتاعة نسخة الويب).
abstract final class SupabaseService {
  static Future<void> init() => Supabase.initialize(
        url: AppConfig.supabaseUrl,
        anonKey: AppConfig.supabaseKey,
        authOptions: FlutterAuthClientOptions(
          authFlowType: AuthFlowType.pkce,
          localStorage: SecureSessionStorage(),
        ),
      );

  static SupabaseClient get client => Supabase.instance.client;
}
