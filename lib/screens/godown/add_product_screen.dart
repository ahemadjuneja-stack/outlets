import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../data/image_store.dart';
import '../../state/catalog_provider.dart';
import '../../state/settings_provider.dart';
import '../../widgets/common.dart';

/// Add a product: photo (copied into app private storage) and flexible
/// VARIANT BOXES. There is no product-name box - the name is generated
/// automatically from the variant labels (or the subcategory). Each box
/// holds ANY label the vendor wants (MIX, A, B, C, 1kg, Black, Red...) plus
/// a default quantity at the end of the box: when the default is set to 3,
/// the first "+" tap in the catalog adds 3 pieces immediately. The "+ Add
/// Variant" button appends another box so the same image can carry multiple
/// variants (e.g. Red and Black), each with its own quantity. The price box
/// only appears when "Show Price" is ON in Settings.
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

  ImportedPhoto? _photo;
  bool _picking = false;
  bool _saving = false;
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

  Future<void> _pickPhoto() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (picked != null) {
        final imported = await ImageStore.import(picked.path);
        setState(() => _photo = imported);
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

  List<String> _labels() => _boxes
      .map((b) => b.label.text.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  /// No name box: the product name comes from the variant labels, or from
  /// the subcategory + running number when no labels are typed.
  String _autoName(CatalogProvider catalog) {
    final labels = _labels();
    final subName = catalog.subcategoryName(_subcategoryId ?? '');
    if (labels.isNotEmpty) {
      final joined = labels.join(' • ');
      return joined.length > 40 ? '${labels.take(3).join(' • ')}...' : joined;
    }
    final count =
        catalog.products.where((p) => p.subcategoryId == _subcategoryId).length;
    return subName.isEmpty ? 'Product ${count + 1}' : '$subName ${count + 1}';
  }

  Future<void> _save() async {
    final catalog = context.read<CatalogProvider>();
    final showPrice = context.read<SettingsProvider>().showPrice;
    final rate = showPrice ? double.tryParse(_rate.text.trim()) : 0.0;

    if (_photo == null) return _toast('Please add a product photo');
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
    final name = _autoName(catalog);

    setState(() => _saving = true);
    await catalog.addProduct(
      subcategoryId: _subcategoryId!,
      name: name,
      rate: rate ?? 0.0,
      sizes: const [],
      variants: labels,
      variantQty: qtyMap,
      photoPath: _photo!.relPath,
      photoBase64: _photo!.base64,
    );
    if (!mounted) return;
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$name added to inventory')));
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
      appBar: AppBar(title: const Text('Add Product')),
      body: catalog.visibleSubcategories.isEmpty
          ? const EmptyState(
              icon: Icons.category_outlined,
              title: 'Create a subcategory first',
              subtitle: 'Go to Categories and add at least one category\nand one subcategory, then come back.',
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // --- photo picker ---
                GestureDetector(
                  onTap: _pickPhoto,
                  child: Container(
                    height: 200,
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: AppColors.border, width: 1.4),
                    ),
                    child: _picking
                        ? const Center(child: CircularProgressIndicator(color: AppColors.accent))
                        : _photo == null
                            ? Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: const [
                                  Icon(Icons.add_photo_alternate_outlined, size: 54, color: AppColors.accent),
                                  SizedBox(height: 10),
                                  Text('Tap to add product photo',
                                      style: TextStyle(fontSize: 16, color: AppColors.textDim)),
                                  SizedBox(height: 4),
                                  Text('Saved safely inside the app',
                                      style: TextStyle(fontSize: 13, color: AppColors.textDim)),
                                ],
                              )
                            : ClipRRect(
                                borderRadius: BorderRadius.circular(17),
                                child: SyncedImage(
                                  photoPath: _photo!.relPath,
                                  photoBase64: _photo!.base64,
                                ),
                              ),
                  ),
                ),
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
                // --- variant boxes ---
                Text(
                  'Variant Boxes',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 4),
                const Text(
                  'One box per variant of this photo. Qty sets how many pieces\none "+" tap adds in the catalog.',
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
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(color: AppColors.onAccent, strokeWidth: 3),
                        )
                      : const Text('Save Product'),
                ),
                const SizedBox(height: 30),
              ],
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
