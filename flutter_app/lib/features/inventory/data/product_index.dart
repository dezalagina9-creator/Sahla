// فهرس الأصناف المحلي (باركود → صنف) للمسح أوفلاين في الجرد وتحديد الأماكن.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/logic/pos_models.dart';
import 'package:sahla/core/storage/local_store.dart';

class ProductIndex {
  const ProductIndex(this.byCode, this.byId);
  final Map<String, Product> byCode;
  final Map<String, Product> byId;
  String name(String id) => byId[id]?.name ?? id.substring(0, id.length < 8 ? id.length : 8);
}

final AutoDisposeFutureProvider<ProductIndex> productIndexProvider = FutureProvider.autoDispose<ProductIndex>((Ref ref) async {
  final List<Product> ps = (await ref.watch(appDatabaseProvider).allProducts()).map(Product.fromJson).toList();
  return ProductIndex(<String, Product>{for (final Product p in ps) for (final String b in p.barcodes) b: p}, <String, Product>{for (final Product p in ps) p.id: p});
});
