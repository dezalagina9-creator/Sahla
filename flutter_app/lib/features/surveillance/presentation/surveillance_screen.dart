// الرقابة الذكية: تسجيل الكاميرات ومراجعة الوقائع — مطابق لـ Surveillance.tsx.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/activities/presentation/act_common.dart';
import 'package:sahla/features/admin/data/admin_repository.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';

const List<(String, String)> kSurveillanceRules = <(String, String)>[
  ('theft_suspicion', 'اشتباه إخفاء منتج'),
  ('hygiene', 'نظافة المكان'),
  ('food_spill', 'طعام على الأرض'),
  ('ppe', 'معدات الوقاية'),
  ('sleeping', 'نوم أو خمول'),
  ('restricted_area', 'دخول منطقة ممنوعة'),
  ('crowding', 'ازدحام وعد أشخاص'),
  ('queue', 'طوابير طويلة'),
];
const Map<String, String> _statusName = <String, String>{'open': 'يحتاج مراجعة', 'acknowledged': 'تم الاستلام', 'resolved': 'تمت المراجعة', 'false_positive': 'إنذار غير صحيح'};
const Map<String, String> _severityName = <String, String>{'low': 'منخفض', 'medium': 'متوسط', 'high': 'مرتفع', 'critical': 'حرج'};

String _eventName(String k) {
  for (final (String, String) r in kSurveillanceRules) {
    if (r.$1 == k) return r.$2;
  }
  return k;
}

class SurveillanceScreen extends ConsumerStatefulWidget {
  const SurveillanceScreen({super.key});
  @override
  ConsumerState<SurveillanceScreen> createState() => _SurvState();
}

class _SurvState extends ConsumerState<SurveillanceScreen> with ActState<SurveillanceScreen> {
  late AdminRepository _repo;
  late SessionContext _ctx;
  String _branch = '';
  List<Map<String, dynamic>> _cams = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _events = <Map<String, dynamic>>[];
  Timer? _timer;
  String _protocol = 'onvif';
  final Set<String> _rules = <String>{'theft_suspicion'};
  final TextEditingController _name = TextEditingController();
  final TextEditingController _host = TextEditingController();
  final TextEditingController _port = TextEditingController(text: '554');
  final TextEditingController _channel = TextEditingController();
  final TextEditingController _loc = TextEditingController();

  @override
  void initState() {
    super.initState();
    _repo = ref.read(adminRepositoryProvider)!;
    _ctx = ref.read(sessionContextProvider)!;
    _branch = _ctx.profile.branchIds.isNotEmpty ? _ctx.profile.branchIds.first : (_ctx.branches.isNotEmpty ? _ctx.branches.first.id : '');
    _load();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final TextEditingController c in <TextEditingController>[_name, _host, _port, _channel, _loc]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    if (_branch.isEmpty) return;
    try {
      final List<Map<String, dynamic>> a = await _repo.cameras(_branch);
      final List<Map<String, dynamic>> b = await _repo.events(_branch);
      if (mounted) setState(() {
        _cams = a;
        _events = b;
      });
    } catch (_) {/* نحاول في الدورة الجاية */}
  }

  Future<void> _add() async {
    if (_branch.isEmpty) return say('اختار الفرع أولاً', error: true);
    if (_name.text.trim().isEmpty || _host.text.trim().isEmpty) return say('اكتب اسم الكاميرا وعنوان الشبكة', error: true);
    final int? port = int.tryParse(_port.text.trim());
    if (port == null || port < 1 || port > 65535) return say('رقم المنفذ غير صحيح', error: true);
    final int? ch = _channel.text.trim().isEmpty ? null : int.tryParse(_channel.text.trim());
    if (_channel.text.trim().isNotEmpty && (ch == null || ch < 1)) return say('رقم القناة يجب أن يكون رقمًا موجبًا', error: true);
    if (await guard(() => _repo.addCamera(<String, dynamic>{'branch_id': _branch, 'name': _name.text.trim(), 'protocol': _protocol, 'host': _host.text.trim(), 'port': port, 'channel_no': ch, 'location_label': _loc.text.trim().isEmpty ? null : _loc.text.trim(), 'enabled_rules': _rules.toList()}), lock: true)) {
      say('تم تسجيل الجهاز وبانتظار وسيط الربط المحلي');
      _name.clear();
      _host.clear();
      _channel.clear();
      _loc.clear();
      _port.text = '554';
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final int online = _cams.where((Map<String, dynamic> c) => c['connection_state'] == 'online').length;
    final int open = _events.where((Map<String, dynamic> e) => e['status'] == 'open').length;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('الرقابة الذكية والكاميرات'))),
      body: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
        if (_ctx.branches.length > 1)
          dropdown<String>(context, label: context.tr('الفرع'), value: _branch, items: _ctx.branches.map((Branch b) => DropdownMenuItem<String>(value: b.id, child: Text(b.name))).toList(), onChanged: (String? v) {
            setState(() => _branch = v ?? _branch);
            _load();
          }),
        SectionCard(title: context.tr('لوحة حالة المراقبة'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Text('${context.tr('الكاميرات')} ${_cams.length} · ${context.tr('المتصلة')} $online · ${context.tr('الوقائع المفتوحة')} $open', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(context.tr('البث والتحليل لا يعملان بمجرد تسجيل الكاميرا؛ يلزم تثبيت Sahla Gateway داخل شبكة الفرع وربطه بـ DVR/NVR أو كاميرات IP.'), style: const TextStyle(fontSize: 12)),
          const SizedBox(height: 4),
          Text(context.tr('تنبيه مهم: أي واقعة مثل الاشتباه في إخفاء منتج هي مؤشر للمراجعة البشرية وليست إثباتاً أو اتهاماً. لا يوجد هنا تعرّف على الوجوه أو إثبات هوية الأشخاص. التسجيل الأصلي يظل على جهاز DVR/NVR المحلي.'), style: const TextStyle(fontSize: 12)),
        ])),
        SectionCard(title: context.tr('تسجيل كاميرا / قناة DVR'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          labeledField(_name, context.tr('اسم الكاميرا')),
          dropdown<String>(context, label: context.tr('البروتوكول'), value: _protocol, items: const <DropdownMenuItem<String>>[DropdownMenuItem<String>(value: 'onvif', child: Text('ONVIF')), DropdownMenuItem<String>(value: 'rtsp', child: Text('RTSP')), DropdownMenuItem<String>(value: 'dvr_channel', child: Text('DVR/NVR'))], onChanged: (String? v) => setState(() => _protocol = v ?? 'onvif')),
          labeledField(_host, context.tr('IP أو اسم الجهاز داخل الشبكة'), ltr: true),
          Row(children: <Widget>[Expanded(child: labeledField(_port, 'Port', num: true, ltr: true)), const SizedBox(width: 8), Expanded(child: labeledField(_channel, context.tr('رقم القناة'), num: true, ltr: true))]),
          labeledField(_loc, context.tr('الموقع داخل الفرع')),
          Text(context.tr('قواعد التحليل'), style: const TextStyle(fontWeight: FontWeight.w700)),
          for (final (String, String) r in kSurveillanceRules) CheckboxListTile(dense: true, value: _rules.contains(r.$1), title: Text(context.tr(r.$2)), onChanged: (bool? v) => setState(() => v == true ? _rules.add(r.$1) : _rules.remove(r.$1))),
          FilledButton(onPressed: busy ? null : _add, child: Text(context.tr('حفظ الكاميرا'))),
        ])),
        SectionCard(title: context.tr('الأجهزة المسجلة'), child: Column(children: <Widget>[
          if (_cams.isEmpty) Text(context.tr('مفيش كاميرات متسجلة. أضف أول كاميرا من النموذج اللي فوق.')),
          for (final Map<String, dynamic> c in _cams)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('${c['name']} · ${c['host']}:${c['port']}', textDirection: TextDirection.ltr),
              subtitle: Text('${c['connection_state'] ?? ''}'),
              trailing: TextButton(
                  onPressed: () async {
                    await guard(() => _repo.setCameraEnabled('${c['id']}', c['is_enabled'] != true));
                    await _load();
                  },
                  child: Text(context.tr(c['is_enabled'] == true ? 'إيقاف' : 'تفعيل'))),
            ),
        ])),
        SectionCard(title: context.tr('التنبيهات والوقائع'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          if (_events.isEmpty) Text(context.tr('مفيش وقائع لسه.')),
          for (final Map<String, dynamic> e in _events) _eventCard(context, e),
        ])),
      ]),
    );
  }

  Widget _eventCard(BuildContext context, Map<String, dynamic> e) {
    final DateTime? at = DateTime.tryParse('${e['occurred_at']}')?.toLocal();
    final num? conf = e['confidence'] as num?;
    final String ev = '${e['evidence_ref'] ?? ''}';
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: <Widget>[
            Text('${context.tr(_eventName('${e['event_type']}'))} · ${context.tr(_severityName['${e['severity']}'] ?? '${e['severity']}')}', style: const TextStyle(fontWeight: FontWeight.w700)),
            Chip(label: Text(context.tr(_statusName['${e['status']}'] ?? '${e['status']}')), visualDensity: VisualDensity.compact),
          ]),
          if ('${e['summary'] ?? ''}'.isNotEmpty) Text('${e['summary']}'),
          Text('${at == null ? '' : '${dateStr(at)} ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}'} · ${context.tr('درجة النموذج')} ${conf == null ? '—' : '${(conf * 100).round()}%'} · ${context.tr('ليست نسبة تأكيد للواقعة')}', style: const TextStyle(fontSize: 11)),
          if (ev.isNotEmpty) TextButton(onPressed: () => launchUrl(Uri.parse(ev), mode: LaunchMode.externalApplication), child: Text(context.tr('فتح الدليل'))),
          if (e['status'] == 'open')
            Wrap(spacing: 6, children: <Widget>[
              for (final (String, String) a in const <(String, String)>[('acknowledged', 'استلام'), ('false_positive', 'إنذار خاطئ'), ('resolved', 'إغلاق')])
                OutlinedButton(
                    onPressed: () async {
                      await guard(() => _repo.reviewEvent('${e['id']}', _branch, a.$1));
                      await _load();
                    },
                    child: Text(context.tr(a.$2))),
            ]),
        ]),
      ),
    );
  }
}
