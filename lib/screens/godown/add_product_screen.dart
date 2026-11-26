import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../data/image_store.dart';
import '../../state/catalog_provider.dart';
import '../../state/settings_provider.dart';
import '../../widgets/common.dart';

/// Add one or MANY products at once. The photo picker now opens the
/// gallery in MULTI-SELECT mode: pick as many photos as you like and
/// every photo becomes its own product (same category, same variants,
/// same price). Selected photos appear as a filmstrip with a remove
/// button on each and an "Add More" tile at the end.
///
/// Each product has flexible VARIANT BOXES. There is no product-name
/// box - the name is generated automatically from the variant labels
/// (or the subcategory). Each box holds ANY label the vendor wants (MIX,
/// A, B, C, 1kg, Black, Red...) plus a default quantity at the end of
/// the box: when the default is set to 3, the first "+" tap in the
/// catalog adds 3 pieces immediately. The "+ Add Variant" button
/// appends another box so the same image can carry multiple variants
/// (e.g. Red and Black), each with its own quantity. The price box only
/// appears when "Show Price" is ON in Settings.
class AddProductScreen extends StatefulWidget {
  const AddProductScreen({super.key});

  @override
  State<AddProductScreen> createState() => _AddProductScreenState();
}

/// One variant box: free label + default quantity.
class _VariantBox {
  final TextEditingController label = TextEditingController();
  int qty = 1;
  void dispose() => label.dispose();
}

class _AddProductScreenState extends State<AddProductScreen> {
  final _rate = TextEditingController();
  final List<_VariantBox> _boxes = [_VariantBox()];

  /// ALL photos picked for this batch - each one becomes a product.
  final List<ImportedPhoto> _photos = [];

  bool _picking = false;
  bool _saving = false;
  int _savedSoFar = 0;
  int _totalToSave = 0;
  String? _categoryId;
  String? _subcategoryId;

  @override
  void dispose() {
    _rate.dispose();
    for (final b in _boxes) {
      b.dispose();
    }
    super.dispose();
  }

  /// Multi-select gallery picker: every picked photo is imported into
  /// app-private storage and added to the batch.
  Future<void> _pickPhotos() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final picked = await ImagePicker().pickMultiImage();
      if (picked.isNotEmpty) {
        for (final f in picked) {
          final imported = await ImageStore.import(f.path);
          _photos.add(imported);
        }
        if (mounted) setState(() {});
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open the gallery. Try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _removePhoto(int index) {
    setState(() => _photos.removeAt(index));
  }

  List<String> _labels() => _boxes
      .map((b) => b.label.text.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  /// No name box: the product name comes from the variant labels, or from
  /// the subcategory + running number when no labels are typed. With a
  /// multi-photo batch each product gets its own running number.
  String _autoName(CatalogProvider catalog, int index) {
    final labels = _labels();
    final subName = catalog.subcategoryName(_subcategoryId ?? '');
    if (labels.isNotEmpty) {
      var joined = labels.join(' • ');
      if (joined.length > 40) joined = '${labels.take(3).join(' • ')}...';
      return _photos.length > 1 ? '$joined ${index + 1}' : joined;
    }
    final base =
        catalog.products.where((p) => p.subcategoryId == _subcategoryId).length;
    final count = base + index;
    return subName.isEmpty ? 'Product ${count + 1}' : '$subName ${count + 1}';
  }

  Future<void> _save() async {
    final catalog = context.read<CatalogProvider>();
    final showPrice = context.read<SettingsProvider>().showPrice;
    final rate = showPrice ? double.tryParse(_rate.text.trim()) : 0.0;

    if (_photos.isEmpty) return _toast('Please add at least one product photo');
    if (showPrice && (rate == null || rate < 0)) {
      return _toast('Please enter a valid rate');
    }
    if (_subcategoryId == null) return _toast('Please select category and subcategory');

    final labels = _labels();
    final qtyMap = <String, int>{};
    for (final b in _boxes) {
      final l = b.label.text.trim();
      if (l.isNotEmpty && b.qty >= 1) qtyMap[l] = b.qty;
    }

    setState(() {
      _saving = true;
      _savedSoFar = 0;
      _totalToSave = _photos.length;
    });

    // One product per photo - saved one by one with live progress.
    for (var i = 0; i < _photos.length; i++) {
      final name = _autoName(catalog, i);
      await catalog.addProduct(
        subcategoryId: _subcategoryId!,
        name: name,
        rate: rate ?? 0.0,
        sizes: const [],
        variants: labels,
        variantQty: qtyMap,
        photoPath: _photos[i].relPath,
        photoBase64: _photos[i].base64,
      );
      if (mounted) setState(() => _savedSoFar = i + 1);
    }

    if (!mounted) return;
    final msg = _photos.length == 1
        ? 'Product added to inventory'
        : '${_photos.length} products added to inventory';
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogProvider>();
    final showPrice = context.watch<SettingsProvider>().showPrice;
    final subs = _categoryId == null
        ? <SubcategoryView>[]
        : catalog
            .subsOf(_categoryId!)
            .map((s) => SubcategoryView(s.id, s.name))
            .toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Add Products')),
      body: catalog.visibleSubcategories.isEmpty
          ? const EmptyState(
              icon: Icons.category_outlined,
              title: 'Create a subcategory first',
              subtitle: 'Go to Categories and add at least one category\nand one subcategory, then come back.',
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // --- multi-photo picker (one product per photo) ---
                _photoPicker(),
                if (showPrice) ...[
                  const SizedBox(height: 18),
                  TextField(
                    controller: _rate,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Rate / Price (\u20B9)',
                      prefixIcon: Icon(Icons.currency_rupee),
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                // --- category / subcategory ---
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: AppColors.fieldBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border, width: 1.3),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      hint: const Text('Category', style: TextStyle(fontSize: 16, color: AppColors.textDim)),
                      value: _categoryId,
                      items: [
                        for (final c in catalog.categories)
                          DropdownMenuItem(value: c.id, child: Text(c.name, style: const TextStyle(fontSize: 16))),
                      ],
                      onChanged: (v) => setState(() {
                        _categoryId = v;
                        _subcategoryId = null;
                      }),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: AppColors.fieldBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border, width: 1.3),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      hint: Text(
                        _categoryId == null ? 'Select category first' : 'Subcategory',
                        style: const TextStyle(fontSize: 16, color: AppColors.textDim),
                      ),
                      value: _subcategoryId,
                      items: [
                        for (final s in subs)
                          DropdownMenuItem(value: s.id, child: Text(s.name, style: const TextStyle(fontSize: 16))),
                      ],
                      onChanged: _categoryId == null
                          ? null
                          : (v) => setState(() => _subcategoryId = v),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                // --- variant boxes (shared by all photos in the batch) ---
                Text(
                  'Variant Boxes',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 4),
                const Text(
                  'One box per variant of each photo. Qty sets how many pieces\none "+" tap adds in the catalog.',
                  style: TextStyle(fontSize: 13.5, color: AppColors.textDim, height: 1.4),
                ),
                const SizedBox(height: 12),
                for (var i = 0; i < _boxes.length; i++) _variantBox(i),
                const SizedBox(height: 12),
                // "+" adds another variant box for the same image.
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.accent,
                    side: const BorderSide(color: AppColors.accent, width: 1.4),
                    minimumSize: const Size.fromHeight(50),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: () => setState(() => _boxes.add(_VariantBox())),
                  icon: const Icon(Icons.add, size: 26),
                  label: const Text('Add Variant', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: _saving
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(color: AppColors.onAccent, strokeWidth: 3),
                            ),
                            const SizedBox(width: 12),
                            Text('Saving $_savedSoFar/$_totalToSave...'),
                          ],
                        )
                      : Text(_photos.length > 1
                          ? 'Save ${_photos.length} Products'
                          : 'Save Product'),
                ),
                const SizedBox(height: 30),
              ],
            ),
    );
  }

  /// Multi-photo picker. Empty state = big tap target; once photos are
  /// selected they become a horizontal filmstrip with remove buttons and
  /// an "Add More" tile at the end.
  Widget _photoPicker() {
    if (_picking) {
      return Container(
        height: 150,
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppColors.border, width: 1.4),
        ),
        child: const Center(child: CircularProgressIndicator(color: AppColors.accent)),
      );
    }
    if (_photos.isEmpty) {
      return GestureDetector(
        onTap: _pickPhotos,
        child: Container(
          height: 150,
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.border, width: 1.4),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: const [
              Icon(Icons.add_photo_alternate_outlined, size: 46, color: AppColors.accent),
              SizedBox(height: 10),
              Text('Tap to add product photos',
                  style: TextStyle(fontSize: 16, color: AppColors.textDim)),
              SizedBox(height: 4),
              Text('Select one or many - each photo becomes a product',
                  style: TextStyle(fontSize: 13, color: AppColors.textDim)),
            ],
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 116,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _photos.length + 1,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (_, i) => i == _photos.length ? _addMoreTile() : _photoThumb(i),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '${_photos.length} photo${_photos.length == 1 ? '' : 's'} - each will be saved as a separate product',
          style: const TextStyle(fontSize: 13, color: AppColors.textDim),
        ),
      ],
    );
  }

  /// One selected photo: thumbnail + red remove button.
  Widget _photoThumb(int index) {
    return SizedBox(
      width: 116,
      height: 116,
      child: Stack(
        children: [
          Positioned.fill(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: SyncedImage(
                photoPath: _photos[index].relPath,
                photoBase64: _photos[index].base64,
              ),
            ),
          ),
          Positioned(
            top: 4,
            right: 4,
            child: GestureDetector(
              onTap: () => _removePhoto(index),
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: const BoxDecoration(
                  color: AppColors.danger,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.close, size: 16, color: Colors.black),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// "Add More" tile at the end of the filmstrip.
  Widget _addMoreTile() {
    return GestureDetector(
      onTap: _pickPhotos,
      child: Container(
        width: 116,
        height: 116,
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.accent, width: 1.4),
        ),
        child: const Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add_photo_alternate_outlined, size: 30, color: AppColors.accent),
            SizedBox(height: 6),
            Text('Add More', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.accent)),
          ],
        ),
      ),
    );
  }

  /// One variant box: label input + default quantity stepper at the end
  /// + a small remove button.
  Widget _variantBox(int index) {
    final box = _boxes[index];
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
      decoration: BoxDecoration(
        color: AppColors.fieldBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border, width: 1.3),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: box.label,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Variant (e.g. Red, 1kg, A)',
                isDense: true,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(width: 8),
          // Default quantity at the end of the box.
          _qtyStep(
            icon: Icons.remove,
            onTap: () => setState(() { if (box.qty > 1) box.qty--; }),
          ),
          SizedBox(
            width: 34,
            child: Text(
              '${box.qty}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.accent),
            ),
          ),
          _qtyStep(
            icon: Icons.add,
            onTap: () => setState(() => box.qty++),
          ),
          IconButton(
            tooltip: 'Remove this variant',
            icon: const Icon(Icons.close, size: 22, color: AppColors.textDim),
            onPressed: _boxes.length <= 1
                ? null
                : () => setState(() => _boxes.removeAt(index).dispose()),
          ),
        ],
      ),
    );
  }

  Widget _qtyStep({required IconData icon, required VoidCallback onTap}) {
    return SizedBox(
      width: 40,
      height: 42,
      child: IconButton(
        padding: EdgeInsets.zero,
        onPressed: onTap,
        icon: Icon(icon, size: 24, color: AppColors.accent),
      ),
    );
  }
}

class SubcategoryView {
  final String id;
  final String name;
  SubcategoryView(this.id, this.name);
}
