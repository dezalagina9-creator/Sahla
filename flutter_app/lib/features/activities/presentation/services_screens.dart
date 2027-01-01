// الخدمات والحجوزات (مطابق لـ Services.tsx): العملاء، الخدمات والأسعار، الحجوزات بمدفوعات، ومراجعة التقييمات.
// "الخدمات الجاهزة لنشاطك" (قوالب الأنشطة) في مرحلة 8 مع محرك الأنشطة الكامل.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/activities/data/activity_repository.dart';
import 'package:sahla/features/activities/presentation/act_common.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';

class SvcLabels {
  const SvcLabels(this.c, this.c1, this.b, this.b1, this.s);
  final String c, c1, b, b1, s;
  factory SvcLabels.of(String biz) => biz == 'health'
      ? const SvcLabels('المرضى', 'مريض', 'المواعيد', 'موعد', 'الخدمات والكشوفات')
      : biz == 'tourism'
          ? const SvcLabels('العملاء', 'عميل', 'الحجوزات', 'حجز', 'الرحلات والباقات')
          : const SvcLabels('العملاء', 'عميل', 'الحجوزات', 'حجز', 'الخدمات والأسعار');
}

const Map<String, String> _dk = <String, String>{'checkin': 'وصول', 'checkout': 'مغادرة', 'rooms': 'غرف', 'guests': 'نزلاء', 'device': 'الجهاز', 'problem': 'المشكلة', 'interest': 'اللي يهمه', 'budget': 'الميزانية', 'pay': 'الشراء', 'requests': 'طلبات خاصة'};
const Map<String, String> _st = <String, String>{'requested': 'طلب جديد من الدليل', 'booked': 'محجوز', 'done': 'تم', 'cancelled': 'ملغي', 'no_show': 'ما حضرش'};

// ------------------------------------------------------------------ العملاء
class SvcClientsScreen extends ConsumerStatefulWidget {
  const SvcClientsScreen({super.key});
  @override
  ConsumerState<SvcClientsScreen> createState() => _ClientsS();
}

class _ClientsS extends ConsumerState<SvcClientsScreen> with ActState<SvcClientsScreen> {
  late final ActivityRepository _repo;
  late final SvcLabels _l;
  List<Map<String, dynamic>> _rows = <Map<String, dynamic>>[];
  final TextEditingController _n = TextEditingController(), _p = TextEditingController(), _no = TextEditingController(), _q = TextEditingController();
  Timer? _deb;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(activityRepositoryProvider);
    _l = SvcLabels.of(ref.read(sessionContextProvider)!.businessType);
    unawaited(_load());
  }

  @override
  void dispose() {
    _deb?.cancel();
    for (final TextEditingController c in <TextEditingController>[_n, _p, _no, _q]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() => guard(() async {
        final List<Map<String, dynamic>> r = await _repo.svcClients(_q.text);
        if (mounted) setState(() => _rows = r);
      });

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.tr(_l.c))),
        body: ListView(padding: const EdgeInsets.all(14), children: <Widget>[
          SectionCard(
            title: '${context.tr('إضافة')} ${context.tr(_l.c1)}',
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
              labeledField(_n, context.tr('الاسم')),
              labeledField(_p, context.tr('التليفون'), ltr: true),
              labeledField(_no, context.tr('ملاحظات')),
              FilledButton(onPressed: () async {
                if (_n.text.trim().isEmpty) return say(context.tr('اكتب الاسم'), error: true);
                if (await guard(() => _repo.addSvcClient(_n.text, _p.text, _no.text))) {
                  _n.clear();
                  _p.clear();
                  _no.clear();
                  await _load();
                }
              }, child: Text('${context.tr('إضافة')} ${context.tr(_l.c1)}')),
            ]),
          ),
          TextField(controller: _q, decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: context.tr('بحث بالاسم')), onChanged: (_) {
            _deb?.cancel();
            _deb = Timer(const Duration(milliseconds: 250), _load);
          }),
          for (final Map<String, dynamic> c in _rows) ListTile(title: Text('${c['name']}'), subtitle: c['notes'] != null ? Text('${c['notes']}') : null, trailing: Text('${c['phone'] ?? ''}', textDirection: TextDirection.ltr)),
          if (_rows.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(context.tr('مفيش نتايج.'))),
        ]),
      );
}

// ------------------------------------------------------------------ الخدمات
class SvcServicesScreen extends ConsumerStatefulWidget {
  const SvcServicesScreen({super.key});
  @override
  ConsumerState<SvcServicesScreen> createState() => _ServicesS();
}

class _ServicesS extends ConsumerState<SvcServicesScreen> with ActState<SvcServicesScreen> {
  late final ActivityRepository _repo;
  late final SvcLabels _l;
  List<Map<String, dynamic>> _rows = <Map<String, dynamic>>[];
  final TextEditingController _n = TextEditingController(), _pr = TextEditingController(), _d = TextEditingController(text: '30');

  @override
  void initState() {
    super.initState();
    _repo = ref.read(activityRepositoryProvider);
    _l = SvcLabels.of(ref.read(sessionContextProvider)!.businessType);
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final TextEditingController c in <TextEditingController>[_n, _pr, _d]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() => guard(() async {
        final List<Map<String, dynamic>> r = await _repo.svcServices();
        if (mounted) setState(() => _rows = r);
      });

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.tr(_l.s))),
        body: ListView(padding: const EdgeInsets.all(14), children: <Widget>[
          SectionCard(
            title: context.tr('إضافة'),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
              labeledField(_n, context.tr('الاسم')),
              labeledField(_pr, context.tr('السعر'), num: true),
              labeledField(_d, context.tr('المدة (دقيقة)'), num: true),
              FilledButton(onPressed: () async {
                final int pr = toMinor(_pr.text.isEmpty ? '0' : _pr.text);
                if (_n.text.trim().isEmpty || pr < 0) return say(context.tr('اكتب اسم الخدمة وسعرًا صحيحًا غير سالب'), error: true);
                if (await guard(() => _repo.addSvcService(_n.text, pr, (int.tryParse(_d.text) ?? 30).clamp(5, 100000)))) {
                  _n.clear();
                  _pr.clear();
                  _d.text = '30';
                  await _load();
                }
              }, child: Text(context.tr('إضافة'))),
            ]),
          ),
          for (final Map<String, dynamic> s in _rows)
            Opacity(
              opacity: s['is_active'] == true ? 1 : .5,
              child: ListTile(
                title: Text('${s['name']}  (${numOf(s['duration_min']).toInt().clamp(5, 100000)} ${context.tr('د')})'),
                subtitle: Text(fmt(numOf(s['price']).toInt())),
                trailing: TextButton(onPressed: () async {
                  if (await guard(() => _repo.toggleSvcService('${s['id']}', s['is_active'] != true))) await _load();
                }, child: Text(s['is_active'] == true ? context.tr('إيقاف') : context.tr('تفعيل'))),
              ),
            ),
          if (_rows.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(context.tr('ضيف أول خدمة.'))),
        ]),
      );
}

// ------------------------------------------------------------------ الحجوزات
class SvcBookingsScreen extends ConsumerStatefulWidget {
  const SvcBookingsScreen({super.key});
  @override
  ConsumerState<SvcBookingsScreen> createState() => _BookingsS();
}

class _BookingsS extends ConsumerState<SvcBookingsScreen> with ActState<SvcBookingsScreen> {
  late final ActivityRepository _repo;
  late final SessionContext _ctx;
  late final SvcLabels _l;
  DateTime _day = DateTime.now();
  bool _reqOnly = false;
  List<Map<String, dynamic>> _rows = <Map<String, dynamic>>[], _cls = <Map<String, dynamic>>[], _svs = <Map<String, dynamic>>[], _reviews = <Map<String, dynamic>>[];
  String _client = '', _service = '', _method = 'cash';
  DateTime _at = DateTime.now();
  final TextEditingController _paid = TextEditingController(), _notes = TextEditingController();
  String _bookKey = ActivityRepository.newKey(), _payKey = ActivityRepository.newKey();
  final Map<String, String> _payKeys = <String, String>{};

  bool get _mod => <String>['cfo', 'branch_manager'].contains(_ctx.profile.role.wire);

  @override
  void initState() {
    super.initState();
    _repo = ref.read(activityRepositoryProvider);
    _ctx = ref.read(sessionContextProvider)!;
    _l = SvcLabels.of(_ctx.businessType);
    unawaited(_boot());
  }

  @override
  void dispose() {
    _paid.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _boot() async {
    await guard(() async {
      final List<Map<String, dynamic>> c = await _repo.svcClients(''), s = await _repo.svcServices(activeOnly: true);
      if (mounted) setState(() {
        _cls = c;
        _svs = s;
      });
    });
    await _load();
    await _loadReviews();
  }

  Future<void> _load() => guard(() async {
        final List<Map<String, dynamic>> r = await _repo.bookings(day: _day, requestedOnly: _reqOnly);
        if (mounted) setState(() => _rows = r);
      });

  Future<void> _loadReviews() async {
    if (!_mod) return;
    try {
      final List<Map<String, dynamic>> r = await _repo.pendingReviews();
      if (mounted) setState(() => _reviews = r);
    } catch (_) {}
  }

  Map<String, dynamic>? get _sv => _svs.where((Map<String, dynamic> s) => s['id'] == _service).firstOrNull;

  Future<void> _add() async {
    final Map<String, dynamic>? sv = _sv;
    final int pd = toMinor(_paid.text.isEmpty ? '0' : _paid.text);
    if (_client.isEmpty) return say('${context.tr('اختار')} ${context.tr(_l.c1)}', error: true);
    if (sv == null) return say(context.tr('اختار الخدمة'), error: true);
    if (pd < 0) return say(context.tr('المدفوع غير صحيح'), error: true);
    if (pd > numOf(sv['price'])) return say(context.tr('المدفوع أكبر من سعر الخدمة'), error: true);
    if (await guard(() => _repo.createBooking(client: _client, service: '${sv['id']}', at: _at, notes: _notes.text, paid: pd, method: _method, key: _bookKey, payKey: _payKey))) {
      _bookKey = ActivityRepository.newKey();
      _payKey = ActivityRepository.newKey();
      say(context.tr('تم إنشاء الحجز وتسجيل الدفعة المقدمة محاسبيًا.'));
      _paid.clear();
      _notes.clear();
      setState(() => _day = _at);
      await _load();
    }
  }

  Future<void> _setStatus(String id, String s) async {
    if (await guard(() => _repo.setBookingStatus(id, s))) say(context.tr('تم تحديث حالة الحجز وترحيل القيد عند اكتمال الخدمة.'));
    await _load();
  }

  Future<void> _pay(Map<String, dynamic> b) async {
    final TextEditingController amt = TextEditingController();
    String method = 'cash';
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext dc) => StatefulBuilder(
        builder: (BuildContext dc, void Function(void Function()) set) => AlertDialog(
          title: Text(dc.tr('تسجيل دفعة')),
          content: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
            labeledField(amt, dc.tr('المبلغ المدفوع الآن'), num: true),
            dropdown<String>(dc, label: dc.tr('وسيلة الدفع'), value: method, items: <DropdownMenuItem<String>>[DropdownMenuItem<String>(value: 'cash', child: Text(dc.tr('نقدي'))), DropdownMenuItem<String>(value: 'bank', child: Text(dc.tr('تحويل بنكي'))), DropdownMenuItem<String>(value: 'wallet', child: Text(dc.tr('محفظة')))], onChanged: (String? v) => set(() => method = v ?? 'cash')),
          ]),
          actions: <Widget>[TextButton(onPressed: () => Navigator.pop(dc, false), child: Text(dc.tr('إلغاء'))), FilledButton(onPressed: () => Navigator.pop(dc, true), child: Text(dc.tr('تسجيل')))],
        ),
      ),
    );
    final int v = toMinor(amt.text.isEmpty ? '0' : amt.text);
    amt.dispose();
    if (ok != true || v <= 0) return;
    final String id = '${b['id']}', key = _payKeys.putIfAbsent(id, ActivityRepository.newKey);
    if (await guard(() => _repo.recordBookingPayment(id, v, method, key), lock: true)) {
      _payKeys.remove(id);
      say(context.tr('تم تسجيل الدفعة وترحيلها محاسبيًا.'));
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> act = _rows.where((Map<String, dynamic> r) => r['status'] != 'cancelled').toList();
    final int total = act.fold<int>(0, (int a, Map<String, dynamic> r) => a + numOf(r['price']).toInt()), got = act.fold<int>(0, (int a, Map<String, dynamic> r) => a + numOf(r['paid']).toInt());
    return Scaffold(
      appBar: AppBar(title: Text(context.tr(_l.b))),
      body: ListView(padding: const EdgeInsets.all(14), children: <Widget>[
        if (_mod && _reviews.isNotEmpty)
          SectionCard(
            title: '${context.tr('تقييمات الحجوزات بانتظار المراجعة')} (${_reviews.length})',
            child: Column(children: <Widget>[
              for (final Map<String, dynamic> r in _reviews)
                ListTile(
                  dense: true,
                  title: Text('${r['booking_title']} · ${r['customer_name'] ?? context.tr('عميل')} · ${r['rating']} ★'),
                  subtitle: Text('${r['body'] ?? ''}'),
                  trailing: Wrap(children: <Widget>[
                    TextButton(onPressed: busy ? null : () async {
                      if (await guard(() => _repo.manageReview('${r['id']}', 'published'), lock: true)) say(context.tr('تم نشر التقييم.'));
                      await _loadReviews();
                    }, child: Text(context.tr('نشر'))),
                    TextButton(onPressed: busy ? null : () async {
                      if (await guard(() => _repo.manageReview('${r['id']}', 'rejected'), lock: true)) say(context.tr('تم رفض التقييم.'));
                      await _loadReviews();
                    }, child: Text(context.tr('رفض'))),
                  ]),
                ),
            ]),
          ),
        SectionCard(
          title: '${context.tr('حجز')} ${context.tr(_l.b1)}',
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            dropdown<String>(context, label: context.tr(_l.c1), value: _client, items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> c in _cls) DropdownMenuItem<String>(value: '${c['id']}', child: Text('${c['name']}'))], onChanged: (String? v) => setState(() => _client = v ?? '')),
            dropdown<String>(context, label: context.tr('الخدمة'), value: _service, items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> s in _svs) DropdownMenuItem<String>(value: '${s['id']}', child: Text('${s['name']}'))], onChanged: (String? v) => setState(() => _service = v ?? '')),
            if (_sv != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('${context.tr('سعر الخدمة')}: ${fmt(numOf(_sv!['price']).toInt(), _ctx.currency)}')),
            ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text('${_at.year}/${_at.month}/${_at.day}  ${_at.hour.toString().padLeft(2, '0')}:${_at.minute.toString().padLeft(2, '0')}'), trailing: const Icon(Icons.event), onTap: () async {
              final DateTime? d = await showDatePicker(context: context, initialDate: _at, firstDate: DateTime.now().subtract(const Duration(days: 30)), lastDate: DateTime.now().add(const Duration(days: 730)));
              if (d == null || !mounted) return;
              final TimeOfDay? t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_at));
              if (t != null) setState(() => _at = DateTime(d.year, d.month, d.day, t.hour, t.minute));
            }),
            labeledField(_paid, context.tr('مدفوع مقدمًا'), num: true),
            dropdown<String>(context, label: context.tr('وسيلة الدفع'), value: _method, items: <DropdownMenuItem<String>>[DropdownMenuItem<String>(value: 'cash', child: Text(context.tr('نقدي'))), DropdownMenuItem<String>(value: 'bank', child: Text(context.tr('تحويل بنكي'))), DropdownMenuItem<String>(value: 'wallet', child: Text(context.tr('محفظة')))], onChanged: (String? v) => setState(() => _method = v ?? 'cash')),
            labeledField(_notes, context.tr('ملاحظات')),
            FilledButton(onPressed: _add, child: Text('${context.tr('حجز')} ${context.tr(_l.b1)}')),
            if (_cls.isEmpty) Text('${context.tr('ضيف')} ${context.tr(_l.c)} ${context.tr('الأول من شاشتها، والخدمات من شاشة الخدمات.')}'),
          ]),
        ),
        Row(children: <Widget>[
          Expanded(child: OutlinedButton.icon(icon: const Icon(Icons.calendar_today), label: Text('${_day.year}/${_day.month}/${_day.day}'), onPressed: _reqOnly ? null : () async {
            final DateTime? d = await showDatePicker(context: context, initialDate: _day, firstDate: DateTime(2020), lastDate: DateTime(2100));
            if (d != null) {
              setState(() => _day = d);
              await _load();
            }
          })),
          const SizedBox(width: 8),
          FilterChip(label: Text(context.tr('كل الطلبات الجديدة')), selected: _reqOnly, onSelected: (bool v) {
            setState(() => _reqOnly = v);
            _load();
          }),
        ]),
        Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text('${context.tr('الإجمالي')} ${fmt(total)} · ${context.tr('المدفوع')} ${fmt(got)} · ${context.tr('المتبقي')} ${fmt(total - got)}', style: const TextStyle(fontWeight: FontWeight.w700))),
        for (final Map<String, dynamic> b in _rows) _row(context, b),
        if (_rows.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text('${context.tr('مفيش')} ${context.tr(_l.b)} ${context.tr('في اليوم ده.')}')),
      ]),
    );
  }

  Widget _row(BuildContext context, Map<String, dynamic> b) {
    final String st = '${b['status']}';
    final DateTime? t = DateTime.tryParse('${b['starts_at']}')?.toLocal();
    final Map<String, dynamic> det = b['details'] is Map ? Map<String, dynamic>.from(b['details'] as Map) : <String, dynamic>{};
    final int price = numOf(b['price']).toInt(), paid = numOf(b['paid']).toInt();
    return Opacity(
      opacity: st == 'cancelled' ? .5 : 1,
      child: Card(
        elevation: 0,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Text('${t == null ? '' : _reqOnly ? dateStr(t.toIso8601String()) : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}'}  ${(b['svc_clients'] as Map?)?['name'] ?? '—'} · ${b['title']}', style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(context.tr(_st[st] ?? st), style: TextStyle(color: st == 'requested' ? Colors.green : null)),
            if (st == 'requested' && b['notes'] != null) Text('${b['notes']}'),
            if (det.isNotEmpty) Text(det.entries.map((MapEntry<String, dynamic> e) => '${context.tr(_dk[e.key] ?? e.key)}: ${e.value}').join(' · ')),
            if (b['pay_status'] == 'paid') Text('${context.tr('تم سداد العربون')} (${fmt(numOf(b['amount_due']).toInt())})', style: const TextStyle(color: Colors.green)),
            if (b['pay_status'] == 'unpaid') Text('${context.tr('عربون مطلوب')} ${fmt(numOf(b['amount_due']).toInt())} (${context.tr('لسه ما اتدفعش')})'),
            Text('${fmt(paid)} / ${fmt(price)}'),
            Wrap(spacing: 6, children: <Widget>[
              if (paid < price && <String>['booked', 'done'].contains(st)) OutlinedButton(onPressed: busy ? null : () => _pay(b), child: Text(context.tr('دفع'))),
              if (st == 'requested') ...<Widget>[FilledButton(onPressed: () => _setStatus('${b['id']}', 'booked'), child: Text(context.tr('تأكيد'))), TextButton(onPressed: () => _setStatus('${b['id']}', 'cancelled'), child: Text(context.tr('رفض')))],
              if (st == 'booked') ...<Widget>[OutlinedButton(onPressed: () => _setStatus('${b['id']}', 'done'), child: Text(context.tr('تم'))), TextButton(onPressed: () => _setStatus('${b['id']}', 'no_show'), child: Text(context.tr('ما حضرش'))), TextButton(onPressed: () => _setStatus('${b['id']}', 'cancelled'), child: Text(context.tr('إلغاء')))],
            ]),
          ]),
        ),
      ),
    );
  }
}
