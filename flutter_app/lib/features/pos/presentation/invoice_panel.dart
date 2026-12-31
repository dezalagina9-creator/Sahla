// لوحة الفاتورة: البنود، الإجمالي، الدفع المقسّم، العميل الآجل، إتمام العملية.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/logic/payments.dart';
import 'package:sahla/core/logic/pos_models.dart';
import 'package:sahla/core/theme/app_theme.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/pos/data/pos_repository.dart';
import 'package:sahla/features/pos/domain/receipt_data.dart';
import 'package:sahla/features/pos/presentation/pos_controller.dart';

const List<(PayMethod, String)> kPayMethods = <(PayMethod, String)>[
  (PayMethod.cash, 'نقدي'),
  (PayMethod.card, 'كارت'),
  (PayMethod.wallet, 'محفظة'),
  (PayMethod.credit, 'آجل'),
];

class InvoicePanel extends ConsumerStatefulWidget {
  const InvoicePanel({super.key, required this.ctx, this.onDone});
  final SessionContext ctx;
  final VoidCallback? onDone;

  @override
  ConsumerState<InvoicePanel> createState() => InvoicePanelState();
}

class InvoicePanelState extends ConsumerState<InvoicePanel> {
  final TextEditingController amt = TextEditingController();
  final TextEditingController custQ = TextEditingController();
  PayMethod method = PayMethod.cash;
  bool newCust = false;
  final TextEditingController ncName = TextEditingController(), ncPhone = TextEditingController();

  @override
  void dispose() {
    amt.dispose();
    custQ.dispose();
    ncName.dispose();
    ncPhone.dispose();
    super.dispose();
  }

  Minor get _pending => amt.text.trim().isEmpty ? 0 : toMinor(amt.text);

  /// بيتنادى من اختصار F8 في الشاشة الأم.
  Future<void> complete() async {
    final bool ok = await ref.read(posControllerProvider.notifier).complete(method: method, pendingAmount: _pending);
    if (ok) {
      amt.clear();
      custQ.clear();
      method = PayMethod.cash;
      widget.onDone?.call();
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final PosState s = ref.watch(posControllerProvider);
    final PosController c = ref.read(posControllerProvider.notifier);
    final Cart priced = s.priced;
    final Totals t = s.totals;
    final String cur = widget.ctx.currency;
    final int paid = s.pays.fold<int>(0, (int a, Payment p) => a + p.amount);
    final PayResult st = settle(t.total, <Payment>[...s.pays, if (_pending > 0) Payment(method, _pending)]);
    final ThemeData th = Theme.of(context);

    return Column(children: <Widget>[
      Expanded(
        child: priced.lines.isEmpty
            ? Center(child: Text(context.tr('السلة فاضية. امسح باركود أو اختار صنف.'), style: TextStyle(color: th.colorScheme.onSurface.withValues(alpha: .5))))
            : ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                itemCount: priced.lines.length,
                separatorBuilder: (BuildContext _, int __) => const Divider(height: 1),
                itemBuilder: (BuildContext _, int i) {
                  final CartLine l = priced.lines[i];
                  final String q = l.qty == l.qty.roundToDouble() ? '${l.qty.round()}' : '${l.qty}';
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(l.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text('${fmt(l.unitPrice, cur)}${l.unitName != null ? ' / ${l.unitName}' : ''}${l.discount > 0 ? '  −${fmt(l.discount, cur)}' : ''}'),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                      if (!s.isReturn) ...<Widget>[
                        IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.remove_circle_outline), onPressed: () => c.changeQty(i, l.qty - 1)),
                        GestureDetector(onTap: () => _editQty(context, c, i, l.qty), child: SizedBox(width: 34, child: Text(q, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700)))),
                        IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.add_circle_outline), onPressed: () => c.changeQty(i, l.qty + 1)),
                        IconButton(visualDensity: VisualDensity.compact, tooltip: context.tr('خصم %'), icon: const Icon(Icons.percent), onPressed: () => _discount(context, c, i)),
                      ] else
                        Text('× $q'),
                      const SizedBox(width: 6),
                      SizedBox(width: 74, child: Text(fmt(jsRound(l.unitPrice * l.qty) - l.discount, ''), textAlign: TextAlign.end, textDirection: TextDirection.ltr, style: const TextStyle(fontWeight: FontWeight.w600))),
                    ]),
                  );
                },
              ),
      ),
      Material(
        color: th.colorScheme.surfaceContainerLow,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: <Widget>[
              Text('${s.isReturn ? context.tr('مرتجع') : context.tr('الإجمالي')}', style: th.textTheme.titleMedium),
              Text(fmt(t.total, cur), textDirection: TextDirection.ltr, style: th.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, color: SahlaColors.greenDeep)),
            ]),
            Text('${context.tr('شامل ضريبة')} ${fmt(t.tax, cur)}${t.discount > 0 ? '  •  ${context.tr('خصم')} ${fmt(t.discount, cur)}' : ''}', style: th.textTheme.bodySmall),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: <Widget>[
              for (final (PayMethod m, String n) in kPayMethods)
                ChoiceChip(label: Text(context.tr(n)), selected: method == m, onSelected: (_) => setState(() => method = m)),
            ]),
            const SizedBox(height: 8),
            Row(children: <Widget>[
              Expanded(
                child: TextField(
                  controller: amt,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: <TextInputFormatter>[FilteringTextInputFormatter.allow(RegExp(r'[0-9٠-٩.,٫]'))],
                  decoration: InputDecoration(labelText: context.tr('المبلغ'), isDense: true, suffixIcon: IconButton(
                    tooltip: context.tr('المتبقي كله'),
                    icon: const Icon(Icons.price_check),
                    onPressed: () => setState(() => amt.text = (st.remaining > 0 ? st.remaining : t.total) / 100 == 0 ? '' : ((st.remaining > 0 ? st.remaining : t.total) / 100).toStringAsFixed(2)),
                  )),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _addPay(c),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(onPressed: () => _addPay(c), child: Text(context.tr('إضافة دفعة'))),
            ]),
            if (method == PayMethod.credit) _creditBox(context, s, c, cur),
            for (int i = 0; i < s.pays.length; i++)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text('${kMethodAr[s.pays[i].method.name]}: ${fmt(s.pays[i].amount, cur)}'),
                trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => c.removePay(i)),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text('${context.tr('المدفوع')}: ${fmt(paid + _pending, cur)}${st.change > 0 ? '   —   ${context.tr('الباقي')} ${fmt(st.change, cur)}' : (st.remaining > 0 && paid + _pending > 0 ? '   —   ${context.tr('المتبقي')} ${fmt(st.remaining, cur)}' : '')}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            if (s.msg.isNotEmpty)
              Container(
                padding: const EdgeInsets.all(8),
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(color: SahlaColors.greenSoft, borderRadius: BorderRadius.circular(10)),
                child: Text(context.tr(s.msg), style: const TextStyle(color: SahlaColors.greenNight)),
              ),
            SizedBox(
              height: 52,
              child: FilledButton.icon(
                icon: s.busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.check_circle),
                onPressed: priced.lines.isEmpty || s.busy ? null : complete,
                label: Text('${context.tr('إتمام')}  (F8)', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              ),
            ),
          ]),
        ),
      ),
    ]);
  }

  void _addPay(PosController c) {
    if (c.addPay(method, _pending)) setState(() => amt.clear());
  }

  Widget _creditBox(BuildContext context, PosState s, PosController c, String cur) {
    final LocalCust? cu = s.cust;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: SahlaColors.greenSoft, borderRadius: BorderRadius.circular(12)),
      child: cu != null
          ? Row(children: <Widget>[
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  Text(cu.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text('${context.tr('الدين الحالي')} ${fmt(cu.balance, cur)}${cu.limit > 0 ? ' ${context.tr('من')} ${fmt(cu.limit, cur)}' : ' (${context.tr('من غير حد')})'}', style: Theme.of(context).textTheme.bodySmall),
                ]),
              ),
              TextButton(onPressed: () => c.selectCustomer(''), child: Text(context.tr('تغيير'))),
            ])
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
              TextField(controller: custQ, decoration: InputDecoration(isDense: true, labelText: context.tr('ابحث عن العميل بالاسم أو التليفون')), onChanged: (_) => setState(() {})),
              for (final LocalCust x in s.custs.where((LocalCust x) => custQ.text.trim().isEmpty || x.name.contains(custQ.text.trim()) || (x.phone ?? '').contains(custQ.text.trim())).take(6))
                ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text(x.name), subtitle: Text(x.phone ?? ''), trailing: Text(fmt(x.balance, cur)), onTap: () => c.selectCustomer(x.id)),
              if (newCust) ...<Widget>[
                TextField(controller: ncName, decoration: InputDecoration(isDense: true, labelText: context.tr('اسم العميل'))),
                TextField(controller: ncPhone, keyboardType: TextInputType.phone, decoration: InputDecoration(isDense: true, labelText: context.tr('تليفون'))),
                Row(children: <Widget>[
                  FilledButton(
                    onPressed: () async {
                      await c.newCustomer(ncName.text, ncPhone.text);
                      ncName.clear();
                      ncPhone.clear();
                      custQ.clear();
                      setState(() => newCust = false);
                    },
                    child: Text(context.tr('حفظ العميل')),
                  ),
                  TextButton(onPressed: () => setState(() => newCust = false), child: Text(context.tr('إلغاء'))),
                ]),
              ] else
                TextButton.icon(onPressed: () => setState(() => newCust = true), icon: const Icon(Icons.person_add), label: Text(context.tr('عميل جديد'))),
            ]),
    );
  }

  Future<void> _editQty(BuildContext context, PosController c, int i, double cur) async {
    final TextEditingController t = TextEditingController(text: cur == cur.roundToDouble() ? '${cur.round()}' : '$cur');
    final String? v = await showDialog<String>(
      context: context,
      builder: (BuildContext d) => AlertDialog(
        title: Text(context.tr('الكمية')),
        content: TextField(controller: t, autofocus: true, keyboardType: const TextInputType.numberWithOptions(decimal: true), onSubmitted: (String x) => Navigator.pop(d, x)),
        actions: <Widget>[TextButton(onPressed: () => Navigator.pop(d), child: Text(context.tr('إلغاء'))), FilledButton(onPressed: () => Navigator.pop(d, t.text), child: Text(context.tr('تم')))],
      ),
    );
    final double? q = v == null ? null : double.tryParse(v.replaceAll('٫', '.').replaceAll(',', '.'));
    if (q != null) c.changeQty(i, q);
  }

  Future<void> _discount(BuildContext context, PosController c, int i) async {
    final TextEditingController t = TextEditingController();
    final String? v = await showDialog<String>(
      context: context,
      builder: (BuildContext d) => AlertDialog(
        title: Text(context.tr('خصم على الصنف (%)')),
        content: TextField(controller: t, autofocus: true, keyboardType: const TextInputType.numberWithOptions(decimal: true), onSubmitted: (String x) => Navigator.pop(d, x)),
        actions: <Widget>[TextButton(onPressed: () => Navigator.pop(d), child: Text(context.tr('إلغاء'))), FilledButton(onPressed: () => Navigator.pop(d, t.text), child: Text(context.tr('تطبيق')))],
      ),
    );
    final double? r = v == null ? null : double.tryParse(v.replaceAll('٫', '.').replaceAll(',', '.'));
    if (r != null && r >= 0 && r <= 100) c.percentDiscount(i, r);
  }
}
