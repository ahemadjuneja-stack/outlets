import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../models.dart';
import '../../state/catalog_provider.dart';
import '../../widgets/common.dart';

/// Full product edit: name, rate, subcategory, variant labels and the
/// default "+" quantity of each variant. The photo is unchanged here
/// (use "Replace Photo" on the inventory sheet for that).
class EditProductScreen extends StatefulWidget {
  final Product product;
  const EditProductScreen({super.key, required this.product});

  @override
  State<EditProductScreen> createState() => _EditProductScreenState();
}

class _VariantEdit {
  final TextEditingController label;
  int qty;
  _VariantEdit(String text, this.qty) : label = TextEditingController(text: text);
  void dispose() => label.dispose();
}

class _EditProductScreenState extends State<EditProductScreen> {
  late final TextEditingController _name;
  late final TextEditingController _rate;
  late String _subcategoryId;
  final List<_VariantEdit> _variants = [];
  String? _error;
  bool _saving = false;

  Product get p => widget.product;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: p.name);
    _rate = TextEditingController(
        text: p.rate > 0 ? _trimRate(p.rate) : '');
    _subcategoryId = p.subcategoryId;
    // Merge old size labels with variants (old data used `sizes`).
    final seen = <String>{};
    for (final l in [...p.sizes, ...p.variants]) {
      if (l.trim().isNotEmpty && seen.add(l)) {
        _variants.add(_VariantEdit(l, p.defaultQtyOf(l)));
      }
    }
    if (_variants.isEmpty) _variants.add(_VariantEdit('', 1));
  }

  static String _trimRate(double r) {
    if (r == r.roundToDouble()) return r.toInt().toString();
    return r.toString();
  }

  @override
  void dispose() {
    _name.dispose();
    _rate.dispose();
    for (final v in _variants) {
      v.dispose();
    }
    super.dispose();
  }

  List<String> _labels() => _variants
      .map((v) => v.label.text.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  Future<void> _save() async {
    final catalog = context.read<CatalogProvider>();
    final name = _name.text.trim();
    final rate = double.tryParse(_rate.text.trim());
    final labels = _labels();

    String? error;
    if (name.length < 2) {
      error = 'Product ka naam likho';
    } else if (_subcategoryId.isEmpty) {
      error = 'Subcategory select karo';
    } else if (rate == null || rate < 0 || !rate.isFinite || rate > 999999999) {
      error = 'Sahi rate daalo (0 se 99,99,99,999)';
    } else if (labels.length > 50) {
      error = 'Maximum 50 variants allowed hain';
    }
    if (error != null) {
      setState(() => _error = error);
      return;
    }

    final qtyMap = <String, int>{};
    for (final v in _variants) {
      final l = v.label.text.trim();
      if (l.isNotEmpty) qtyMap[l] = v.qty < 1 ? 1 : v.qty;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await catalog.updateProduct(
        product: p,
        name: name,
        rate: rate!,
        subcategoryId: _subcategoryId,
        variants: qtyMap.keys.toList(),
        variantQty: qtyMap,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Product update ho gaya')),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Save nahi hua - dobara try karo';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogProvider>();
    // All subcategories grouped by their category, shown as
    // "Category / Subcategory" so moving a product is easy.
    final options = <({String id, String label})>[];
    for (final c in catalog.categories) {
      for (final s in catalog.subsOf(c.id)) {
        options.add((id: s.id, label: '${c.name} / ${s.name}'));
      }
    }
    // Keep the current subcategory selectable even if it was deleted.
    if (!options.any((o) => o.id == _subcategoryId)) {
      options.add((
        id: _subcategoryId,
        label: catalog.subcategoryName(_subcategoryId).isEmpty
            ? 'Current subcategory'
            : catalog.subcategoryName(_subcategoryId),
      ));
    }

    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(title: const Text('Product edit karo')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 30),
          children: [
            if (p.photoPath != null || p.photoBase64 != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: SizedBox(
                  height: 170,
                  child: SyncedImage(
                    photoPath: p.photoPath,
                    photoBase64: p.photoBase64,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            const SizedBox(height: 14),
            TextField(
              controller: _name,
              enabled: !_saving,
              textCapitalization: TextCapitalization.words,
              maxLength: 120,
              style: const TextStyle(fontSize: 17),
              decoration: const InputDecoration(
                labelText: 'Product ka naam',
                prefixIcon: Icon(Icons.inventory_2_outlined),
                counterText: '',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _rate,
              enabled: !_saving,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              maxLength: 12,
              style: const TextStyle(fontSize: 17),
              decoration: const InputDecoration(
                labelText: 'Rate / Price (\u20B9)',
                prefixIcon: Icon(Icons.currency_rupee),
                counterText: '',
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
                  value: options.any((o) => o.id == _subcategoryId)
                      ? _subcategoryId
                      : null,
                  items: [
                    for (final o in options)
                      DropdownMenuItem(
                        value: o.id,
                        child: Text(o.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 16)),
                      ),
                  ],
                  onChanged: _saving
                      ? null
                      : (v) => setState(() => _subcategoryId = v ?? ''),
                  hint: const Text('Subcategory select karo',
                      style: TextStyle(fontSize: 16, color: AppColors.textDim)),
                ),
              ),
            ),
            const SizedBox(height: 20),
            const Text('Variants + Default Qty',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            const Text(
              'Har variant ka label aur default qty set karo. Khaali chhodne par '
              'single product rahega. Catalog me pehla "+" tap itni qty add karta hai.',
              style: TextStyle(fontSize: 13.5, color: AppColors.textDim, height: 1.4),
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < _variants.length; i++) _variantRow(i),
            const SizedBox(height: 6),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.accent,
                side: const BorderSide(color: AppColors.accent, width: 1.4),
                minimumSize: const Size.fromHeight(52),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              onPressed: _saving || _variants.length >= 50
                  ? null
                  : () => setState(() => _variants.add(_VariantEdit('', 1))),
              icon: const Icon(Icons.add, size: 26),
              label: Text(
                _variants.length >= 50 ? 'Variant limit (50)' : 'Variant add karo',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 14),
              Text(_error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.danger, fontSize: 14.5)),
            ],
            const SizedBox(height: 20),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                          color: AppColors.onAccent, strokeWidth: 3),
                    )
                  : const Text('Save karo'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _variantRow(int index) {
    final v = _variants[index];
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
              controller: v.label,
              enabled: !_saving,
              textCapitalization: TextCapitalization.words,
              maxLength: 80,
              decoration: const InputDecoration(
                labelText: 'Variant (Red, 1kg, A...)',
                isDense: true,
                counterText: '',
              ),
            ),
          ),
          const SizedBox(width: 6),
          _qtyStep(
            icon: Icons.remove,
            onTap: _saving
                ? null
                : () => setState(() {
                      if (v.qty > 1) v.qty--;
                    }),
          ),
          SizedBox(
            width: 34,
            child: Text(
              '${v.qty}',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.accent),
            ),
          ),
          _qtyStep(
            icon: Icons.add,
            onTap: _saving ? null : () => setState(() => v.qty++),
          ),
          IconButton(
            tooltip: 'Variant hatao',
            icon: const Icon(Icons.close, size: 22, color: AppColors.textDim),
            onPressed: _saving
                ? null
                : () => setState(() {
                      _variants.removeAt(index).dispose();
                      if (_variants.isEmpty) _variants.add(_VariantEdit('', 1));
                    }),
          ),
        ],
      ),
    );
  }

  Widget _qtyStep({required IconData icon, VoidCallback? onTap}) {
    return SizedBox(
      width: 44,
      height: 46,
      child: IconButton(
        padding: EdgeInsets.zero,
        onPressed: onTap,
        icon: Icon(icon, size: 24, color: AppColors.accent),
      ),
    );
  }
}
