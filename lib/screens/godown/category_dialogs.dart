import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../data/image_store.dart';
import '../../state/catalog_provider.dart';
import '../../widgets/common.dart';
import 'thumbnail_crop_screen.dart';

/// SHARED category / subcategory dialogs - used BOTH by the Manage
/// Categories screen AND directly from the Inventory (product upload)
/// area and the Add Products flow, so a new category or subcategory
/// (name + thumbnail) can be created from wherever the vendor is
/// uploading products - no round trip to the godown management page.
///
/// Thumbnails have FIXED shapes: categories are 16:9 (wide),
/// subcategories are 1:1 (square). Every photo picked here opens the
/// cropper first so the vendor can drag/zoom to fit the frame.

/// Category thumb ratio (wide 16:9) - same constant everywhere in the app.
const double kCatAspect = kCategoryThumbAspect;

/// Subcategory thumb ratio (square 1:1) - same constant everywhere.
const double kSubAspect = kSubcategoryThumbAspect;

/// Picks a photo, opens the crop/adjust screen for the given aspect
/// ratio, then imports the cropped result. Returns null if the user
/// cancelled anywhere along the way.
Future<ImportedPhoto?> pickThumb(BuildContext ctx, double aspect) async {
  final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
  if (picked == null || !ctx.mounted) return null;
  final cropped = await Navigator.of(ctx).push<String>(
    MaterialPageRoute(
      builder: (_) => ThumbnailCropScreen(
        sourcePath: picked.path,
        aspect: aspect,
        title: aspect == kCatAspect
            ? 'Category Thumbnail (16:9)'
            : 'Subcategory Thumbnail (1:1)',
      ),
    ),
  );
  if (cropped == null) return null;
  return ImageStore.import(cropped, maxEdge: 640, quality: 68);
}

/// Adds a new CATEGORY (name + 16:9 thumbnail) in one dialog. Shared by
/// the manage screen, the Inventory categories list and Add Products.
Future<void> showAddCategoryDialog(BuildContext context) async {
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
                  final imported = await pickThumb(dialogCtx, kCatAspect);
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
                    aspectRatio: kCatAspect, // exact 16:9 preview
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
              // Sync rules refuse names longer than 80 chars - cap the
              // input so the item can never become permanently unsynced.
              maxLength: 80,
              decoration: const InputDecoration(
                labelText: 'Category Name',
                counterText: '',
              ),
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

/// Adds a new SUBCATEGORY (name + 1:1 thumbnail, inside a category) in
/// one dialog. [initialCategoryId] pre-selects the parent category when
/// the dialog is opened from inside a category (e.g. the Inventory
/// subcategory list).
Future<void> showAddSubcategoryDialog(
  BuildContext context, {
  String? initialCategoryId,
}) async {
  final catalog = context.read<CatalogProvider>();
  if (catalog.categories.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Add a category first')),
    );
    return;
  }
  final name = TextEditingController();
  ImportedPhoto? photo;
  final hasInitial =
      initialCategoryId != null && catalog.categories.any((c) => c.id == initialCategoryId);
  String categoryId = hasInitial ? initialCategoryId! : catalog.categories.first.id;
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
                final imported = await pickThumb(dialogCtx, kSubAspect);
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
              // Sync rules refuse names longer than 80 chars.
              maxLength: 80,
              decoration: const InputDecoration(
                labelText: 'Subcategory Name',
                counterText: '',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogCtx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (name.text.trim().isEmpty) return;
              catalog.addSubcategory(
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
