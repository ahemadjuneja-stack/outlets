import 'dart:convert';
import 'dart:math';

/// Generates a reasonably unique local id.
String newEntityId(String prefix) {
  final r = Random();
  return '${prefix}_${DateTime.now().millisecondsSinceEpoch}_${r.nextInt(0x7FFFFFFF).toRadixString(36)}';
}

int nowMs() => DateTime.now().millisecondsSinceEpoch;

class Category {
  final String id;
  String name;
  String? photoPath; // relative path inside app private storage
  String? photoBase64; // downscaled copy synced through Firestore
  int sortIndex;
  bool deleted;
  bool dirty;
  int updatedAt;

  Category({
    required this.id,
    required this.name,
    this.photoPath,
    this.photoBase64,
    this.sortIndex = 0,
    this.deleted = false,
    this.dirty = false,
    required this.updatedAt,
  });

  factory Category.fromMap(Map<String, dynamic> m) => Category(
        id: m['id'] as String,
        name: (m['name'] ?? '') as String,
        photoPath: m['photo_path'] as String?,
        photoBase64: m['photo_base64'] as String?,
        sortIndex: (m['sort_index'] as int? ?? 0),
        deleted: (m['deleted'] as int? ?? 0) == 1,
        dirty: (m['dirty'] as int? ?? 0) == 1,
        updatedAt: (m['updated_at'] as int? ?? 0),
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'photo_path': photoPath,
        'photo_base64': photoBase64,
        'sort_index': sortIndex,
        'deleted': deleted ? 1 : 0,
        'dirty': dirty ? 1 : 0,
        'updated_at': updatedAt,
      };

  Map<String, dynamic> toRemoteMap() => {
        'name': name,
        'photoBase64': photoBase64,
        'sortIndex': sortIndex,
        'deleted': deleted,
        'updatedAt': updatedAt,
      };
}

class Subcategory {
  final String id;
  final String categoryId;
  String name;
  String? photoPath;
  String? photoBase64;
  int sortIndex;
  bool deleted;
  bool dirty;
  int updatedAt;

  Subcategory({
    required this.id,
    required this.categoryId,
    required this.name,
    this.photoPath,
    this.photoBase64,
    this.sortIndex = 0,
    this.deleted = false,
    this.dirty = false,
    required this.updatedAt,
  });

  factory Subcategory.fromMap(Map<String, dynamic> m) => Subcategory(
        id: m['id'] as String,
        categoryId: (m['category_id'] ?? '') as String,
        name: (m['name'] ?? '') as String,
        photoPath: m['photo_path'] as String?,
        photoBase64: m['photo_base64'] as String?,
        sortIndex: (m['sort_index'] as int? ?? 0),
        deleted: (m['deleted'] as int? ?? 0) == 1,
        dirty: (m['dirty'] as int? ?? 0) == 1,
        updatedAt: (m['updated_at'] as int? ?? 0),
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'category_id': categoryId,
        'name': name,
        'photo_path': photoPath,
        'photo_base64': photoBase64,
        'sort_index': sortIndex,
        'deleted': deleted ? 1 : 0,
        'dirty': dirty ? 1 : 0,
        'updated_at': updatedAt,
      };

  Map<String, dynamic> toRemoteMap() => {
        'categoryId': categoryId,
        'name': name,
        'photoBase64': photoBase64,
        'sortIndex': sortIndex,
        'deleted': deleted,
        'updatedAt': updatedAt,
      };
}

class Product {
  final String id;
  /// Editable: the vendor can move a product to another subcategory.
  String subcategoryId;
  String name;
  double rate;
  List<String> sizes; // whatever custom sizes the vendor typed
  List<String> variants; // free-text variants typed by the vendor
  /// Default (minimum) quantity per variant label - the first "+" tap in
  /// the catalog adds this many pieces at once.
  Map<String, int> variantQty;
  /// Individual variant labels marked out of stock ("partial" out of
  /// stock: e.g. only "B" of A+B is unavailable).
  List<String> stockOutVariants;
  String? photoPath;
  String? photoBase64;
  bool stockOut;
  bool deleted;
  bool dirty;
  int updatedAt;

  Product({
    required this.id,
    required this.subcategoryId,
    required this.name,
    required this.rate,
    this.sizes = const [],
    this.variants = const [],
    this.variantQty = const {},
    this.stockOutVariants = const [],
    this.photoPath,
    this.photoBase64,
    this.stockOut = false,
    this.deleted = false,
    this.dirty = false,
    required this.updatedAt,
  });

  /// Default cart step for a variant label (min 1).
  int defaultQtyOf(String label) {
    final q = variantQty[label];
    if (q == null || q < 1) return 1;
    return q;
  }

  /// True when this exact variant label is marked out of stock.
  bool variantStockOut(String label) => stockOutVariants.contains(label);

  static List<String> _list(String? json) {
    if (json == null || json.isEmpty) return const [];
    try {
      final l = jsonDecode(json);
      if (l is List) return l.map((e) => e.toString()).toList();
    } catch (_) {}
    return const [];
  }

  static Map<String, int> _intMap(dynamic v) {
    if (v == null) return const {};
    try {
      if (v is String) {
        if (v.isEmpty) return const {};
        v = jsonDecode(v);
      }
      if (v is Map) {
        return v.map((k, val) {
          final q = val is num ? val.toInt() : 1;
          return MapEntry(k.toString(), q < 1 ? 1 : q);
        });
      }
    } catch (_) {}
    return const {};
  }

  factory Product.fromMap(Map<String, dynamic> m) => Product(
        id: m['id'] as String,
        subcategoryId: (m['subcategory_id'] ?? '') as String,
        name: (m['name'] ?? '') as String,
        rate: (m['rate'] as num? ?? 0).toDouble(),
        sizes: _list(m['sizes'] as String?),
        variants: _list(m['variants'] as String?),
        variantQty: _intMap(m['variant_qty']),
        stockOutVariants: _list(m['stockout_variants'] as String?),
        photoPath: m['photo_path'] as String?,
        photoBase64: m['photo_base64'] as String?,
        stockOut: (m['stock_out'] as int? ?? 0) == 1,
        deleted: (m['deleted'] as int? ?? 0) == 1,
        dirty: (m['dirty'] as int? ?? 0) == 1,
        updatedAt: (m['updated_at'] as int? ?? 0),
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'subcategory_id': subcategoryId,
        'name': name,
        'rate': rate,
        'sizes': jsonEncode(sizes),
        'variants': jsonEncode(variants),
        'variant_qty': jsonEncode(variantQty),
        'stockout_variants': jsonEncode(stockOutVariants),
        'photo_path': photoPath,
        'photo_base64': photoBase64,
        'stock_out': stockOut ? 1 : 0,
        'deleted': deleted ? 1 : 0,
        'dirty': dirty ? 1 : 0,
        'updated_at': updatedAt,
      };

  Map<String, dynamic> toRemoteMap() => {
        'subcategoryId': subcategoryId,
        'name': name,
        'rate': rate,
        'sizes': sizes,
        'variants': variants,
        'variantQty': variantQty,
        'stockOutVariants': stockOutVariants,
        'photoBase64': photoBase64,
        'stockOut': stockOut,
        'deleted': deleted,
        'updatedAt': updatedAt,
      };
}

class CartItem {
  int? dbId;
  final String productId;
  final String name;
  final double rate;
  final String size;
  final String variant;
  int qty;
  /// Private-storage file of the product photo. The FILE is the source of
  /// truth; base64 is only a transport copy for Firestore and is loaded
  /// on demand, never held in a 1000-row list.
  String? photoPath;
  String? photoBase64;

  CartItem({
    this.dbId,
    required this.productId,
    required this.name,
    required this.rate,
    this.size = '',
    this.variant = '',
    this.qty = 1,
    this.photoPath,
    this.photoBase64,
  });

  factory CartItem.fromMap(Map<String, dynamic> m) => CartItem(
        dbId: m['id'] as int?,
        productId: (m['product_id'] ?? '') as String,
        name: (m['name'] ?? '') as String,
        rate: (m['rate'] as num? ?? 0).toDouble(),
        size: (m['size'] ?? '') as String,
        variant: (m['variant'] ?? '') as String,
        qty: (m['qty'] as int? ?? 1),
        photoPath: m['photo_path'] as String?,
        photoBase64: m['photo_base64'] as String?,
      );

  Map<String, dynamic> toMap() => {
        'product_id': productId,
        'name': name,
        'rate': rate,
        'size': size,
        'variant': variant,
        'qty': qty,
        'photo_path': photoPath,
        'photo_base64': photoBase64,
      };
}

class OrderItem {
  int? dbId;
  final String orderId;
  final String productId;
  final String name;
  final double rate;
  final String size;
  final String variant;
  final int qty;
  /// File in private storage (preferred) + base64 transport copy (loaded
  /// only when pushing to Firestore, never in list queries).
  String? photoPath;
  String? photoBase64;

  OrderItem({
    this.dbId,
    required this.orderId,
    required this.productId,
    required this.name,
    required this.rate,
    this.size = '',
    this.variant = '',
    required this.qty,
    this.photoPath,
    this.photoBase64,
  });

  factory OrderItem.fromMap(Map<String, dynamic> m) => OrderItem(
        dbId: m['id'] as int?,
        orderId: (m['order_id'] ?? '') as String,
        productId: (m['product_id'] ?? '') as String,
        name: (m['name'] ?? '') as String,
        rate: (m['rate'] as num? ?? 0).toDouble(),
        size: (m['size'] ?? '') as String,
        variant: (m['variant'] ?? '') as String,
        qty: (m['qty'] as int? ?? 1),
        photoPath: m['photo_path'] as String?,
        photoBase64: m['photo_base64'] as String?,
      );

  Map<String, dynamic> toMap() => {
        'order_id': orderId,
        'product_id': productId,
        'name': name,
        'rate': rate,
        'size': size,
        'variant': variant,
        'qty': qty,
        'photo_path': photoPath,
        'photo_base64': photoBase64,
      };

  Map<String, dynamic> toRemoteMap() => {
    'productId': productId,
    'name': name,
    'rate': rate,
    'size': size,
    'variant': variant,
    'qty': qty,
    'photoBase64': photoBase64,
  };
}

class Order {
  final String id;
  final String customerName;
  final String shopName;
  final String city;
  final String address;
  final String mobile;
  /// Customer note / instructions typed at checkout (optional).
  final String note;
  String status; // 'new' | 'packed'
  final double total;
  final int itemsCount;
  final int createdAt;
  int updatedAt;
  bool dirty;
  List<OrderItem> items;

  Order({
    required this.id,
    required this.customerName,
    required this.shopName,
    required this.city,
    required this.address,
    required this.mobile,
    this.note = '',
    required this.status,
    required this.total,
    required this.itemsCount,
    required this.createdAt,
    required this.updatedAt,
    this.dirty = false,
    this.items = const [],
  });

  bool get isPacked => status == 'packed';

  /// Cancelled orders are kept in history but are no longer shop work.
  bool get isCancelled => status == 'cancelled';

  /// Still needs action (not packed and not cancelled).
  bool get isOpen => !isPacked && !isCancelled;

  factory Order.fromMap(Map<String, dynamic> m, {List<OrderItem> items = const []}) => Order(
        id: m['id'] as String,
        customerName: (m['customer_name'] ?? '') as String,
        shopName: (m['shop_name'] ?? '') as String,
        city: (m['city'] ?? '') as String,
        address: (m['address'] ?? '') as String,
        mobile: (m['mobile'] ?? '') as String,
        note: (m['note'] ?? '') as String,
        status: (m['status'] ?? 'new') as String,
        total: (m['total'] as num? ?? 0).toDouble(),
        itemsCount: (m['items_count'] as int? ?? 0),
        createdAt: (m['created_at'] as int? ?? 0),
        updatedAt: (m['updated_at'] as int? ?? 0),
        dirty: (m['dirty'] as int? ?? 0) == 1,
        items: items,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'customer_name': customerName,
        'shop_name': shopName,
        'city': city,
        'address': address,
        'mobile': mobile,
        'note': note,
        'status': status,
        'total': total,
        'items_count': itemsCount,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'dirty': dirty ? 1 : 0,
      };

  Map<String, dynamic> toRemoteMap() => {
        'customerName': customerName,
        'shopName': shopName,
        'city': city,
        'address': address,
        'mobile': mobile,
        'note': note,
        'status': status,
        'total': total,
        'itemsCount': itemsCount,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
      };
}

class Tombstone {
  final int id;
  final String entityType; // 'category' | 'subcategory' | 'product'
  final String entityId;
  final String name;
  final int deletedAt;

  Tombstone({
    required this.id,
    required this.entityType,
    required this.entityId,
    required this.name,
    required this.deletedAt,
  });

  factory Tombstone.fromMap(Map<String, dynamic> m) => Tombstone(
        id: m['id'] as int,
        entityType: (m['entity_type'] ?? '') as String,
        entityId: (m['entity_id'] ?? '') as String,
        name: (m['name'] ?? '') as String,
        deletedAt: (m['deleted_at'] as int? ?? 0),
      );
}

/// One line item of an INBOUND order - placed by a customer through
/// the share-catalog web link. Photos come from the vendor's own local
/// catalog at render time (productId lookup) so every line item can
/// show its product thumbnail while packing.
class InboundItem {
  final String productId;
  final String name;
  final double rate;
  final String size;
  final String variant;
  final int qty;

  const InboundItem({
    required this.productId,
    required this.name,
    required this.rate,
    this.size = '',
    this.variant = '',
    required this.qty,
  });

  factory InboundItem.fromMap(Map<String, dynamic> m) => InboundItem(
        productId: (m['productId'] ?? '') as String,
        name: (m['name'] ?? '') as String,
        rate: (m['rate'] as num? ?? 0).toDouble(),
        size: (m['size'] ?? '') as String,
        variant: (m['variant'] ?? '') as String,
        qty: (m['qty'] as int? ?? 1),
      );

  Map<String, dynamic> toMap() => {
        'productId': productId,
        'name': name,
        'rate': rate,
        'size': size,
        'variant': variant,
        'qty': qty,
      };
}

/// An order placed by a CUSTOMER through the share-catalog web link.
/// Written by the submitOrder Cloud Function with status 'new'; the
/// vendor accepts it (it becomes a normal local order) or rejects it.
class InboundOrder {
  final String id;
  final String orderNumber;
  final String customerName;
  final String shopName;
  final String city;
  /// Optional delivery address collected in the checkout's "More"
  /// section (empty when the customer skipped it).
  final String address;
  final String mobile;
  final String note;
  final String status; // 'new' | 'accepted' | 'rejected'
  final double total;
  final int createdAt;
  final List<InboundItem> items;

  InboundOrder({
    required this.id,
    required this.orderNumber,
    required this.customerName,
    required this.shopName,
    required this.city,
    this.address = '',
    required this.mobile,
    required this.note,
    required this.status,
    required this.total,
    required this.createdAt,
    required this.items,
  });

  bool get isNew => status == 'new';

  int get itemsCount => items.length;

  Map<String, dynamic> toMap() => {
        'id': id,
        'orderNumber': orderNumber,
        'customerName': customerName,
        'shopName': shopName,
        'city': city,
        'address': address,
        'mobile': mobile,
        'note': note,
        'status': status,
        'total': total,
        'createdAt': createdAt,
        'items': [for (final i in items) i.toMap()],
      };

  factory InboundOrder.fromMap(Map<String, dynamic> m) => InboundOrder(
        id: (m['id'] ?? '') as String,
        orderNumber: (m['orderNumber'] ?? '') as String,
        customerName: (m['customerName'] ?? '') as String,
        shopName: (m['shopName'] ?? '') as String,
        city: (m['city'] ?? '') as String,
        address: (m['address'] ?? '') as String,
        mobile: (m['mobile'] ?? '') as String,
        note: (m['note'] ?? '') as String,
        status: (m['status'] ?? 'new') as String,
        total: (m['total'] as num? ?? 0).toDouble(),
        createdAt: (m['createdAt'] as int? ?? 0),
        items: [
          for (final raw in (m['items'] as List? ?? const []))
            InboundItem.fromMap(Map<String, dynamic>.from(raw as Map)),
        ],
      );
}
