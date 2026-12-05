// hide Category: clashes with our own Category model class below.
import 'package:flutter/foundation.dart' hide Category;

import '../data/local_db.dart';
import '../data/sync_service.dart';
import '../models.dart';

/// Catalog data (categories, subcategories, products) - all served from the
/// local SQLite database for instant offline browsing. Mutations mark rows
/// dirty and SyncService pushes them when online.
class CatalogProvider extends ChangeNotifier {
  List<Category> categories = [];
  List<Subcategory> subcategories = [];
  List<Product> products = [];

  Future<void> reload() async {
    final db = LocalDb.I;
    categories = await db.activeCategories();
    subcategories = await db.activeSubcategories();
    products = await db.activeProducts();
    await db.purgeOldTombstones();
    notifyListeners();
  }

  // ----------------------------- helpers -----------------------------

  List<Subcategory> subsOf(String categoryId) =>
      subcategories.where((s) => s.categoryId == categoryId).toList();

  /// Catalog level 3: out-of-stock products are removed from the active
  /// catalog immediately.
  List<Product> catalogProductsOf(String subcategoryId) => products
      .where((p) => p.subcategoryId == subcategoryId && !p.stockOut)
      .toList();

  /// Inventory list: everything visible (also out-of-stock, for managing).
  List<Product> get inventoryProducts {
    final catIds = categories.map((c) => c.id).toSet();
    final subIds = subcategories
        .where((s) => catIds.contains(s.categoryId))
        .map((s) => s.id)
        .toSet();
    return products.where((p) => subIds.contains(p.subcategoryId)).toList();
  }

  /// Inventory level 3: all products of one subcategory, including
  /// out-of-stock ones (they are managed here, hidden from the catalog).
  List<Product> inventoryProductsOf(String subcategoryId) =>
      products.where((p) => p.subcategoryId == subcategoryId).toList();

  List<Subcategory> get visibleSubcategories {
    final catIds = categories.map((c) => c.id).toSet();
    return subcategories.where((s) => catIds.contains(s.categoryId)).toList();
  }

  String subcategoryName(String subId) {
    for (final s in subcategories) {
      if (s.id == subId) return s.name;
    }
    return '';
  }

  String categoryNameOfSub(String subId) {
    for (final s in subcategories) {
      if (s.id == subId) {
        for (final c in categories) {
          if (c.id == s.categoryId) return c.name;
        }
      }
    }
    return '';
  }

  // -------------------------- categories ------------------------------

  Future<void> addCategory(String name, String? photoPath, String? photoBase64) async {
    final c = Category(
      id: newEntityId('cat'),
      name: name.trim(),
      photoPath: photoPath,
      photoBase64: photoBase64,
      sortIndex: nowMs(),
      deleted: false,
      dirty: true,
      updatedAt: nowMs(),
    );
    await LocalDb.I.upsertCategory(c);
    await reload();
    SyncService.I.schedule();
  }

  Future<void> renameCategory(String id, String name) async {
    final c = _findCategory(id);
    if (c == null) return;
    c.name = name.trim();
    c.dirty = true;
    c.updatedAt = nowMs();
    await LocalDb.I.upsertCategory(c);
    await reload();
    SyncService.I.schedule();
  }

  Future<void> updateCategoryThumb(String id, String? photoPath, String? photoBase64) async {
    final c = _findCategory(id);
    if (c == null) return;
    if (photoPath != null) c.photoPath = photoPath;
    c.photoBase64 = photoBase64;
    c.dirty = true;
    c.updatedAt = nowMs();
    await LocalDb.I.upsertCategory(c);
    await reload();
    SyncService.I.schedule();
  }

  Future<void> deleteCategory(Category c) async {
    // Children are not destroyed - they are hidden because the parent is
    // deleted, so restoring the category brings everything back.
    await LocalDb.I.addTombstone('category', c.toMap(), c.name);
    c.deleted = true;
    c.dirty = true;
    c.updatedAt = nowMs();
    await LocalDb.I.upsertCategory(c);
    await reload();
    SyncService.I.schedule();
  }

  // ------------------------- subcategories -----------------------------

  Future<void> addSubcategory(String categoryId, String name, String? photoPath, String? photoBase64) async {
    final s = Subcategory(
      id: newEntityId('sub'),
      categoryId: categoryId,
      name: name.trim(),
      photoPath: photoPath,
      photoBase64: photoBase64,
      sortIndex: nowMs(),
      deleted: false,
      dirty: true,
      updatedAt: nowMs(),
    );
    await LocalDb.I.upsertSubcategory(s);
    await reload();
    SyncService.I.schedule();
  }

  Future<void> renameSubcategory(String id, String name) async {
    final s = _findSubcategory(id);
    if (s == null) return;
    s.name = name.trim();
    s.dirty = true;
    s.updatedAt = nowMs();
    await LocalDb.I.upsertSubcategory(s);
    await reload();
    SyncService.I.schedule();
  }

  Future<void> updateSubcategoryThumb(String id, String? photoPath, String? photoBase64) async {
    final s = _findSubcategory(id);
    if (s == null) return;
    if (photoPath != null) s.photoPath = photoPath;
    s.photoBase64 = photoBase64;
    s.dirty = true;
    s.updatedAt = nowMs();
    await LocalDb.I.upsertSubcategory(s);
    await reload();
    SyncService.I.schedule();
  }

  Future<void> deleteSubcategory(Subcategory s) async {
    await LocalDb.I.addTombstone('subcategory', s.toMap(), s.name);
    s.deleted = true;
    s.dirty = true;
    s.updatedAt = nowMs();
    await LocalDb.I.upsertSubcategory(s);
    await reload();
    SyncService.I.schedule();
  }

  // ---------------------------- products -------------------------------

  Future<void> addProduct({
    required String subcategoryId,
    required String name,
    required double rate,
    required List<String> sizes,
    required List<String> variants,
    Map<String, int> variantQty = const {},
    String? photoPath,
    String? photoBase64,
  }) async {
    final p = Product(
      id: newEntityId('prd'),
      subcategoryId: subcategoryId,
      name: name.trim(),
      rate: rate,
      sizes: sizes,
      variants: variants,
      variantQty: variantQty,
      photoPath: photoPath,
      photoBase64: photoBase64,
      stockOut: false,
      deleted: false,
      dirty: true,
      updatedAt: nowMs(),
    );
    await LocalDb.I.upsertProduct(p);
    await reload();
    SyncService.I.schedule();
  }

  Product? productById(String id) {
    for (final p in products) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// Out of stock products disappear from the active catalog on this device
  /// and (after sync) on every device of the vendor.
  Future<void> setStockOut(Product p, bool out) async {
    p.stockOut = out;
    p.dirty = true;
    p.updatedAt = nowMs();
    await LocalDb.I.upsertProduct(p);
    await reload();
    SyncService.I.schedule();
  }

  /// Full product edit: name, rate, subcategory, variant labels and their
  /// default "+" quantities. Stock-out labels that no longer exist are
  /// pruned so the catalog never shows a ghost variant.
  Future<void> updateProduct({
    required Product product,
    required String name,
    required double rate,
    required String subcategoryId,
    required List<String> variants,
    required Map<String, int> variantQty,
  }) async {
    product.name = name.trim();
    product.rate = rate;
    product.subcategoryId = subcategoryId;
    product.variants = variants;
    product.variantQty = variantQty;
    product.stockOutVariants =
        product.stockOutVariants.where(variants.contains).toList();
    product.dirty = true;
    product.updatedAt = nowMs();
    await LocalDb.I.upsertProduct(product);
    await reload();
    SyncService.I.schedule();
  }

  /// Partial out of stock: ONE variant label (e.g. only "B" of an A+B
  /// product) is marked out of stock in red. The other variants stay active
  /// in the catalog. Toggling back returns the variant to In Stock.
  Future<void> setVariantStockOut(String productId, String label, bool out) async {
    final p = productById(productId);
    if (p == null || label.isEmpty) return;
    final labels = <String>{...p.stockOutVariants};
    if (out) {
      labels.add(label);
    } else {
      labels.remove(label);
    }
    p.stockOutVariants = labels.toList();
    p.dirty = true;
    p.updatedAt = nowMs();
    await LocalDb.I.upsertProduct(p);
    await reload();
    SyncService.I.schedule();
  }

  /// Replaces a product photo (keeps name, variants and quantities).
  Future<void> replaceProductPhoto(Product p, String photoPath, String? photoBase64) async {
    p.photoPath = photoPath;
    p.photoBase64 = photoBase64;
    p.dirty = true;
    p.updatedAt = nowMs();
    await LocalDb.I.upsertProduct(p);
    await reload();
    SyncService.I.schedule();
  }

  Future<void> deleteProduct(Product p) async {
    await LocalDb.I.addTombstone('product', p.toMap(), p.name);
    p.deleted = true;
    p.dirty = true;
    p.updatedAt = nowMs();
    await LocalDb.I.upsertProduct(p);
    await reload();
    SyncService.I.schedule();
  }

  // --------------------------- internals -------------------------------

  Category? _findCategory(String id) {
    for (final c in categories) {
      if (c.id == id) return c;
    }
    return null;
  }

  Subcategory? _findSubcategory(String id) {
    for (final s in subcategories) {
      if (s.id == id) return s;
    }
    return null;
  }
}
