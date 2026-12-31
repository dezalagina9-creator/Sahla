// إعدادات الأجهزة (مطابق لـ HwSettings في src/ui/hw.ts) محفوظة في SharedPreferences.
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sahla/core/localization/app_localizations.dart';

enum PrinterLink { system, bluetooth, network }

class HwSettings {
  const HwSettings({
    this.receiptWidth = 80,
    this.labelLang = 'TSPL',
    this.labelW = 40,
    this.labelH = 30,
    this.autoPrint = false,
    this.storeName = '',
    this.footer = 'شكراً لزيارتكم',
    this.link = PrinterLink.system,
    this.btAddress = '',
    this.btName = '',
    this.netHost = '',
    this.netPort = 9100,
    this.drawer = true,
    this.debounceMs = 800,
    this.multiItemRapid = true,
  });
  final int receiptWidth; // 58 | 80
  final String labelLang; // TSPL | ZPL
  final double labelW, labelH;
  final bool autoPrint;
  final String storeName, footer;
  final PrinterLink link;
  final String btAddress, btName, netHost;
  final int netPort;
  final bool drawer;
  final int debounceMs;
  final bool multiItemRapid;

  HwSettings copyWith({
    int? receiptWidth,
    String? labelLang,
    double? labelW,
    double? labelH,
    bool? autoPrint,
    String? storeName,
    String? footer,
    PrinterLink? link,
    String? btAddress,
    String? btName,
    String? netHost,
    int? netPort,
    bool? drawer,
    int? debounceMs,
    bool? multiItemRapid,
  }) =>
      HwSettings(
        receiptWidth: receiptWidth ?? this.receiptWidth,
        labelLang: labelLang ?? this.labelLang,
        labelW: labelW ?? this.labelW,
        labelH: labelH ?? this.labelH,
        autoPrint: autoPrint ?? this.autoPrint,
        storeName: storeName ?? this.storeName,
        footer: footer ?? this.footer,
        link: link ?? this.link,
        btAddress: btAddress ?? this.btAddress,
        btName: btName ?? this.btName,
        netHost: netHost ?? this.netHost,
        netPort: netPort ?? this.netPort,
        drawer: drawer ?? this.drawer,
        debounceMs: debounceMs ?? this.debounceMs,
        multiItemRapid: multiItemRapid ?? this.multiItemRapid,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'receiptWidth': receiptWidth,
        'labelLang': labelLang,
        'labelW': labelW,
        'labelH': labelH,
        'autoPrint': autoPrint,
        'storeName': storeName,
        'footer': footer,
        'link': link.name,
        'btAddress': btAddress,
        'btName': btName,
        'netHost': netHost,
        'netPort': netPort,
        'drawer': drawer,
        'debounceMs': debounceMs,
        'multiItemRapid': multiItemRapid,
      };

  factory HwSettings.fromJson(Map<String, dynamic> j) {
    const HwSettings d = HwSettings();
    return HwSettings(
      receiptWidth: (j['receiptWidth'] as num? ?? d.receiptWidth).toInt() == 58 ? 58 : 80,
      labelLang: j['labelLang'] == 'ZPL' ? 'ZPL' : 'TSPL',
      labelW: (j['labelW'] as num? ?? d.labelW).toDouble(),
      labelH: (j['labelH'] as num? ?? d.labelH).toDouble(),
      autoPrint: j['autoPrint'] == true,
      storeName: '${j['storeName'] ?? ''}',
      footer: '${j['footer'] ?? d.footer}',
      link: PrinterLink.values.firstWhere((PrinterLink l) => l.name == j['link'], orElse: () => PrinterLink.system),
      btAddress: '${j['btAddress'] ?? ''}',
      btName: '${j['btName'] ?? ''}',
      netHost: '${j['netHost'] ?? ''}',
      netPort: (j['netPort'] as num? ?? 9100).toInt(),
      drawer: j['drawer'] != false,
      debounceMs: (j['debounceMs'] as num? ?? 800).toInt(),
      multiItemRapid: j['multiItemRapid'] != false,
    );
  }
}

const String _k = 'sahla-hw';

class HwController extends StateNotifier<HwSettings> {
  HwController(this._p) : super(_load(_p));
  final SharedPreferences _p;

  static HwSettings _load(SharedPreferences p) {
    try {
      final raw = p.getString(_k);
      return raw == null ? const HwSettings() : HwSettings.fromJson((jsonDecode(raw) as Map<dynamic, dynamic>).cast<String, dynamic>());
    } catch (_) {
      return const HwSettings();
    }
  }

  Future<void> save(HwSettings s) async {
    state = s;
    await _p.setString(_k, jsonEncode(s.toJson()));
  }
}

final StateNotifierProvider<HwController, HwSettings> hwProvider =
    StateNotifierProvider<HwController, HwSettings>((Ref ref) => HwController(ref.watch(sharedPrefsProvider)));
