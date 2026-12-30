import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sahla/core/localization/en_dictionary.dart';

/// نفس نظام الويب: المفتاح هو النص العربي والقيمة هي الإنجليزي. النص اللي مالوش ترجمة بيظهر عربي زي ما هو.
class AppLocalizations {
  const AppLocalizations(this.locale);
  final Locale locale;

  static const List<Locale> supportedLocales = <Locale>[Locale('ar'), Locale('en')];
  static const LocalizationsDelegate<AppLocalizations> delegate = _AppLocalizationsDelegate();

  bool get isArabic => locale.languageCode == 'ar';
  TextDirection get direction => isArabic ? TextDirection.rtl : TextDirection.ltr;

  String tr(String ar) => isArabic ? ar : (kEnglishDictionary[ar] ?? ar);

  static AppLocalizations of(BuildContext context) =>
      Localizations.of<AppLocalizations>(context, AppLocalizations) ?? const AppLocalizations(Locale('ar'));
}

class _AppLocalizationsDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();
  @override
  bool isSupported(Locale locale) => locale.languageCode == 'ar' || locale.languageCode == 'en';
  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture<AppLocalizations>(AppLocalizations(locale));
  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

extension TrContext on BuildContext {
  /// ترجمة نص عربي حسب لغة التطبيق الحالية.
  String tr(String ar) => AppLocalizations.of(this).tr(ar);
  bool get isArabic => AppLocalizations.of(this).isArabic;
}

const String _kLangKey = 'nodeva-lang';

/// لغة التطبيق (الافتراضي عربي) — بتتحفظ على الجهاز، وبتبدّل الاتجاه RTL/LTR فورًا.
class LocaleController extends StateNotifier<Locale> {
  LocaleController(this._prefs)
      : super(Locale(_prefs.getString(_kLangKey) == 'en' ? 'en' : 'ar'));
  final SharedPreferences _prefs;

  Future<void> set(Locale l) async {
    state = Locale(l.languageCode == 'en' ? 'en' : 'ar');
    await _prefs.setString(_kLangKey, state.languageCode);
  }

  Future<void> toggle() => set(state.languageCode == 'ar' ? const Locale('en') : const Locale('ar'));
}

final Provider<SharedPreferences> sharedPrefsProvider =
    Provider<SharedPreferences>((Ref ref) => throw UnimplementedError('override في main()'));

final StateNotifierProvider<LocaleController, Locale> localeProvider =
    StateNotifierProvider<LocaleController, Locale>(
        (Ref ref) => LocaleController(ref.watch(sharedPrefsProvider)));
