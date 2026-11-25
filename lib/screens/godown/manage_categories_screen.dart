import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../data/image_store.dart';
import '../../models.dart';
import '../../state/catalog_provider.dart';
import '../../widgets/common.dart';

/// Add and delete categories & subcategories.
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
          _addTile('Add Category', () => _showAddCategoryDialog()),
          ...catalog.categories.map((c) => _categoryRow(catalog, c)),
          const SizedBox(height: 26),
          _sectionHeader('SUBCATEGORIES', '${catalog.subcategories.length}'),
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
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 62,
              height: 62,
              child: SyncedImage(photoPath: c.photoPath, photoBase64: c.photoBase64),
            ),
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
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 62,
              height: 62,
              child: SyncedImage(photoPath: s.photoPath, photoBase64: s.photoBase64),
            ),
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
          IconButton(
            tooltip: 'Delete subcategory',
            icon: const Icon(Icons.delete_outline, color: AppColors.danger, size: 26),
            onPressed: () => _confirmDeleteSub(catalog, s),
          ),
        ],
      ),
    );
  }

  // ----------------------------- dialogs --------------------------------

  Future<void> _showAddCategoryDialog() async {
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
              GestureDetector(
                onTap: () async {
                  final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
                  if (picked != null) {
                    final imported = await ImageStore.import(picked.path, maxEdge: 640, quality: 68);
                    setDialog(() => photo = imported);
                  }
                },
                child: Container(
                  height: 130,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: AppColors.fieldBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border, width: 1.3),
                  ),
                  child: photo == null
                      ? const Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.add_photo_alternate_outlined, size: 40, color: AppColors.accent),
                            SizedBox(height: 6),
                            Text('Thumbnail (optional)', style: TextStyle(fontSize: 14, color: AppColors.textDim)),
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
                decoration: const InputDecoration(labelText: 'Category Name'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogCtx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                if (name.text.trim().isEmpty) return;
                context.read<CatalogProvider>().addCategory(name.text, photo?.relPath, photo?.base64);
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
                  final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
                  if (picked != null) {
                    final imported = await ImageStore.import(picked.path, maxEdge: 640, quality: 68);
                    setDialog(() => photo = imported);
                  }
                },
                child: Container(
                  height: 130,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: AppColors.fieldBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border, width: 1.3),
                  ),
                  child: photo == null
                      ? const Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.add_photo_alternate_outlined, size: 40, color: AppColors.accent),
                            SizedBox(height: 6),
                            Text('Thumbnail (optional)', style: TextStyle(fontSize: 14, color: AppColors.textDim)),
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

  Future<void> _confirmDeleteCategory(Category c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Delete "${c.name}"?'),
        content: const Text(
          'Its subcategories and products will be hidden from the catalog.\n\nYou can restore it from Recently Deleted.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger, foregroundColor: Colors.black),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await context.read<CatalogProvider>().deleteCategory(c);
    }
  }

  Future<void> _confirmDeleteSub(CatalogProvider catalog, Subcategory s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Delete "${s.name}"?'),
        content: const Text(
          'Its products will be hidden from the catalog.\n\nYou can restore it from Recently Deleted.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger, foregroundColor: Colors.black),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await context.read<CatalogProvider>().deleteSubcategory(s);
    }
  }
}
