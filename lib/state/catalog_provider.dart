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
