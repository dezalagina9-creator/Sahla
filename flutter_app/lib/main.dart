import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/network/supabase_service.dart';
import 'package:sahla/core/router/app_router.dart';
import 'package:sahla/core/storage/local_store.dart';
import 'package:sahla/core/sync/sync_engine.dart';
import 'package:sahla/core/theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  await SupabaseService.init();
  runApp(ProviderScope(
    overrides: <Override>[sharedPrefsProvider.overrideWithValue(prefs)],
    child: const SahlaApp(),
  ));
}

class SahlaApp extends ConsumerWidget {
  const SahlaApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = ref.watch(localeProvider);
    final router = ref.watch(routerProvider);
    // محرك المزامنة بيشتغل طول عمر التطبيق (بيبعت الطابور لما النت يرجع)
    ref.watch(_syncBootProvider);
    return MaterialApp.router(
      title: 'Sahla',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.system,
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      routerConfig: router,
    );
  }
}

final Provider<bool> _syncBootProvider = Provider<bool>((Ref ref) {
  ref.watch(appDatabaseProvider);
  ref.read(syncEngineProvider).start();
  return true;
});
