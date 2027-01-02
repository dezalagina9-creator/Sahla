// حالة الكاشير (مطابق لـ Pos.tsx): الوردية، السلة، الدفع، العملاء، المرتجع، التعليق.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/logic/barcode.dart';
import 'package:sahla/core/logic/cart.dart' as cl;
import 'package:sahla/core/logic/permissions.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/logic/payments.dart';
import 'package:sahla/core/logic/pos_models.dart';
import 'package:sahla/core/logic/promotions.dart';
import 'package:sahla/core/logic/shift_logic.dart';
import 'package:sahla/core/storage/local_store.dart';
import 'package:sahla/core/sync/sync_engine.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';
import 'package:sahla/features/pos/data/hw_settings.dart';
import 'package:sahla/features/pos/data/pos_repository.dart';
import 'package:sahla/features/pos/data/receipt_printer.dart';
import 'package:sahla/features/pos/domain/receipt_data.dart';

class PosState {
  const PosState({
    this.loading = true,
    this.products = const <Product>[],
    this.cart = const Cart(),
    this.pays = const <Payment>[],
    this.shift,
    this.branchId = '',
    this.warehouseId,
    this.isReturn = false,
    this.held = const <Cart>[],
    this.custs = const <LocalCust>[],
    this.custId = '',
    this.returnInvoices = const <ReturnInvoiceHead>[],
    this.returnInvoiceId = '',
    this.returnLines = const <ReturnLine>[],
    this.returnQty = const <String, double>{},
    this.chosen = const <ChosenReturn>[],
    this.msg = '',
    this.pending = 0,
    this.busy = false,
    this.lastReceipt,
  });

  final bool loading;
  final List<Product> products;
  final Cart cart;
  final List<Payment> pays;
  final ShiftState? shift;
  final String branchId;
  final String? warehouseId;
  final bool isReturn;
  final List<Cart> held;
  final List<LocalCust> custs;
  final String custId;
  final List<ReturnInvoiceHead> returnInvoices;
  final String returnInvoiceId;
  final List<ReturnLine> returnLines;
  final Map<String, double> returnQty;
  final List<ChosenReturn> chosen;
  final String msg;
  final int pending;
  final bool busy;
  final ReceiptData? lastReceipt;

  Cart get priced => applyPromos(cart, const <Promo>[]);
  Totals get totals => _totals(priced);
  LocalCust? get cust => custs.where((LocalCust c) => c.id == custId).firstOrNull;

  static Totals _totals(Cart c) => totalsOf(c);

  PosState copyWith({
    bool? loading,
    List<Product>? products,
    Cart? cart,
    List<Payment>? pays,
    Object? shift = _keep,
    String? branchId,
    Object? warehouseId = _keep,
    bool? isReturn,
    List<Cart>? held,
    List<LocalCust>? custs,
    String? custId,
    List<ReturnInvoiceHead>? returnInvoices,
    String? returnInvoiceId,
    List<ReturnLine>? returnLines,
    Map<String, double>? returnQty,
    List<ChosenReturn>? chosen,
    String? msg,
    int? pending,
    bool? busy,
    Object? lastReceipt = _keep,
  }) =>
      PosState(
        loading: loading ?? this.loading,
        products: products ?? this.products,
        cart: cart ?? this.cart,
        pays: pays ?? this.pays,
        shift: identical(shift, _keep) ? this.shift : shift as ShiftState?,
        branchId: branchId ?? this.branchId,
        warehouseId: identical(warehouseId, _keep) ? this.warehouseId : warehouseId as String?,
        isReturn: isReturn ?? this.isReturn,
        held: held ?? this.held,
        custs: custs ?? this.custs,
        custId: custId ?? this.custId,
        returnInvoices: returnInvoices ?? this.returnInvoices,
        returnInvoiceId: returnInvoiceId ?? this.returnInvoiceId,
        returnLines: returnLines ?? this.returnLines,
        returnQty: returnQty ?? this.returnQty,
        chosen: chosen ?? this.chosen,
        msg: msg ?? this.msg,
        pending: pending ?? this.pending,
        busy: busy ?? this.busy,
        lastReceipt: identical(lastReceipt, _keep) ? this.lastReceipt : lastReceipt as ReceiptData?,
      );
}

const Object _keep = Object();

Totals totalsOf(Cart c) => cl.totals(c);

class PosController extends StateNotifier<PosState> {
  PosController(this._ref, this.repo, this.ctx) : super(const PosState()) {
    unawaited(init());
  }
  final Ref _ref;
  final PosRepository repo;
  final SessionContext ctx;
  ScanState _scan = const ScanState();
  Map<String, Product> _byCode = <String, Product>{};

  bool get canOverride => <String>['cfo', 'branch_manager'].contains(ctx.profile.role.wire);
  HwSettings get _hw => _ref.read(hwProvider);

  void _say(String m) {
    if (mounted) state = state.copyWith(msg: m);
  }

  Future<void> init() async {
    final String defBranch = ctx.profile.branchIds.isNotEmpty ? ctx.profile.branchIds.first : (ctx.branches.isNotEmpty ? ctx.branches.first.id : '');
    final ShiftState? sh = await repo.currentShift();
    final String branch = sh?.branchId.isNotEmpty == true ? sh!.branchId : defBranch;
    final List<Product> prods = await repo.localProducts();
    _index(prods);
    state = state.copyWith(
      loading: false,
      products: prods,
      shift: sh,
      branchId: branch,
      custs: await repo.localCustomers(),
      pending: await repo.store.pendingCount(),
    );
    unawaited(_loadWarehouse(branch));
    unawaited(_refreshRemote());
  }

  void _index(List<Product> ps) {
    _byCode = <String, Product>{for (final Product p in ps) for (final String b in p.barcodes) b: p};
  }

  Future<void> _refreshRemote() async {
    try {
      await repo.refreshCustomers();
      final List<LocalCust> c = await repo.localCustomers();
      if (mounted) state = state.copyWith(custs: c);
    } catch (_) {}
    try {
      await repo.refreshProducts();
      final List<Product> p = await repo.localProducts();
      _index(p);
      if (mounted) state = state.copyWith(products: p);
    } catch (_) {
      _say('تعذّر تحديث المنتجات، شغّال بآخر نسخة محفوظة');
    }
  }

  Future<void> refresh() async {
    state = state.copyWith(busy: true);
    await _refreshRemote();
    if (mounted) state = state.copyWith(busy: false, pending: await repo.store.pendingCount());
  }

  Future<void> _loadWarehouse(String branch) async {
    if (branch.isEmpty) {
      state = state.copyWith(warehouseId: null);
      return;
    }
    try {
      final String? w = await repo.branchWarehouse(branch);
      if (mounted && state.branchId == branch) state = state.copyWith(warehouseId: w ?? ctx.warehouseId);
    } catch (_) {
      if (mounted) state = state.copyWith(warehouseId: ctx.warehouseId);
    }
  }

  Future<void> setBranch(String id) async {
    state = state.copyWith(branchId: id, warehouseId: null);
    await _loadWarehouse(id);
  }

  // ------------------------------------------------------------ shift
  Future<void> openShift(Minor opening) async {
    if (state.branchId.isEmpty) return _say('مفيش فرع متربط بحسابك');
    if (state.warehouseId == null || state.warehouseId!.isEmpty) {
      return _say('الفرع ده مفيهوش مخزن فرعي نشط. أنشئ المخزن قبل فتح الوردية.');
    }
    final ShiftState sh = await repo.openShift(state.branchId, opening);
    state = state.copyWith(shift: sh, msg: '', pending: await repo.store.pendingCount());
    _kick();
  }

  Future<ShiftReport?> xReport() async => state.shift == null ? null : repo.xReport(state.shift!);

  Future<ShiftReport?> closeShift(Minor counted) async {
    final ShiftState? sh = state.shift;
    if (sh == null) return null;
    final ShiftReport rep = await repo.closeShift(sh, counted);
    state = state.copyWith(shift: null, cart: const Cart(), pays: const <Payment>[], pending: await repo.store.pendingCount());
    _kick();
    return rep;
  }

  // ------------------------------------------------------------ cart
  void _requireShift() {
    if (state.shift == null) throw Exception('افتح الوردية الأول');
  }

  void addProduct(Product p) {
    try {
      _requireShift();
    } catch (e) {
      return _say('$e'.replaceFirst('Exception: ', ''));
    }
    if (state.isReturn) return _say('في وضع المرتجع اختار الفاتورة الأصلية وحدد أصنافها أولاً.');
    state = state.copyWith(msg: '', cart: cl.addProduct(state.cart, p));
  }

  void addUnit(Product p, String unitName) {
    if (state.shift == null) return _say('افتح الوردية الأول');
    state = state.copyWith(msg: '', cart: cl.addProduct(state.cart, p, unitName: unitName));
  }

  void onScan(String raw) {
    if (state.isReturn) return _say('في وضع المرتجع اختار الفاتورة الأصلية وحدد أصنافها أولاً.');
    if (state.shift == null) return _say('افتح الوردية الأول');
    final ScanDecision r = acceptScan(_scan, raw, DateTime.now().millisecondsSinceEpoch, debounceMs: _hw.debounceMs, multiItemRapid: _hw.multiItemRapid);
    if (!r.ok) return;
    _scan = r.next;
    final Product? p = _byCode[raw.trim()];
    if (p == null) return _say('${isValidBarcode(raw.trim()) ? 'باركود غير مسجّل: ' : 'باركود غير صالح: '}$raw');
    state = state.copyWith(msg: '', cart: cl.addProduct(state.cart, p));
  }

  void changeQty(int i, double q) => state = state.copyWith(cart: cl.setQty(state.cart, i, q));

  void percentDiscount(int i, double rate) {
    if (needsSupervisor(ctx.profile.role, rate)) return _say('الخصم ده محتاج موافقة مشرف');
    state = state.copyWith(cart: cl.applyPercentDiscount(state.cart, i, rate));
  }

  void clearCart() => state = state.copyWith(cart: const Cart(), pays: const <Payment>[], msg: '');

  void holdOrRecall() {
    if (state.cart.lines.isNotEmpty) {
      state = state.copyWith(held: <Cart>[...state.held, state.cart], cart: const Cart(), pays: const <Payment>[]);
    } else if (state.held.isNotEmpty) {
      state = state.copyWith(cart: state.held.last, held: state.held.sublist(0, state.held.length - 1));
    }
  }

  // ------------------------------------------------------------ payments
  /// دفعة جديدة؛ بيرجّع false لو مرفوضة (والسبب في msg).
  bool addPay(PayMethod m, Minor amount) {
    if (amount <= 0) return false;
    if (m == PayMethod.credit && state.cust == null) {
      _say('اختار العميل الأول للبيع الآجل');
      return false;
    }
    state = state.copyWith(pays: <Payment>[...state.pays, m == PayMethod.credit ? Payment(m, amount, state.custId) : Payment(m, amount)], msg: '');
    return true;
  }

  void removePay(int i) => state = state.copyWith(pays: <Payment>[for (int j = 0; j < state.pays.length; j++) if (j != i) state.pays[j]]);

  void selectCustomer(String id) => state = state.copyWith(custId: id);

  Future<void> newCustomer(String name, String phone) async {
    if (name.trim().isEmpty) return;
    final List<LocalCust> l = await repo.addCustomer(name, phone);
    state = state.copyWith(custs: l, custId: l.last.id, pending: await repo.store.pendingCount());
  }

  // ------------------------------------------------------------ returns
  Future<void> setReturnMode(bool on) async {
    state = state.copyWith(
      isReturn: on,
      cart: const Cart(),
      pays: const <Payment>[],
      custId: '',
      returnInvoiceId: '',
      returnLines: const <ReturnLine>[],
      returnQty: const <String, double>{},
      chosen: const <ChosenReturn>[],
      returnInvoices: const <ReturnInvoiceHead>[],
      msg: '',
    );
    if (!on || state.branchId.isEmpty) return;
    try {
      final List<ReturnInvoiceHead> l = await repo.returnableInvoices(state.branchId);
      if (mounted && state.isReturn) state = state.copyWith(returnInvoices: l);
    } catch (e) {
      _say('تعذر تحميل فواتير المرتجع: ${_clean(e)}');
    }
  }

  Future<void> loadReturnInvoice(String id) async {
    state = state.copyWith(returnInvoiceId: id, returnLines: const <ReturnLine>[], returnQty: const <String, double>{}, cart: const Cart(), pays: const <Payment>[], chosen: const <ChosenReturn>[]);
    if (id.isEmpty) {
      state = state.copyWith(custId: '');
      return;
    }
    _say('جاري تحميل تفاصيل الفاتورة الأصلية…');
    try {
      final r = await repo.loadReturnLines(id, state.branchId);
      state = state.copyWith(
        returnLines: r.lines,
        custId: r.customerId ?? '',
        msg: r.lines.isEmpty ? 'الفاتورة الأصلية لا تحتوي على أصناف قابلة للمرتجع.' : 'حدد الكمية المطلوب إرجاعها من كل صنف.',
      );
    } catch (e) {
      _say(_clean(e));
    }
  }

  void setReturnQty(String lineId, double q) => state = state.copyWith(returnQty: <String, double>{...state.returnQty, lineId: q});

  void applyReturnSelection() {
    try {
      final r = repo.buildReturnCart(state.returnLines, state.returnQty);
      state = state.copyWith(cart: r.cart, chosen: r.chosen, pays: const <Payment>[], msg: 'تم تحميل الأصناف المحددة. أدخل وسيلة رد المبلغ ثم أكمل المرتجع.');
    } catch (e) {
      _say(_clean(e));
    }
  }

  // ------------------------------------------------------------ complete
  /// pendingAmount = المبلغ المكتوب في الخانة ولسه ماتضافش كدفعة.
  Future<bool> complete({required PayMethod method, required Minor pendingAmount}) async {
    final ShiftState? sh = state.shift;
    if (sh == null) {
      _say('افتح الوردية الأول');
      return false;
    }
    state = state.copyWith(busy: true);
    try {
      final List<Payment> pays = <Payment>[
        ...state.pays,
        if (pendingAmount > 0) method == PayMethod.credit ? Payment(method, pendingAmount, state.custId) : Payment(method, pendingAmount),
      ];
      final SaleResult r = await repo.completeSale(
        shift: sh,
        branchId: state.branchId,
        warehouseId: state.warehouseId,
        priced: state.priced,
        pays: pays,
        products: state.products,
        hw: HwLike(storeName: _hw.storeName, footer: _hw.footer),
        customerId: state.custId.isEmpty ? null : state.custId,
        customer: state.cust,
        isReturn: state.isReturn,
        returnInvoiceId: state.returnInvoiceId,
        chosen: state.chosen,
      );
      final List<LocalCust> custs = await repo.localCustomers();
      final String cname = state.cust?.name ?? '';
      state = state.copyWith(
        cart: const Cart(),
        pays: const <Payment>[],
        custId: '',
        isReturn: false,
        returnInvoiceId: '',
        returnLines: const <ReturnLine>[],
        returnQty: const <String, double>{},
        chosen: const <ChosenReturn>[],
        custs: custs,
        busy: false,
        lastReceipt: r.receipt,
        pending: await repo.store.pendingCount(),
        msg: 'تمت العملية ${r.receipt.invoiceNo}. الباقي ${fmt(r.receipt.change)}${r.creditAmount != 0 ? ' — آجل ${fmt(r.creditAmount)} على $cname' : ''}',
      );
      if (_hw.autoPrint) {
        unawaited(printReceipt(_hw, r.receipt).then<void>((String _) {}, onError: (Object e) => _say('تعذّرت الطباعة: ${_clean(e)}')));
      }
      _kick();
      return true;
    } catch (e) {
      if (mounted) state = state.copyWith(busy: false, msg: _clean(e));
      return false;
    }
  }

  Future<void> reprintLast() async {
    final ReceiptData? r = state.lastReceipt;
    if (r == null) return;
    try {
      _say(await printReceipt(_hw, r, openDrawer: false));
    } catch (e) {
      _say(_clean(e));
    }
  }

  Future<void> openDrawer() async {
    try {
      await kickDrawer(_hw);
    } catch (e) {
      _say(_clean(e));
    }
  }

  void _kick() {
    unawaited(_ref.read(syncEngineProvider).syncNow().then((SyncReport r) async {
      if (mounted) state = state.copyWith(pending: r.left);
    }));
  }

  Future<void> syncNow() async {
    final SyncReport r = await _ref.read(syncEngineProvider).syncNow();
    if (mounted) state = state.copyWith(pending: r.left, msg: r.error != null ? 'فشلت المزامنة: ${r.error}' : 'تمت المزامنة');
  }

  String _clean(Object e) => '$e'.replaceFirst('Exception: ', '');
}

final AutoDisposeStateNotifierProvider<PosController, PosState> posControllerProvider =
    StateNotifierProvider.autoDispose<PosController, PosState>((Ref ref) {
  final SessionContext ctx = ref.watch(sessionContextProvider)!;
  final LocalStore store = ref.watch(localStoreProvider);
  return PosController(ref, PosRepository(ctx, store, ref.watch(appDatabaseProvider)), ctx);
});
