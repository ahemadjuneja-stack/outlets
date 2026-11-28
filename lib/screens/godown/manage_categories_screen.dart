import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../data/image_store.dart';
import '../../models.dart';
import '../../state/catalog_provider.dart';
import '../../widgets/common.dart';
import 'thumbnail_crop_screen.dart';

/// ONE place for everything about categories & subcategories:
/// add (name + thumbnail), rename, replace the thumbnail and delete -
/// all from the same screen. Tap any row (or its pencil icon) to edit
/// the name and photo of that category / subcategory.
///
/// Thumbnails have FIXED shapes: categories are 16:9 (wide), subcategories
/// are 1:1 (square). Every photo picked here opens the cropper first so
/// the vendor can drag/zoom to fit the frame.

/// Category thumb ratio (wide 16:9) - same constant everywhere in the app.
const double _catAspect = kCategoryThumbAspect;
/// Subcategory thumb ratio (square 1:1) - same constant everywhere.
const double _subAspect = kSubcategoryThumbAspect;

/// Manages categories and subcategories from one screen.
class ManageCategoriesScreen extends StatefulWidget {
  const ManageCategoriesScreen({super.key});

  @override
  State<ManageCategoriesScreen> createState() => _ManageCategoriesScreenState();
}

class _ManageCategoriesScreenState extends State<ManageCategoriesScreen> {
  String? _subFilterCategoryId;

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogProvider>();
    return Scaffold(
      appBar: AppBar(title: const Text('Categories & Subcategories')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _sectionHeader('CATEGORIES', '${catalog.categories.length}'),
          _hint('Tap a category to rename it or change its photo'),
          _addTile('Add Category', () => _showAddCategoryDialog()),
          ...catalog.categories.map((c) => _categoryRow(catalog, c)),
          const SizedBox(height: 26),
          _sectionHeader('SUBCATEGORIES', '${catalog.subcategories.length}'),
          _hint('Tap a subcategory to rename it or change its photo'),
          _addTile('Add Subcategory', () => _showAddSubcategoryDialog(catalog)),
          _filterRow(catalog),
          ..._filteredSubs(catalog).map((s) => _subRow(catalog, s)),
          const SizedBox(height: 30),
        ],
      ),
    );
  }

  List<Subcategory> _filteredSubs(CatalogProvider catalog) {
    if (_subFilterCategoryId == null) return catalog.subcategories;
    return catalog.subcategories.where((s) => s.categoryId == _subFilterCategoryId).toList();
  }

  Widget _sectionHeader(String title, String count) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 12),
      child: Row(
        children: [
          Text(title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: AppColors.textDim)),
          const SizedBox(width: 10),
          Text(count, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppColors.accent)),
        ],
      ),
    );
  }

  Widget _addTile(String label, VoidCallback onTap) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.accent, width: 1.4),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: SizedBox(
            height: 58,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.add_circle, color: AppColors.accent, size: 28),
                const SizedBox(width: 10),
                Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.accent)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _filterRow(CatalogProvider catalog) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.fieldBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border, width: 1.3),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          isExpanded: true,
          hint: const Text('All categories', style: TextStyle(fontSize: 15.5, color: AppColors.textDim)),
          value: _subFilterCategoryId,
          items: [
            const DropdownMenuItem(value: null, child: Text('All categories', style: TextStyle(fontSize: 15.5))),
            for (final c in catalog.categories)
              DropdownMenuItem(value: c.id, child: Text(c.name, style: const TextStyle(fontSize: 15.5))),
          ],
          onChanged: (v) => setState(() => _subFilterCategoryId = v),
        ),
      ),
    );
  }

  Widget _categoryRow(CatalogProvider catalog, Category c) {
    final subCount = catalog.subsOf(c.id).length;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border, width: 1.2),
      ),
      child: Row(
        children: [
          // Tap the row to edit name + thumbnail.
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => _showEditCategoryDialog(c),
              child: Row(
                children: [
                  RatioThumb(
                    photoPath: c.photoPath,
                    photoBase64: c.photoBase64,
                    aspect: _catAspect, // 16:9
                    width: 92,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 17.5, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 4),
                        Text('$subCount subcategories', style: const TextStyle(fontSize: 13.5, color: AppColors.textDim)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: 'Edit name & thumbnail',
            icon: const Icon(Icons.edit, color: AppColors.accent, size: 24),
            onPressed: () => _showEditCategoryDialog(c),
          ),
          IconButton(
            tooltip: 'Delete category',
            icon: const Icon(Icons.delete_outline, color: AppColors.danger, size: 26),
            onPressed: () => _confirmDeleteCategory(c),
          ),
        ],
      ),
    );
  }

  Widget _subRow(CatalogProvider catalog, Subcategory s) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border, width: 1.2),
      ),
      child: Row(
        children: [
          // Tap the row to edit name + thumbnail.
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => _showEditSubcategoryDialog(s),
              child: Row(
                children: [
                  RatioThumb(
                    photoPath: s.photoPath,
                    photoBase64: s.photoBase64,
                    aspect: _subAspect, // 1:1
                    width: 62,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 17.5, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 4),
                        Text('in ${catalog.categoryNameOfSub(s.id)}',
                            style: const TextStyle(fontSize: 13.5, color: AppColors.textDim)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: 'Edit name & thumbnail',
            icon: const Icon(Icons.edit, color: AppColors.accent, size: 24),
            onPressed: () => _showEditSubcategoryDialog(s),
          ),
          IconButton(
            tooltip: 'Delete subcategory',
            icon: const Icon(Icons.delete_outline, color: AppColors.danger, size: 26),
            onPressed: () => _confirmDeleteSub(catalog, s),
          ),
        ],
      ),
    );
  }

  Widget _hint(String text) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 10),
      child: Text(
        text,
        style: const TextStyle(fontSize: 13, color: AppColors.textDim),
      ),
    );
  }

  /// Picks a photo, opens the crop/adjust screen for the given aspect
  /// ratio, then imports the cropped result. Returns null if the user
  /// cancelled anywhere along the way.
  Future<ImportedPhoto?> _pickThumb(BuildContext ctx, double aspect) async {
    final picked =
        await ImagePicker().pickImage(source: ImageSource.gallery);
    if (picked == null) return null;
    if (!mounted) return null;
    final cropped = await Navigator.of(ctx).push<String>(
      MaterialPageRoute(
        builder: (_) => ThumbnailCropScreen(
          sourcePath: picked.path,
          aspect: aspect,
          title: aspect == _catAspect
              ? 'Category Thumbnail (16:9)'
              : 'Subcategory Thumbnail (1:1)',
        ),
      ),
    );
    if (cropped == null) return null;
    return ImageStore.import(cropped, maxEdge: 640, quality: 68);
  }

  // ----------------------------- dialogs --------------------------------

  Future<void> _showAddCategoryDialog() async {
    final catalog = context.read<CatalogProvider>();
    final name = TextEditingController();
    ImportedPhoto? photo;
    await showDialog(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (dialogCtx, setDialog) => AlertDialog(
          title: const Text('Add Category'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 14),
              Center(
                child: GestureDetector(
                  onTap: () async {
                    final imported = await _pickThumb(dialogCtx, _catAspect);
                    if (imported != null) {
                      setDialog(() => photo = imported);
                    }
                  },
                  child: Container(
                    width: 170,
                    decoration: BoxDecoration(
                      color: AppColors.fieldBg,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.border, width: 1.3),
                    ),
                    child: AspectRatio(
                      aspectRatio: _catAspect, // exact 16:9 preview
                      child: photo == null
                          ? const Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.add_photo_alternate_outlined, size: 30, color: AppColors.accent),
                                SizedBox(height: 6),
                                Text('Thumbnail (16:9)', style: TextStyle(fontSize: 12.5, color: AppColors.textDim)),
                              ],
                            )
                          : ClipRRect(
                              borderRadius: BorderRadius.circular(13),
                              child: SyncedImage(photoPath: photo!.relPath, photoBase64: photo!.base64),
                            ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: name,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Category Name'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogCtx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                if (name.text.trim().isEmpty) return;
                catalog.addCategory(name.text, photo?.relPath, photo?.base64);
                Navigator.pop(dialogCtx);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    name.dispose();
  }

  Future<void> _showAddSubcategoryDialog(CatalogProvider catalog) async {
    if (catalog.categories.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add a category first')),
      );
      return;
    }
    final name = TextEditingController();
    ImportedPhoto? photo;
    String categoryId = catalog.categories.first.id;
    await showDialog(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (dialogCtx, setDialog) => AlertDialog(
          title: const Text('Add Subcategory'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.fieldBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border, width: 1.2),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    isExpanded: true,
                    value: categoryId,
                    items: [
                      for (final c in catalog.categories)
                        DropdownMenuItem(value: c.id, child: Text(c.name, style: const TextStyle(fontSize: 15.5))),
                    ],
                    onChanged: (v) {
                      if (v != null) setDialog(() => categoryId = v);
                    },
                  ),
                ),
              ),
              const SizedBox(height: 14),
              GestureDetector(
                onTap: () async {
                  final imported = await _pickThumb(dialogCtx, _subAspect);
                  if (imported != null) {
                    setDialog(() => photo = imported);
                  }
                },
                child: Container(
                  height: 132,
                  width: 132,
                  decoration: BoxDecoration(
                    color: AppColors.fieldBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border, width: 1.3),
                  ),
                  child: photo == null
                      ? const Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.add_photo_alternate_outlined, size: 30, color: AppColors.accent),
                            SizedBox(height: 6),
                            Text('Thumbnail (1:1)', style: TextStyle(fontSize: 13, color: AppColors.textDim)),
                          ],
                        )
                      : ClipRRect(
                          borderRadius: BorderRadius.circular(13),
                          child: SyncedImage(photoPath: photo!.relPath, photoBase64: photo!.base64),
                        ),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: name,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Subcategory Name'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogCtx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                if (name.text.trim().isEmpty) return;
                context.read<CatalogProvider>().addSubcategory(
                      categoryId,
                      name.text,
                      photo?.relPath,
                      photo?.base64,
                    );
                Navigator.pop(dialogCtx);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    name.dispose();
  }

  /// Combined edit dialog: rename the category AND replace its thumbnail
  /// in one place (tap the photo box inside the dialog to pick a new one).
  Future<void> _showEditCategoryDialog(Category c) async {
    final catalog = context.read<CatalogProvider>();
    final name = TextEditingController(text: c.name);
    ImportedPhoto? newPhoto;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (dialogCtx, setDialog) => AlertDialog(
          title: Text('Edit "${c.name}"'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                onTap: () async {
                  final imported = await _pickThumb(dialogCtx, _catAspect);
                  if (imported != null) {
                    setDialog(() => newPhoto = imported);
                  }
                },
                child: Container(
                  width: 220,
                  decoration: BoxDecoration(
                    color: AppColors.fieldBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border, width: 1.3),
                  ),
                  child: AspectRatio(
                    aspectRatio: _catAspect, // exact 16:9 preview
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(13),
                      child: SyncedImage(
                        photoPath: newPhoto?.relPath ?? c.photoPath,
                        photoBase64: newPhoto?.base64 ?? c.photoBase64,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              const Text('Tap the photo to replace the thumbnail',
                  style: TextStyle(fontSize: 13, color: AppColors.textDim)),
              const SizedBox(height: 14),
              TextField(
                controller: name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Category Name'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogCtx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.pop(dialogCtx, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      final n = name.text.trim();
      if (n.isNotEmpty && n != c.name) {
        await catalog.renameCategory(c.id, n);
      }
      if (newPhoto != null) {
        await catalog.updateCategoryThumb(c.id, newPhoto!.relPath, newPhoto!.base64);
      }
    }
    name.dispose();
  }

  /// Combined edit dialog: rename the subcategory AND replace its
  /// thumbnail in one place.
  Future<void> _showEditSubcategoryDialog(Subcategory s) async {
    final catalog = context.read<CatalogProvider>();
    final name = TextEditingController(text: s.name);
    ImportedPhoto? newPhoto;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (dialogCtx, setDialog) => AlertDialog(
          title: Text('Edit "${s.name}"'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                onTap: () async {
                  final imported = await _pickThumb(dialogCtx, _subAspect);
                  if (imported != null) {
                    setDialog(() => newPhoto = imported);
                  }
                },
                child: Container(
                  height: 132,
                  width: 132,
                  decoration: BoxDecoration(
                    color: AppColors.fieldBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border, width: 1.3),
                  ),
                  child: AspectRatio(
                    aspectRatio: _subAspect, // exact 1:1 preview
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(13),
                      child: SyncedImage(
                        photoPath: newPhoto?.relPath ?? s.photoPath,
                        photoBase64: newPhoto?.base64 ?? s.photoBase64,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              const Text('Tap the photo to replace the thumbnail',
                  style: TextStyle(fontSize: 13, color: AppColors.textDim)),
              const SizedBox(height: 14),
              TextField(
                controller: name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Subcategory Name'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogCtx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.pop(dialogCtx, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      final n = name.text.trim();
      if (n.isNotEmpty && n != s.name) {
        await catalog.renameSubcategory(s.id, n);
      }
      if (newPhoto != null) {
        await catalog.updateSubcategoryThumb(s.id, newPhoto!.relPath, newPhoto!.base64);
      }
    }
    name.dispose();
  }

  /// TWO-STEP delete for a category: (1) initial confirmation, then (2) a
  /// final warning that spells out the consequences. Two separate taps
  /// are needed, so accidental deletions are practically impossible.
  Future<void> _confirmDeleteCategory(Category c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Delete "${c.name}"?'),
        content: const Text(
          'Its subcategories and products will be hidden from the catalog.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger, foregroundColor: Colors.black),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    // ---- STEP 2: final verification ----
    final really = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Are you absolutely sure?'),
        content: Text(
          'FINAL WARNING: deleting "${c.name}" hides its subcategories AND all '
          'their products from the catalog on every device.\n\n'
          'You can restore it from Recently Deleted within 30 days.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep It')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger, foregroundColor: Colors.black),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Yes, Delete'),
          ),
        ],
      ),
    );
    if (really == true) {
      await context.read<CatalogProvider>().deleteCategory(c);
    }
  }

  /// TWO-STEP delete for a subcategory, same flow as categories.
  Future<void> _confirmDeleteSub(CatalogProvider catalog, Subcategory s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Delete "${s.name}"?'),
        content: const Text(
          'Its products will be hidden from the catalog.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger, foregroundColor: Colors.black),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    // ---- STEP 2: final verification ----
    final really = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Are you absolutely sure?'),
        content: Text(
          'FINAL WARNING: deleting "${s.name}" hides ALL of its products '
          'from the catalog on every device.\n\n'
          'You can restore it from Recently Deleted within 30 days.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep It')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger, foregroundColor: Colors.black),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Yes, Delete'),
          ),
        ],
      ),
    );
    if (really == true) {
      await context.read<CatalogProvider>().deleteSubcategory(s);
    }
  }
}
