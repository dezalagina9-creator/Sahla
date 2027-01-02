// نماذج الكاشير (مطابقة لـ src/core/types.ts).
import 'money.dart';

class ProductUnit {
  const ProductUnit({required this.name, required this.factor, this.barcode});
  final String name;
  final double factor; // كام وحدة أساسية في الوحدة دي
  final String? barcode;

  factory ProductUnit.fromJson(Map<String, dynamic> j) => ProductUnit(
        name: '${j['name'] ?? ''}',
        factor: (j['factor'] as num? ?? 1).toDouble(),
        barcode: j['barcode'] as String?,
      );
  Map<String, dynamic> toJson() => <String, dynamic>{'name': name, 'factor': factor, if (barcode != null) 'barcode': barcode};
}

class Product {
  const Product({
    required this.id,
    required this.name,
    required this.price,
    this.sku = '',
    this.cost,
    this.taxRate = 0,
    this.unit = '',
    this.barcodes = const <String>[],
    this.trackBatches = false,
    this.categoryId,
    this.units = const <ProductUnit>[],
    this.active = true,
  });
  final String id;
  final String sku;
  final String name;
  final Minor price;
  final Minor? cost;
  final double taxRate;
  final String unit;
  final List<String> barcodes;
  final bool trackBatches;
  final String? categoryId;
  final List<ProductUnit> units;
  final bool active;

  factory Product.fromJson(Map<String, dynamic> j) => Product(
        id: '${j['id']}',
        sku: '${j['sku'] ?? ''}',
        name: '${j['name'] ?? ''}',
        price: (j['price'] as num? ?? 0).toInt(),
        cost: (j['cost'] as num?)?.toInt(),
        taxRate: ((j['taxRate'] ?? j['tax_rate'] ?? 0) as num).toDouble(),
        unit: '${j['unit'] ?? ''}',
        barcodes: ((j['barcodes'] as List<dynamic>?) ?? const <dynamic>[]).map((dynamic e) => '$e').toList(),
        trackBatches: (j['trackBatches'] ?? j['track_batches']) == true,
        categoryId: (j['categoryId'] ?? j['category_id']) as String?,
        units: ((j['units'] as List<dynamic>?) ?? const <dynamic>[])
            .map((dynamic e) => ProductUnit.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        active: j['active'] != false,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'sku': sku,
        'name': name,
        'price': price,
        if (cost != null) 'cost': cost,
        'taxRate': taxRate,
        'unit': unit,
        'barcodes': barcodes,
        'trackBatches': trackBatches,
        if (categoryId != null) 'categoryId': categoryId,
        'units': units.map((ProductUnit u) => u.toJson()).toList(),
        'active': active,
      };
}

class CartLine {
  const CartLine({
    required this.productId,
    required this.name,
    required this.qty,
    required this.unitPrice,
    required this.taxRate,
    this.discount = 0,
    this.unitName,
    this.factor,
    this.manualDiscount = false,
  });
  final String productId;
  final String name;
  final double qty;
  final Minor unitPrice;
  final double taxRate;
  final Minor discount;
  final String? unitName;
  final double? factor;
  final bool manualDiscount;

  CartLine copyWith({double? qty, Minor? discount, bool? manualDiscount}) => CartLine(
        productId: productId,
        name: name,
        qty: qty ?? this.qty,
        unitPrice: unitPrice,
        taxRate: taxRate,
        discount: discount ?? this.discount,
        unitName: unitName,
        factor: factor,
        manualDiscount: manualDiscount ?? this.manualDiscount,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'productId': productId,
        'name': name,
        'qty': qty,
        'unitPrice': unitPrice,
        'taxRate': taxRate,
        'discount': discount,
        if (unitName != null) 'unitName': unitName,
        if (factor != null) 'factor': factor,
        'manualDiscount': manualDiscount,
      };

  factory CartLine.fromJson(Map<String, dynamic> j) => CartLine(
        productId: '${j['productId']}',
        name: '${j['name']}',
        qty: (j['qty'] as num).toDouble(),
        unitPrice: (j['unitPrice'] as num).toInt(),
        taxRate: (j['taxRate'] as num? ?? 0).toDouble(),
        discount: (j['discount'] as num? ?? 0).toInt(),
        unitName: j['unitName'] as String?,
        factor: (j['factor'] as num?)?.toDouble(),
        manualDiscount: j['manualDiscount'] == true,
      );
}

class Cart {
  const Cart([this.lines = const <CartLine>[]]);
  final List<CartLine> lines;
  bool get isEmpty => lines.isEmpty;

  Map<String, dynamic> toJson() => <String, dynamic>{'lines': lines.map((CartLine l) => l.toJson()).toList()};
  factory Cart.fromJson(Map<String, dynamic> j) =>
      Cart(((j['lines'] as List<dynamic>?) ?? const <dynamic>[]).map((dynamic e) => CartLine.fromJson(Map<String, dynamic>.from(e as Map))).toList());
}

class Totals {
  const Totals({required this.subtotal, required this.discount, required this.tax, required this.total});
  final Minor subtotal;
  final Minor discount;
  final Minor tax;
  final Minor total;
}
