// شاشة الكاشير: تصميم مثل Joker POS — شبكة الأصناف يمين/فوق، لوحة الفاتورة جنبها (ويندوز) أو في ورقة سفلية (موبايل).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/logic/pos_models.dart';
import 'package:sahla/core/logic/shift_logic.dart';
import 'package:sahla/core/theme/app_theme.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';
import 'package:sahla/features/pos/data/pos_repository.dart';
import 'package:sahla/features/pos/presentation/invoice_panel.dart';
import 'package:sahla/features/pos/presentation/pos_controller.dart';
import 'package:sahla/features/pos/presentation/widgets/camera_scanner.dart';
import 'package:sahla/features/pos/presentation/widgets/wedge_listener.dart';

class PosScreen extends ConsumerStatefulWidget {
  const PosScreen({super.key});
  @override
  ConsumerState<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends ConsumerState<PosScreen> {
  final GlobalKey<InvoicePanelState> _panel = GlobalKey<InvoicePanelState>();
  final TextEditingController _scan = TextEditingController();
  final TextEditingController _search = TextEditingController();
  final FocusNode _scanFocus = FocusNode();
  final FocusNode _searchFocus = FocusNode();

  @override
  void dispose() {
    _scan.dispose();
    _search.dispose();
    _scanFocus.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SessionContext? ctx = ref.watch(sessionContextProvider);
    if (ctx == null) return const SizedBox.shrink();
    final PosState s = ref.watch(posControllerProvider);
    final PosController c = ref.read(posControllerProvider.notifier);

    if (s.loading) return Scaffold(appBar: AppBar(title: Text(context.tr('الكاشير'))), body: const Center(child: CircularProgressIndicator()));
    if (s.shift == null) return _OpenShift(ctx: ctx);

    final bool wide = MediaQuery.of(context).size.width >= 900;
    final bool desktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;

    final Widget body = wide
        ? Row(children: <Widget>[
            Expanded(child: _productsPane(context, ctx, s, c)),
            const VerticalDivider(width: 1),
            SizedBox(width: 430, child: InvoicePanel(key: _panel, ctx: ctx)),
          ])
        : Column(children: <Widget>[
            Expanded(child: _productsPane(context, ctx, s, c)),
            _MiniBar(ctx: ctx, onOpen: () => _openSheet(context, ctx)),
          ]);

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.f1): () => _scanFocus.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.f2): () => _searchFocus.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.f3): c.holdOrRecall,
        const SingleActivator(LogicalKeyboardKey.f4): () => c.setReturnMode(!s.isReturn),
        const SingleActivator(LogicalKeyboardKey.f5): c.syncNow,
        const SingleActivator(LogicalKeyboardKey.f6): c.reprintLast,
        const SingleActivator(LogicalKeyboardKey.f7): c.openDrawer,
        const SingleActivator(LogicalKeyboardKey.f8): () => _panel.currentState?.complete(),
        const SingleActivator(LogicalKeyboardKey.f10): () => _closeShift(context, ctx),
        const SingleActivator(LogicalKeyboardKey.escape): c.clearCart,
      },
      child: WedgeListener(
        onCode: c.onScan,
        child: Focus(
          autofocus: true,
          child: Scaffold(
            appBar: AppBar(
              title: Text('${context.tr('الكاشير')} — ${ctx.branches.where((Branch b) => b.id == s.shift!.branchId).map((Branch b) => b.name).firstOrNull ?? ''}'),
              actions: <Widget>[
                if (s.pending > 0) Padding(padding: const EdgeInsetsDirectional.only(end: 4), child: Chip(avatar: const Icon(Icons.sync, size: 16), label: Text('${s.pending}'))),
                Icon(ctx.offline ? Icons.cloud_off : Icons.cloud_done, size: 20),
                IconButton(tooltip: context.tr('مزامنة (F5)'), icon: const Icon(Icons.sync), onPressed: c.syncNow),
                IconButton(tooltip: context.tr('تحديث الأصناف'), icon: s.busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.refresh), onPressed: c.refresh),
                if (cameraScanSupported) IconButton(tooltip: context.tr('كاميرا'), icon: const Icon(Icons.qr_code_scanner), onPressed: () => showCameraScanner(context, c.onScan)),
                IconButton(tooltip: context.tr('فتح الدرج (F7)'), icon: const Icon(Icons.point_of_sale), onPressed: c.openDrawer),
                IconButton(tooltip: context.tr('إعادة طباعة آخر فاتورة (F6)'), icon: const Icon(Icons.print), onPressed: s.lastReceipt == null ? null : c.reprintLast),
                IconButton(tooltip: context.tr('تقرير X'), icon: const Icon(Icons.assessment_outlined), onPressed: () => _xReport(context, ctx, c)),
                IconButton(tooltip: context.tr('قفل الوردية (F10)'), icon: const Icon(Icons.lock_clock), onPressed: () => _closeShift(context, ctx)),
              ],
            ),
            body: body,
            bottomNavigationBar: desktop && wide
                ? Material(
                    color: SahlaColors.greenNight,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 12),
                      child: Text('F1 ${context.tr('باركود')}   F2 ${context.tr('بحث')}   F3 ${context.tr('تعليق/استرجاع')}   F4 ${context.tr('مرتجع')}   F5 ${context.tr('مزامنة')}   F6 ${context.tr('طباعة')}   F7 ${context.tr('الدرج')}   F8 ${context.tr('إتمام')}   F10 ${context.tr('قفل الوردية')}   Esc ${context.tr('مسح')}',
                          style: const TextStyle(color: Colors.white, fontSize: 12)),
                    ),
                  )
                : null,
          ),
        ),
      ),
    );
  }

  void _openSheet(BuildContext context, SessionContext ctx) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (BuildContext c) => SizedBox(
        height: MediaQuery.of(c).size.height * 0.88,
        child: InvoicePanel(key: _panel, ctx: ctx, onDone: () => Navigator.of(c).maybePop()),
      ),
    );
  }

  Widget _productsPane(BuildContext context, SessionContext ctx, PosState s, PosController c) {
    final String q = _search.text.trim();
    final List<Product> list = s.products.where((Product p) => p.active && (q.isEmpty || p.name.contains(q) || p.sku.contains(q) || p.barcodes.any((String b) => b.contains(q)))).take(60).toList();
    return Column(children: <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
        child: Row(children: <Widget>[
          Expanded(
            child: TextField(
              controller: _scan,
              focusNode: _scanFocus,
              autofocus: Platform.isWindows,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Icons.barcode_reader), hintText: context.tr('امسح الباركود أو اكتبه واضغط Enter')),
              onSubmitted: (String v) {
                c.onScan(v);
                _scan.clear();
                _scanFocus.requestFocus();
              },
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _search,
              focusNode: _searchFocus,
              decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Icons.search), hintText: context.tr('اكتب اسم المنتج أو الكود للبحث')),
              onChanged: (_) => setState(() {}),
            ),
          ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(children: <Widget>[
          FilterChip(label: Text(context.tr('وضع المرتجع')), selected: s.isReturn, onSelected: (bool v) => c.setReturnMode(v)),
          const SizedBox(width: 8),
          ActionChip(
            avatar: const Icon(Icons.pause_circle_outline, size: 18),
            label: Text(s.cart.lines.isNotEmpty ? context.tr('تعليق الفاتورة') : '${context.tr('استرجاع معلّقة')} (${s.held.length})'),
            onPressed: c.holdOrRecall,
          ),
        ]),
      ),
      if (s.msg.isNotEmpty && MediaQuery.of(context).size.width < 900)
        Padding(padding: const EdgeInsets.fromLTRB(12, 6, 12, 0), child: Text(context.tr(s.msg), style: const TextStyle(color: SahlaColors.greenDeep))),
      Expanded(
        child: s.isReturn
            ? _ReturnPicker(ctx: ctx)
            : list.isEmpty
                ? Center(child: Text(s.products.isEmpty ? context.tr('مفيش أصناف. اضغط تحديث.') : context.tr('مفيش نتايج')))
                : GridView.builder(
                    padding: const EdgeInsets.all(12),
                    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 160, mainAxisExtent: 96, crossAxisSpacing: 8, mainAxisSpacing: 8),
                    itemCount: list.length,
                    itemBuilder: (BuildContext _, int i) {
                      final Product p = list[i];
                      return Material(
                        color: SahlaColors.greenSoft,
                        borderRadius: BorderRadius.circular(14),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => c.addProduct(p),
                          onLongPress: p.units.isEmpty ? null : () => _pickUnit(context, c, p),
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: <Widget>[
                              Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                              Text(fmt(p.price, ctx.currency), textDirection: TextDirection.ltr, style: const TextStyle(color: SahlaColors.greenDeep, fontWeight: FontWeight.w800)),
                            ]),
                          ),
                        ),
                      );
                    },
                  ),
      ),
    ]);
  }

  Future<void> _pickUnit(BuildContext context, PosController c, Product p) async {
    final String? u = await showModalBottomSheet<String>(
      context: context,
      builder: (BuildContext d) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
          ListTile(title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700))),
          ListTile(title: Text(p.unit.isEmpty ? context.tr('الوحدة الأساسية') : p.unit), onTap: () => Navigator.pop(d, '')),
          for (final ProductUnit x in p.units) ListTile(title: Text('${x.name}  (×${x.factor})'), onTap: () => Navigator.pop(d, x.name)),
        ]),
      ),
    );
    if (u == null) return;
    u.isEmpty ? c.addProduct(p) : c.addUnit(p, u);
  }

  Future<void> _xReport(BuildContext context, SessionContext ctx, PosController c) async {
    final ShiftReport? r = await c.xReport();
    if (r == null || !context.mounted) return;
    await showDialog<void>(context: context, builder: (BuildContext d) => _ReportDialog(title: context.tr('تقرير الوردية (X)'), r: r, cur: ctx.currency));
  }

  Future<void> _closeShift(BuildContext context, SessionContext ctx) async {
    final PosController c = ref.read(posControllerProvider.notifier);
    final ShiftReport? x = await c.xReport();
    if (x == null || !context.mounted) return;
    final TextEditingController t = TextEditingController();
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext d) => AlertDialog(
        title: Text(context.tr('قفل الوردية')),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Text('${context.tr('المبيعات')}: ${fmt(x.sales, ctx.currency)}'),
          Text('${context.tr('المرتجعات')}: ${fmt(x.returns, ctx.currency)}'),
          Text('${context.tr('النقدي المتوقع')}: ${fmt(x.expectedCash, ctx.currency)}'),
          const SizedBox(height: 12),
          Text(context.tr('عدّ النقدي اللي في الدرج:')),
          TextField(controller: t, autofocus: true, keyboardType: const TextInputType.numberWithOptions(decimal: true)),
        ]),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(context.tr('رجوع'))),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(context.tr('تأكيد القفل'))),
        ],
      ),
    );
    if (ok != true) return;
    final ShiftReport? rep = await c.closeShift(toMinor(t.text.isEmpty ? 0 : t.text));
    if (rep == null || !context.mounted) return;
    await showDialog<void>(context: context, builder: (BuildContext d) => _ReportDialog(title: context.tr('اتقفلت الوردية'), r: rep, cur: ctx.currency));
  }
}

class _MiniBar extends ConsumerWidget {
  const _MiniBar({required this.ctx, required this.onOpen});
  final SessionContext ctx;
  final VoidCallback onOpen;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final PosState s = ref.watch(posControllerProvider);
    final int n = s.cart.lines.fold<int>(0, (int a, CartLine l) => a + l.qty.ceil());
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: SizedBox(
          height: 54,
          child: FilledButton(
            onPressed: onOpen,
            child: Row(children: <Widget>[
              Badge(label: Text('$n'), isLabelVisible: n > 0, child: const Icon(Icons.shopping_cart)),
              const SizedBox(width: 12),
              Text(context.tr('الفاتورة'), style: const TextStyle(fontSize: 16)),
              const Spacer(),
              Text(fmt(s.totals.total, ctx.currency), textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _ReportDialog extends StatelessWidget {
  const _ReportDialog({required this.title, required this.r, required this.cur});
  final String title, cur;
  final ShiftReport r;
  @override
  Widget build(BuildContext context) {
    Widget row(String k, int v) => Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: <Widget>[Text(k), Text(fmt(v, cur), textDirection: TextDirection.ltr)]));
    final String st = r.status == null ? '' : (r.status == ShiftStatus.balanced ? context.tr('مظبوط') : r.status == ShiftStatus.short ? context.tr('عجز') : context.tr('زيادة'));
    return AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 340,
        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
          row(context.tr('المبيعات'), r.sales),
          row(context.tr('المرتجعات'), r.returns),
          for (final MapEntry<String, int> e in r.byMethod.entries) row('  ${context.tr(kMethodArLocal[e.key] ?? e.key)}', e.value),
          const Divider(),
          row(context.tr('النقدي المتوقع'), r.expectedCash),
          if (r.counted != null) row(context.tr('المعدود'), r.counted!),
          if (r.variance != null) row('${context.tr('الفرق')} ($st)', r.variance!),
        ]),
      ),
      actions: <Widget>[FilledButton(onPressed: () => Navigator.pop(context), child: Text(context.tr('تم')))],
    );
  }
}

const Map<String, String> kMethodArLocal = <String, String>{'cash': 'نقدي', 'card': 'كارت', 'wallet': 'محفظة', 'loyalty': 'نقاط', 'credit': 'آجل'};

class _OpenShift extends ConsumerStatefulWidget {
  const _OpenShift({required this.ctx});
  final SessionContext ctx;
  @override
  ConsumerState<_OpenShift> createState() => _OpenShiftState();
}

class _OpenShiftState extends ConsumerState<_OpenShift> {
  final TextEditingController _open = TextEditingController();
  @override
  void dispose() {
    _open.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final PosState s = ref.watch(posControllerProvider);
    final PosController c = ref.read(posControllerProvider.notifier);
    final List<Branch> branches = widget.ctx.profile.branchIds.isEmpty ? widget.ctx.branches : widget.ctx.branches.where((Branch b) => widget.ctx.profile.branchIds.contains(b.id)).toList();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('الكاشير'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: ListView(padding: const EdgeInsets.all(20), shrinkWrap: true, children: <Widget>[
            SectionCard(
              title: context.tr('فتح وردية'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                if (branches.length > 1)
                  DropdownButtonFormField<String>(
                    value: branches.any((Branch b) => b.id == s.branchId) ? s.branchId : null,
                    decoration: InputDecoration(labelText: context.tr('فرع نقطة البيع')),
                    items: <DropdownMenuItem<String>>[for (final Branch b in branches) DropdownMenuItem<String>(value: b.id, child: Text(b.name))],
                    onChanged: (String? v) => v == null ? null : c.setBranch(v),
                  )
                else
                  Text('${context.tr('الفرع')}: ${branches.firstOrNull?.name ?? context.tr('غير محدد')}'),
                const SizedBox(height: 8),
                Text(s.warehouseId != null && s.warehouseId!.isNotEmpty ? context.tr('المخزن جاهز') : context.tr('جاري تحديد مخزن الفرع…'), style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 12),
                TextField(controller: _open, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: context.tr('النقدي في الدرج عند الفتح'))),
                const SizedBox(height: 14),
                FilledButton(onPressed: () => c.openShift(toMinor(_open.text.isEmpty ? 0 : _open.text)), child: Text(context.tr('فتح الوردية'))),
                if (s.msg.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(context.tr(s.msg), style: const TextStyle(color: SahlaColors.danger))),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _ReturnPicker extends ConsumerWidget {
  const _ReturnPicker({required this.ctx});
  final SessionContext ctx;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final PosState s = ref.watch(posControllerProvider);
    final PosController c = ref.read(posControllerProvider.notifier);
    final DateFormat df = DateFormat('yyyy/MM/dd HH:mm');
    return ListView(padding: const EdgeInsets.all(12), children: <Widget>[
      SectionCard(
        title: context.tr('اختيار الفاتورة الأصلية'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          DropdownButtonFormField<String>(
            isExpanded: true,
            value: s.returnInvoiceId.isEmpty ? null : s.returnInvoiceId,
            decoration: InputDecoration(labelText: context.tr('اختر فاتورة بيع من نفس الفرع')),
            items: <DropdownMenuItem<String>>[
              for (final ReturnInvoiceHead h in s.returnInvoices)
                DropdownMenuItem<String>(value: h.id, child: Text('${h.invoiceNo} — ${df.format(h.createdAt)} — ${fmt(h.total, ctx.currency)}', overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (String? v) => c.loadReturnInvoice(v ?? ''),
          ),
          for (final ReturnLine l in s.returnLines)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(children: <Widget>[
                Expanded(child: Text('${l.name}\n${context.tr('المتاح للإرجاع')}: ${l.remaining}', style: const TextStyle(height: 1.3))),
                SizedBox(
                  width: 90,
                  child: TextField(
                    enabled: l.remaining > 0,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(isDense: true, labelText: context.tr('الكمية')),
                    onChanged: (String v) => c.setReturnQty(l.id, double.tryParse(v.replaceAll(',', '.')) ?? 0),
                  ),
                ),
              ]),
            ),
          if (s.returnLines.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: FilledButton(onPressed: c.applyReturnSelection, child: Text(context.tr('تحميل الأصناف المحددة')))),
          if (s.msg.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(context.tr(s.msg))),
        ]),
      ),
    ]);
  }
}
