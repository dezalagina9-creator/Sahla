// واجهة العميل للمتجر: فرع، كتالوج، سلة، دفع، تتبع، QR تأكيد الاستلام، تحويل، مرتجع، تقييم، جملة — مطابق لـ StoreFront.tsx.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/logic/store.dart';
import 'package:sahla/core/network/supabase_service.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/activities/presentation/act_common.dart';
import 'package:sahla/features/pos/presentation/widgets/camera_scanner.dart';
import 'package:sahla/features/store/data/store_repository.dart';

class CustomerStoreScreen extends ConsumerStatefulWidget {
  const CustomerStoreScreen({super.key, required this.tenantId, this.title});
  final String tenantId;
  final String? title;
  @override
  ConsumerState<CustomerStoreScreen> createState() => _S();
}

class _S extends ConsumerState<CustomerStoreScreen> with ActState<CustomerStoreScreen> {
  late final StoreRepository _repo = StoreRepository(widget.tenantId);
  final String _visitor = const Uuid().v4(), _session = const Uuid().v4();
  SharedPreferences? _sp;
  List<StoreBranchInfo> _branches = <StoreBranchInfo>[];
  StoreBranchInfo? _branch;
  List<StoreProduct> _catalog = <StoreProduct>[];
  final Map<String, double> _cart = <String, double>{};
  Map<String, dynamic>? _methods, _acct;
  String _pay = 'cod', _wholesale = 'not_requested', _search = '';
  bool _delivery = false, _loading = true;
  String? _token, _track;
  Map<String, dynamic>? _order;
  String? _requestSig, _requestKey, _qrToken, _confirmSession;
  int _scannedAt = 0;
  Timer? _t;
  final TextEditingController _phone = TextEditingController(), _name = TextEditingController(), _addr = TextEditingController(), _ref = TextEditingController(), _reason = TextEditingController(), _review = TextEditingController(), _company = TextEditingController(), _tax = TextEditingController();
  String _tmethod = 'instapay';
  int _rating = 5;
  final Map<String, double> _retQty = <String, double>{};

  User? get _user => SupabaseService.client.auth.currentUser;
  String get _k => 'sahla-store-${widget.tenantId}';

  @override
  void initState() {
    super.initState();
    _init();
    _t = Timer.periodic(const Duration(seconds: 5), (_) => _refreshOrder());
  }

  @override
  void dispose() {
    _t?.cancel();
    for (final TextEditingController c in <TextEditingController>[_phone, _name, _addr, _ref, _reason, _review, _company, _tax]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _init() async {
    _sp = await SharedPreferences.getInstance();
    _token = _sp!.getString('$_k-customer');
    _track = _sp!.getString('$_k-track');
    _phone.text = _sp!.getString('$_k-phone') ?? '';
    _name.text = _user?.userMetadata?['name'] as String? ?? '';
    await guard(() async {
      final List<Map<String, dynamic>> b = await _repo.branches();
      final Map<String, dynamic> m = await _repo.paymentMethods();
      _branches = b.map(StoreBranchInfo.fromJson).toList();
      _methods = m;
      if (_branches.length == 1) await _pickBranch(_branches.first);
      if (_user != null) _wholesale = await _repo.wholesaleStatus();
    });
    if (_track != null) await _refreshOrder();
    unawaited(_repo.trackEvent('visit', visitor: _visitor, session: _session));
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _pickBranch(StoreBranchInfo b) async {
    _branch = b;
    _cart.clear();
    _delivery = b.deliveryEnabled && !b.pickupEnabled;
    await guard(() async {
      final List<Map<String, dynamic>> c = await _repo.branchCatalog(b.id);
      Map<String, dynamic>? a;
      try {
        a = await _repo.transferAccount(b.id);
      } catch (_) {}
      if (mounted) setState(() {
        _catalog = c.map(StoreProduct.fromJson).toList();
        _acct = a;
        _pay = 'cod';
      });
    });
  }

  Future<void> _refreshOrder() async {
    final String? t = _track;
    if (t == null) return;
    try {
      final Map<String, dynamic> o = await _repo.track(t);
      if (mounted && o.isNotEmpty) setState(() => _order = o);
    } catch (_) {}
  }

  bool get _isWholesale => _wholesale == 'approved';
  List<CartLine> get _lines => cartLines(_catalog, _cart, wholesale: _isWholesale);

  Future<String> _ensureToken() async {
    final String? cur = _token;
    final String tok = await _repo.customerToken(_phone.text, _name.text.isEmpty ? null : _name.text);
    if (cur != tok) {
      _token = tok;
      await _sp?.setString('$_k-customer', tok);
    }
    await _sp?.setString('$_k-phone', _phone.text);
    return tok;
  }

  Future<void> _place() async {
    final StoreBranchInfo? b = _branch;
    final List<CartLine> lines = _lines;
    final String? err = checkoutError(branch: b, lines: lines, signedIn: _user != null, phone: _phone.text, delivery: _delivery, address: _addr.text);
    if (err != null) return say(err, error: true);
    if (!availablePayments(_methods, _acct, b!.id).contains(_pay)) return say('طريقة الدفع دي مش متاحة للفرع ده.', error: true);
    final String sig = '${b.id}|$_delivery|${_addr.text.trim()}|${_phone.text}|$_pay|${lines.map((CartLine l) => '${l.product.id}:${l.qty}').join(',')}';
    final String key = _requestSig == sig ? _requestKey! : _repo.newRequestKey();
    _requestSig = sig;
    _requestKey = key;
    String? gateway;
    await guard(() async {
      final String tok = await _ensureToken();
      final String track = await _repo.placeOrder(token: tok, delivery: _delivery, address: _addr.text, items: <Map<String, dynamic>>[for (final CartLine l in lines) <String, dynamic>{'id': l.product.id, 'qty': l.qty}], branchId: b.id, requestKey: key);
      if (_pay == 'manual_transfer') await _repo.setManualTransfer(track, tok);
      _requestSig = null;
      _track = track;
      await _sp?.setString('$_k-track', track);
      if (mounted) setState(() {
        _cart.clear();
        _order = null;
      });
      if (_pay == 'kashier' || _pay == 'paymob') gateway = _pay;
      say('تم استلام طلبك. تابع حالته من هنا.');
      await _refreshOrder();
    }, lock: true);
    if (gateway != null) await _openGateway(gateway!);
    if (mounted) setState(() => _pay = 'cod');
  }

  Future<void> _openGateway(String g) async {
    final String? t = _track;
    if (t == null) return;
    await guard(() async {
      final String url = await _repo.checkoutUrl(t, g, 'https://sahla.app/store-return');
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    });
  }

  Future<void> _onQr(String v) async {
    final String tok = v.trim();
    if (!validDeliveryToken(tok)) return say('رمز QR مش صالح.', error: true);
    await guard(() async {
      final String s = await _repo.startDeliveryConfirmation(_track!, _token!, tok);
      if (mounted) setState(() {
        _qrToken = tok;
        _confirmSession = s;
        _scannedAt = DateTime.now().millisecondsSinceEpoch;
      });
      say('اتقرأ رمز المندوب. راجع الطلب قبل التأكيد.');
      Future<void>.delayed(const Duration(seconds: 5), () {
        if (mounted) setState(() {});
      });
    });
  }

  Future<void> _confirmDelivery() async {
    if (_qrToken == null || !isDeliveryReviewReady(_scannedAt, DateTime.now().millisecondsSinceEpoch)) return say('استنى ثواني وراجع الطلب الأول.', error: true);
    await guard(() async {
      final Map<String, dynamic> r = await _repo.confirmDelivery(_track!, _token!, _confirmSession!);
      _qrToken = null;
      _confirmSession = null;
      _scannedAt = 0;
      say(r['settlement_status'] == 'release_requested' ? 'تم تأكيد الاستلام وتسجيل طلب تحرير المستحقات.' : 'تم تأكيد استلام الطلب.');
      await _refreshOrder();
    }, lock: true);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return Scaffold(appBar: AppBar(title: Text(widget.title ?? context.tr('المتجر'))), body: const Center(child: CircularProgressIndicator()));
    final List<CartLine> lines = _lines;
    final Minor total = cartTotal(lines);
    final Minor fee = (_delivery && _branch != null) ? _branch!.deliveryFee : 0;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title ?? context.tr('المتجر'))),
      bottomNavigationBar: lines.isEmpty ? null : SafeArea(child: Padding(padding: const EdgeInsets.all(8), child: FilledButton(onPressed: () => _checkoutSheet(), child: Text('${context.tr('إتمام الطلب')} — ${fmt(total + fee)}')))),
      body: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
        if (_order != null) _orderCard(_order!),
        if (_branches.length != 1) dropdown<String>(context, label: context.tr('اختار الفرع'), value: _branch?.id, items: <DropdownMenuItem<String>>[for (final StoreBranchInfo b in _branches) DropdownMenuItem<String>(value: b.id, child: Text(b.name))], onChanged: (String? v) {
          final StoreBranchInfo? b = _branches.where((StoreBranchInfo x) => x.id == v).firstOrNull;
          if (b != null) _pickBranch(b);
        }),
        if (_branch == null && _branches.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(context.tr('المتجر ده مفيش فيه فروع متاحة دلوقتي.'))),
        if (_branch != null) ...<Widget>[
          if (_branch!.address != null) Text('${_branch!.address}', style: const TextStyle(fontSize: 12)),
          if (_user != null && _wholesale != 'approved') _wholesaleBox(),
          TextField(decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: context.tr('دوّر على منتج'), isDense: true), onChanged: (String v) => setState(() => _search = v.trim())),
          const SizedBox(height: 8),
          for (final StoreProduct p in _catalog.where((StoreProduct p) => _search.isEmpty || p.name.contains(_search))) _productTile(p),
          if (_catalog.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(context.tr('مفيش منتجات متاحة في الفرع ده.'))),
        ],
      ]),
    );
  }

  Widget _productTile(StoreProduct p) {
    final double q = _cart[p.id] ?? 0;
    final Minor up = unitPriceFor(p, q == 0 ? 1 : q, wholesale: _isWholesale);
    final bool out = !p.isAvailable || (p.availableQty != null && p.availableQty! <= 0);
    return Card(
        child: ListTile(
      leading: p.imageUrl == null ? const CircleAvatar(child: Icon(Icons.shopping_bag_outlined)) : ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.network(p.imageUrl!, width: 48, height: 48, fit: BoxFit.cover, cacheWidth: 144, errorBuilder: (BuildContext c, Object e, StackTrace? s) => const Icon(Icons.image_not_supported_outlined))),
      title: Text(p.name),
      subtitle: Text('${fmt(up)}${p.unit.isEmpty ? '' : ' / ${p.unit}'}${out ? '  ·  ${context.tr('غير متاح')}' : ''}'),
      trailing: out
          ? null
          : Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
              if (q > 0) IconButton(icon: const Icon(Icons.remove_circle_outline), onPressed: () => setState(() => q <= 1 ? _cart.remove(p.id) : _cart[p.id] = q - 1)),
              if (q > 0) Text(q.toStringAsFixed(q == q.roundToDouble() ? 0 : 2)),
              IconButton(
                  icon: const Icon(Icons.add_circle_outline),
                  onPressed: () {
                    if (p.availableQty != null && q + 1 > p.availableQty!) return say('وصلت للرصيد المتاح في الفرع.', error: true);
                    setState(() => _cart[p.id] = q + 1);
                    if (q == 0) unawaited(_repo.trackEvent('add_to_cart', productRef: p.id, branchId: _branch?.id, visitor: _visitor, session: _session));
                  }),
            ]),
    ));
  }

  Widget _wholesaleBox() => ExpansionTile(
        title: Text(context.tr(_wholesale == 'pending' ? 'طلب حساب الجملة قيد المراجعة' : 'حساب جملة للشركات')),
        children: <Widget>[
          if (_wholesale != 'pending') ...<Widget>[
            labeledField(_company, context.tr('اسم الشركة / النشاط')),
            labeledField(_tax, context.tr('الرقم الضريبي (اختياري)'), ltr: true),
            FilledButton(
                onPressed: () async {
                  if (_company.text.trim().length < 2) return say('اكتب اسم الشركة أو النشاط.', error: true);
                  await guard(() async {
                    final String st = await _repo.requestWholesale(_company.text.trim(), _tax.text.trim().isEmpty ? null : _tax.text.trim());
                    if (mounted) setState(() => _wholesale = st);
                    say('اتبعت طلب حساب الجملة للمراجعة.');
                  });
                },
                child: Text(context.tr('إرسال الطلب'))),
          ],
        ],
      );

  Future<void> _checkoutSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (BuildContext c) => StatefulBuilder(builder: (BuildContext c, StateSetter set) {
        final StoreBranchInfo b = _branch!;
        final List<CartLine> lines = _lines;
        final Minor sub = cartTotal(lines), fee = _delivery ? b.deliveryFee : 0;
        final List<String> pays = availablePayments(_methods, _acct, b.id);
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(c).viewInsets.bottom, left: 16, right: 16, top: 16),
          child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Text(context.tr('مراجعة الطلب'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            for (final CartLine l in lines) Text('${l.qty} × ${l.product.name} — ${fmt(l.total)}'),
            if (_user == null) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(context.tr('لازم تسجّل دخولك الأول لإتمام الشراء.'), style: const TextStyle(color: Colors.red))),
            SegmentedButton<bool>(
              segments: <ButtonSegment<bool>>[
                ButtonSegment<bool>(value: false, label: Text(context.tr('استلام')), enabled: b.pickupEnabled),
                ButtonSegment<bool>(value: true, label: Text(context.tr('توصيل')), enabled: b.deliveryEnabled),
              ],
              selected: <bool>{_delivery},
              onSelectionChanged: (Set<bool> v) {
                set(() => _delivery = v.first);
                setState(() {});
              },
            ),
            const SizedBox(height: 8),
            labeledField(_name, context.tr('الاسم')),
            labeledField(_phone, context.tr('رقم الموبايل'), ltr: true, num: true),
            if (_delivery) labeledField(_addr, context.tr('العنوان بالتفصيل'), lines: 2),
            dropdown<String>(context, label: context.tr('طريقة الدفع'), value: _pay, items: <DropdownMenuItem<String>>[for (final String p in pays) DropdownMenuItem<String>(value: p, child: Text(context.tr(paymentAr(p))))], onChanged: (String? v) => set(() => _pay = v ?? 'cod')),
            if (_pay == 'manual_transfer' && _acct != null) _acctInfo(),
            Text('${context.tr('المنتجات')}: ${fmt(sub)}   ${context.tr('التوصيل')}: ${fmt(fee)}', style: const TextStyle(fontSize: 12)),
            Text('${context.tr('الإجمالي')}: ${fmt(sub + fee)}', style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            SizedBox(
                width: double.infinity,
                child: FilledButton(
                    onPressed: busy
                        ? null
                        : () async {
                            Navigator.pop(c);
                            await _place();
                          },
                    child: Text(context.tr('تأكيد الطلب')))),
            const SizedBox(height: 12),
          ])),
        );
      }),
    );
  }

  Widget _acctInfo() {
    final Map<String, dynamic> a = _acct!;
    Widget row(String l, String k) => ('${a[k] ?? ''}').isEmpty ? const SizedBox.shrink() : SelectableText('${context.tr(l)}: ${a[k]}', textDirection: TextDirection.ltr);
    return Card(child: Padding(padding: const EdgeInsets.all(8), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[Text(context.tr('حوّل على الحساب ده وبعدها ابعت مرجع التحويل من صفحة الطلب:'), style: const TextStyle(fontSize: 12)), row('InstaPay', 'instapay_address'), row('محفظة', 'mobile_wallet_number'), row('بنك', 'bank_name'), row('IBAN', 'bank_account_number')])));
  }

  // ------------------------------------------------------------ متابعة الطلب
  Widget _orderCard(Map<String, dynamic> o) {
    final String st = '${o['status']}', pay = '${o['payment_status']}', pm = '${o['payment_method'] ?? ''}';
    final bool live = st != 'delivered' && st != 'cancelled';
    final List<dynamic> items = (o['items'] as List<dynamic>?) ?? <dynamic>[];
    final bool canReturn = st == 'delivered' && items.any((dynamic i) => numOf((i as Map)['returnable_qty']) > 0) && o['invoice_posting_status'] == 'posted' && o['inventory_posting_status'] == 'posted';
    final bool ready = _qrToken != null && isDeliveryReviewReady(_scannedAt, DateTime.now().millisecondsSinceEpoch);
    return Card(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Row(children: <Widget>[Text('${context.tr('طلبك')} #${o['order_no']}', style: const TextStyle(fontWeight: FontWeight.w700)), const Spacer(), Chip(label: Text(context.tr(storeStatusAr[st] ?? st)))]),
            for (final dynamic i in items) Text('${(i as Map)['qty']} × ${i['name']} — ${fmt(numOf(i['price']).round() * numOf(i['qty']).toInt())}'),
            Text('${context.tr('الإجمالي')}: ${fmt(numOf(o['total']).round())}', style: const TextStyle(fontWeight: FontWeight.w700)),
            if (numOf(o['refunded_amount']) > 0) Text('${context.tr('اتسترد')}: ${fmt(numOf(o['refunded_amount']).round())}'),
            if (pay == 'refunded') Text(context.tr('اترد المبلغ بالكامل واتلغى الطلب.'), style: const TextStyle(color: Colors.green)) else if (pay == 'paid') Text(context.tr('حالة الدفع: مدفوع'), style: const TextStyle(color: Colors.green)),
            if (pay != 'paid' && pay != 'refunded' && live && pm == 'manual_transfer') _proofBox(),
            if (pay == 'unpaid' && live && pm != 'manual_transfer' && pm != 'kashier' && pm != 'paymob' && _methods?['is_prepaid_enabled'] == true) Wrap(spacing: 8, children: <Widget>[
              if (_methods?['kashier'] == true) OutlinedButton(onPressed: () => _openGateway('kashier'), child: Text(context.tr('ادفع بالبطاقة (Kashier)'))),
              if (_methods?['paymob'] == true) OutlinedButton(onPressed: () => _openGateway('paymob'), child: Text(context.tr('ادفع بالبطاقة (Paymob)'))),
            ]),
            if ((pm == 'kashier' || pm == 'paymob') && pay == 'unpaid' && live) Text(context.tr('اتعملت محاولة دفع. لو ما اكتملتش كلّم النشاط قبل ما تدفع تاني عشان ما يتخصمش مرتين.'), style: const TextStyle(fontSize: 12)),
            if (st == 'out' && _token != null) ...<Widget>[
              const Divider(),
              Text(context.tr('المندوب وصلك؟ امسح الـ QR اللي معاه لتأكيد الاستلام.')),
              if (_qrToken == null)
                FilledButton.icon(
                    icon: const Icon(Icons.qr_code_scanner),
                    label: Text(context.tr('مسح QR المندوب')),
                    onPressed: () {
                      if (cameraScanSupported) {
                        showCameraScanner(context, _onQr);
                      } else {
                        _manualQr();
                      }
                    })
              else
                FilledButton(onPressed: ready && !busy ? _confirmDelivery : null, child: Text(context.tr(ready ? 'تأكيد استلام الطلب' : 'راجع الطلب… (5 ثواني)'))),
            ],
            if (st == 'delivered' && _token != null) _reviewBox(),
            if (canReturn) _returnBox(items),
            for (final dynamic r in (o['returns'] as List<dynamic>?) ?? <dynamic>[]) Text('${context.tr(returnStatusAr[(r as Map)['status']] ?? '${r['status']}')}${numOf(r['refund_amount']) > 0 ? ' — ${fmt(numOf(r['refund_amount']).round())}' : ''}'),
            TextButton(
                onPressed: () async {
                  await _sp?.remove('$_k-track');
                  if (mounted) setState(() {
                    _track = null;
                    _order = null;
                  });
                },
                child: Text(context.tr('إخفاء متابعة الطلب'))),
          ]),
        ));
  }

  Future<void> _manualQr() async {
    final TextEditingController c = TextEditingController();
    final bool? ok = await showDialog<bool>(context: context, builder: (BuildContext d) => AlertDialog(title: Text(context.tr('اكتب رمز المندوب')), content: TextField(controller: c, textDirection: TextDirection.ltr), actions: <Widget>[TextButton(onPressed: () => Navigator.pop(d, false), child: Text(context.tr('إلغاء'))), FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(context.tr('تأكيد')))]));
    final String v = c.text;
    c.dispose();
    if (ok == true) await _onQr(v);
  }

  Widget _proofBox() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        const Divider(),
        Text(context.tr('بعد التحويل اكتب مرجع العملية عشان النشاط يعتمد الدفع:'), style: const TextStyle(fontSize: 12)),
        dropdown<String>(context, label: context.tr('وسيلة التحويل'), value: _tmethod, items: <DropdownMenuItem<String>>[for (final String m in <String>['instapay', 'wallet', 'bank_transfer']) DropdownMenuItem<String>(value: m, child: Text(transferMethodAr(m)))], onChanged: (String? v) => setState(() => _tmethod = v ?? 'instapay')),
        labeledField(_ref, context.tr('مرجع التحويل'), ltr: true),
        FilledButton(
            onPressed: busy
                ? null
                : () async {
                    if (_ref.text.trim().length < 4) return say('اكتب رقم مرجع التحويل الصحيح.', error: true);
                    await guard(() async {
                      await _repo.submitProof(_track!, _token!, _tmethod, _ref.text.trim());
                      _ref.clear();
                      say('اتبعت المرجع. الدفع هيتعتمد بعد مراجعة النشاط.');
                      await _refreshOrder();
                    }, lock: true);
                  },
            child: Text(context.tr('إرسال مرجع التحويل'))),
      ]);

  Widget _reviewBox() => ExpansionTile(
        title: Text(context.tr('قيّم المتجر')),
        children: <Widget>[
          Row(children: <Widget>[for (int i = 1; i <= 5; i++) IconButton(icon: Icon(i <= _rating ? Icons.star : Icons.star_border, color: Colors.amber), onPressed: () => setState(() => _rating = i))]),
          labeledField(_review, context.tr('رأيك (اختياري)'), lines: 2),
          FilledButton(onPressed: () => guard(() async {
                await _repo.submitReview(_track!, _token!, _rating, _review.text.trim());
                say('وصل تقييمك وهو قيد المراجعة. شكراً ليك.');
              }), child: Text(context.tr('إرسال التقييم'))),
        ],
      );

  Widget _returnBox(List<dynamic> items) => ExpansionTile(
        title: Text(context.tr('طلب إرجاع منتج')),
        children: <Widget>[
          for (final dynamic raw in items.where((dynamic i) => numOf((i as Map)['returnable_qty']) > 0))
            () {
              final Map<dynamic, dynamic> it = raw as Map;
              final double max = numOf(it['returnable_qty']).toDouble(), cur = _retQty['${it['id']}'] ?? 0;
              return Row(children: <Widget>[
                Expanded(child: Text('${it['name']} · ${context.tr('المتاح للإرجاع')}: ${max.toStringAsFixed(max == max.roundToDouble() ? 0 : 2)}')),
                IconButton(icon: const Icon(Icons.remove_circle_outline), onPressed: cur <= 0 ? null : () => setState(() => _retQty['${it['id']}'] = cur - 1)),
                Text(cur.toStringAsFixed(0)),
                IconButton(icon: const Icon(Icons.add_circle_outline), onPressed: cur + 1 > max ? null : () => setState(() => _retQty['${it['id']}'] = cur + 1)),
              ]);
            }(),
          labeledField(_reason, context.tr('سبب الإرجاع (مطلوب)'), lines: 2),
          FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      final List<Map<String, dynamic>> sel = <Map<String, dynamic>>[for (final MapEntry<String, double> e in _retQty.entries) if (e.value > 0) <String, dynamic>{'id': e.key, 'qty': e.value}];
                      if (sel.isEmpty) return say('حدد صنف وكمية للإرجاع الأول.', error: true);
                      if (_reason.text.trim().length < 5) return say('اكتب سبب الإرجاع (5 حروف على الأقل).', error: true);
                      await guard(() async {
                        await _repo.requestReturn(_track!, _token!, _reason.text.trim(), sel);
                        _reason.clear();
                        _retQty.clear();
                        say('اتبعت طلب الإرجاع. النشاط هيراجعه الأول.');
                        await _refreshOrder();
                      }, lock: true);
                    },
              child: Text(context.tr('إرسال طلب الإرجاع'))),
        ],
      );
}

/// دخول متجر بالكود أو بمسح QR متجره (NVSTORE|id أو الـ id نفسه).
String? parseStoreCode(String raw) {
  final String s = raw.trim();
  final String id = s.startsWith('NVSTORE|') ? s.substring(8) : s;
  return RegExp(r'^[0-9a-fA-F-]{32,36}$').hasMatch(id) ? id : null;
}

class ShopEntryScreen extends StatefulWidget {
  const ShopEntryScreen({super.key});
  @override
  State<ShopEntryScreen> createState() => _Entry();
}

class _Entry extends State<ShopEntryScreen> {
  final TextEditingController _c = TextEditingController();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _open(String raw) {
    final String? id = parseStoreCode(raw);
    if (id == null) return toast(context, context.tr('الكود مش صحيح'), error: true);
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CustomerStoreScreen(tenantId: id)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.tr('تسوّق من متجر'))),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(children: <Widget>[
            labeledField(_c, context.tr('كود المتجر'), ltr: true),
            FilledButton(onPressed: () => _open(_c.text), child: Text(context.tr('فتح المتجر'))),
            if (cameraScanSupported) OutlinedButton.icon(icon: const Icon(Icons.qr_code_scanner), label: Text(context.tr('مسح QR المتجر')), onPressed: () => showCameraScanner(context, _open)),
          ]),
        ),
      );
}
