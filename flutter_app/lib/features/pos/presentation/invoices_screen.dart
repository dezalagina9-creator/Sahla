// سجل الفواتير وإعادة الطباعة (مطابق لـ src/ui/Invoices.tsx): محلي + الخادم، وإعادة طباعة بمسح باركود الفاتورة.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/storage/local_store.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';
import 'package:sahla/features/pos/data/hw_settings.dart';
import 'package:sahla/features/pos/data/pos_repository.dart';
import 'package:sahla/features/pos/data/receipt_printer.dart';
import 'package:sahla/features/pos/domain/receipt_data.dart';
import 'package:sahla/features/pos/presentation/widgets/camera_scanner.dart';
import 'package:sahla/features/pos/presentation/widgets/wedge_listener.dart';

class InvoicesScreen extends ConsumerStatefulWidget {
  const InvoicesScreen({super.key});
  @override
  ConsumerState<InvoicesScreen> createState() => _InvoicesScreenState();
}

class _InvoicesScreenState extends ConsumerState<InvoicesScreen> {
  List<ReceiptData> _rows = <ReceiptData>[];
  bool _loading = true, _busy = false;
  String _msg = '';
  final TextEditingController _code = TextEditingController();
  final TextEditingController _filter = TextEditingController();
  late final PosRepository _repo;

  @override
  void initState() {
    super.initState();
    final SessionContext ctx = ref.read(sessionContextProvider)!;
    _repo = PosRepository(ctx, ref.read(localStoreProvider), ref.read(appDatabaseProvider));
    unawaited(_reload());
  }

  @override
  void dispose() {
    _code.dispose();
    _filter.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    final List<ReceiptData> local = await _repo.localReceipts();
    List<ReceiptData> remote = <ReceiptData>[];
    String err = '';
    try {
      remote = await _repo.remoteHeaders(local.map((ReceiptData r) => r.invoiceNo).toSet());
    } catch (e) {
      err = 'تعذر تحميل سجل الفواتير من الخادم، المعروض فواتير الجهاز بس.';
    }
    if (!mounted) return;
    setState(() {
      _rows = <ReceiptData>[...local, ...remote];
      _loading = false;
      _msg = err;
    });
  }

  Future<void> _reprint(ReceiptData row) async {
    setState(() {
      _busy = true;
      _msg = '';
    });
    try {
      final ReceiptData full = row.remoteId != null ? await _repo.loadRemote(id: row.remoteId) : row;
      final HwSettings hw = ref.read(hwProvider);
      final String m = await printReceipt(hw, full, openDrawer: false);
      if (mounted) setState(() => _msg = m);
    } catch (e) {
      if (mounted) setState(() => _msg = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _byCode(String raw) async {
    const String prefix = 'SAHLA:INV:';
    final String v = raw.trim();
    if (!v.startsWith(prefix)) {
      setState(() => _msg = 'الباركود ليس باركود فاتورة Sahla.');
      return;
    }
    final String no = v.substring(prefix.length);
    ReceiptData? row = _rows.where((ReceiptData r) => r.invoiceNo == no).firstOrNull;
    try {
      row ??= await _repo.loadRemote(invoiceNo: no);
      await _reprint(row);
    } catch (e) {
      if (mounted) setState(() => _msg = '$e'.replaceFirst('Exception: ', ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    final String q = _filter.text.trim();
    final List<ReceiptData> shown = _rows.where((ReceiptData r) => q.isEmpty || r.invoiceNo.contains(q)).take(200).toList();
    return WedgeListener(
      onCode: _byCode,
      child: Scaffold(
        appBar: AppBar(title: Text(context.tr('سجل الفواتير وإعادة الطباعة')), actions: <Widget>[
          if (cameraScanSupported) IconButton(tooltip: context.tr('مسح باركود فاتورة'), icon: const Icon(Icons.qr_code_scanner), onPressed: () => showCameraScanner(context, _byCode)),
          IconButton(tooltip: context.tr('تحديث السجل'), icon: const Icon(Icons.refresh), onPressed: _reload),
        ]),
        body: Column(children: <Widget>[
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: <Widget>[
              Expanded(child: TextField(controller: _filter, decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Icons.search), hintText: context.tr('ابحث برقم الفاتورة')), onChanged: (_) => setState(() {}))),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _code,
                  textDirection: TextDirection.ltr,
                  decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Icons.qr_code), hintText: 'SAHLA:INV:…'),
                  onSubmitted: (String v) {
                    _byCode(v);
                    _code.clear();
                  },
                ),
              ),
            ]),
          ),
          if (_msg.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Text(context.tr(_msg))),
          if (_busy) const LinearProgressIndicator(),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : shown.isEmpty
                    ? Center(child: Text(context.tr('مفيش فواتير.')))
                    : ListView.separated(
                        itemCount: shown.length,
                        separatorBuilder: (BuildContext _, int __) => const Divider(height: 1),
                        itemBuilder: (BuildContext _, int i) {
                          final ReceiptData r = shown[i];
                          return ListTile(
                            title: Text('${r.isReturn ? '${context.tr('مرتجع')} ' : ''}${r.invoiceNo}', textDirection: TextDirection.ltr, textAlign: TextAlign.start),
                            subtitle: Text('${r.at}  •  ${r.remoteId != null ? context.tr('الخادم') : context.tr('هذا الجهاز')}'),
                            trailing: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                              Text(fmt(r.totals.total, r.currency), textDirection: TextDirection.ltr, style: const TextStyle(fontWeight: FontWeight.w700)),
                              IconButton(tooltip: context.tr('إعادة طباعة'), icon: const Icon(Icons.print), onPressed: _busy ? null : () => _reprint(r)),
                            ]),
                          );
                        },
                      ),
          ),
        ]),
      ),
    );
  }
}
