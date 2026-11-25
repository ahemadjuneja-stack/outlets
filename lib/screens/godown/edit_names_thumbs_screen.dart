import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../data/image_store.dart';
import '../../models.dart';
import '../../state/catalog_provider.dart';
import '../../widgets/common.dart';

/// Rename categories/subcategories and replace their thumbnails.
class EditNamesThumbsScreen extends StatefulWidget {
  const EditNamesThumbsScreen({super.key});

  @override
  State<EditNamesThumbsScreen> createState() => _EditNamesThumbsScreenState();
}

class _EditNamesThumbsScreenState extends State<EditNamesThumbsScreen> {
  bool _showCategories = true;

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogProvider>();
    return Scaffold(
      appBar: AppBar(title: const Text('Edit Names & Photos')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Row(
              children: [
                _tabChip('Categories', _showCategories, () => setState(() => _showCategories = true)),
                const SizedBox(width: 10),
                _tabChip('Subcategories', !_showCategories, () => setState(() => _showCategories = false)),
              ],
            ),
          ),
          Expanded(
            child: _showCategories
                ? _list(
                    catalog.categories
                        .map((c) => _EditableView(
                              id: c.id,
                              name: c.name,
                              photoPath: c.photoPath,
                              photoBase64: c.photoBase64,
                              subtitle: '${catalog.subsOf(c.id).length} subcategories',
                            ))
                        .toList(),
                    (v) => _editCategory(catalog, v),
                  )
                : _list(
                    catalog.subcategories
                        .map((s) => _EditableView(
                              id: s.id,
                              name: s.name,
                              photoPath: s.photoPath,
                              photoBase64: s.photoBase64,
                              subtitle: 'in ${catalog.categoryNameOfSub(s.id)}',
                            ))
                        .toList(),
                    (v) => _editSubcategory(catalog, v),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _tabChip(String label, bool selected, VoidCallback onTap) {
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 15.5,
          fontWeight: FontWeight.w800,
          color: selected ? AppColors.onAccent : AppColors.text,
        ),
      ),
      selected: selected,
      onSelected: (_) => onTap(),
      showCheckmark: false,
      selectedColor: AppColors.accent,
      backgroundColor: AppColors.surface,
      side: BorderSide(color: selected ? AppColors.accent : AppColors.border, width: 1.2),
      labelPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    );
  }

  Widget _list(List<_EditableView> items, Future<void> Function(_EditableView) onEdit) {
    if (items.isEmpty) {
      return const EmptyState(
        icon: Icons.edit_outlined,
        title: 'Nothing to edit yet',
        subtitle: 'Create categories first from the Categories screen.',
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: items.length,
      itemBuilder: (_, i) {
        final v = items[i];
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
                  child: SyncedImage(photoPath: v.photoPath, photoBase64: v.photoBase64),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(v.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 17.5, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(v.subtitle, style: const TextStyle(fontSize: 13.5, color: AppColors.textDim)),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Edit name / thumbnail',
                icon: const Icon(Icons.edit, color: AppColors.accent, size: 26),
                onPressed: () => onEdit(v),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _editCategory(CatalogProvider catalog, _EditableView v) async {
    final name = TextEditingController(text: v.name);
    ImportedPhoto? newPhoto;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (dialogCtx, setDialog) => AlertDialog(
          title: const Text('Edit Category'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                onTap: () async {
                  final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
                  if (picked != null) {
                    final imported = await ImageStore.import(picked.path, maxEdge: 640, quality: 68);
                    setDialog(() => newPhoto = imported);
                  }
                },
                child: Container(
                  height: 140,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: AppColors.fieldBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border, width: 1.3),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(13),
                    child: SyncedImage(
                      photoPath: newPhoto?.relPath ?? v.photoPath,
                      photoBase64: newPhoto?.base64 ?? v.photoBase64,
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
      if (name.text.trim().isNotEmpty) {
        await catalog.renameCategory(v.id, name.text);
      }
      if (newPhoto != null) {
        await catalog.updateCategoryThumb(v.id, newPhoto!.relPath, newPhoto!.base64);
      }
    }
    name.dispose();
  }

  Future<void> _editSubcategory(CatalogProvider catalog, _EditableView v) async {
    final name = TextEditingController(text: v.name);
    ImportedPhoto? newPhoto;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (dialogCtx, setDialog) => AlertDialog(
          title: const Text('Edit Subcategory'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                onTap: () async {
                  final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
                  if (picked != null) {
                    final imported = await ImageStore.import(picked.path, maxEdge: 640, quality: 68);
                    setDialog(() => newPhoto = imported);
                  }
                },
                child: Container(
                  height: 140,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: AppColors.fieldBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border, width: 1.3),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(13),
                    child: SyncedImage(
                      photoPath: newPhoto?.relPath ?? v.photoPath,
                      photoBase64: newPhoto?.base64 ?? v.photoBase64,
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
      if (name.text.trim().isNotEmpty) {
        await catalog.renameSubcategory(v.id, name.text);
      }
      if (newPhoto != null) {
        await catalog.updateSubcategoryThumb(v.id, newPhoto!.relPath, newPhoto!.base64);
      }
    }
    name.dispose();
  }
}

class _EditableView {
  final String id;
  final String name;
  final String? photoPath;
  final String? photoBase64;
  final String subtitle;

  _EditableView({
    required this.id,
    required this.name,
    required this.photoPath,
    required this.photoBase64,
    required this.subtitle,
  });
}
