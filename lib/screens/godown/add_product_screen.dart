import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../data/image_store.dart';
import '../../state/catalog_provider.dart';
import '../../state/settings_provider.dart';
import '../../widgets/common.dart';
import 'category_dialogs.dart';

/// Bulk product upload with SLIDE-BY-SLIDE assignment.
///
/// Pick as many photos as you like in one go - every photo becomes its
/// own product. The photos are shown as a deck you can SWIPE through
/// (or tap a thumbnail to jump to it). Each photo has its OWN page with
/// its own Category, Subcategory, rate and VARIANT BOXES (label + a
/// default "+" step quantity), so different photos can go to different
/// parts of the catalog in one session. "Save All" writes every photo
/// as a separate product in one run.
///
/// There is no product-name box - the name is generated automatically
/// from the variant labels (or the subcategory).
class AddProductScreen extends StatefulWidget {
  const AddProductScreen({super.key});

  @override
  State<AddProductScreen> createState() => _AddProductScreenState();
}

/// One variant box of ONE photo: free label + default quantity.
class _VariantBox {
  final TextEditingController label = TextEditingController();
  int qty = 1;
  void dispose() => label.dispose();
}

/// One picked photo plus everything assigned to it on its slide.
class _PhotoDraft {
  final ImportedPhoto photo;
  String? categoryId;
  String? subcategoryId;
  final List<_VariantBox> boxes = [_VariantBox()];
  final TextEditingController rate = TextEditingController();

  _PhotoDraft(this.photo, {this.categoryId, this.subcategoryId});

  void dispose() {
    for (final b in boxes) {
      b.dispose();
    }
    rate.dispose();
  }

  List<String> labels() => boxes
      .map((b) => b.label.text.trim())
      .where((e) => e.isNotEmpty)
      .toList();
}

class _AddProductScreenState extends State<AddProductScreen> {
  final PageController _pageController = PageController();

  /// ALL photos picked for this batch - each one becomes a product.
  final List<_PhotoDraft> _drafts = [];

  int _index = 0;
  bool _picking = false;
  bool _saving = false;
  int _savedSoFar = 0;
  int _totalToSave = 0;

  @override
  void initState() {
    super.initState();
    // Open the gallery immediately: this screen exists to add photos.
    WidgetsBinding.instance.addPostFrameCallback((_) => _pickPhotos());
  }

  @override
  void dispose() {
    _pageController.dispose();
    for (final d in _drafts) {
      d.dispose();
    }
    super.dispose();
  }

  /// Multi-select gallery picker: every picked photo is imported into
  /// app-private storage and becomes its own slide. New photos inherit
  /// the category/subcategory of the last slide for speed.
  Future<void> _pickPhotos() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final picked = await ImagePicker().pickMultiImage();
      if (picked.isNotEmpty) {
        String? cat;
        String? sub;
        if (_drafts.isNotEmpty) {
          cat = _drafts.last.categoryId;
          sub = _drafts.last.subcategoryId;
        }
        for (final f in picked) {
          final imported = await ImageStore.import(f.path);
          _drafts.add(_PhotoDraft(imported, categoryId: cat, subcategoryId: sub));
        }
        if (mounted) {
          setState(() {
            // Jump to the first NEW slide.
            if (picked.isNotEmpty && _drafts.length > picked.length) {
              final firstNew = _drafts.length - picked.length;
              _index = firstNew.clamp(0, _drafts.length - 1);
            }
          });
          if (_pageController.hasClients) {
            _pageController.jumpToPage(_index);
          }
        }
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
    setState(() {
      _drafts.removeAt(index).dispose();
      if (_drafts.isEmpty) {
        _index = 0;
      } else {
        if (_index >= _drafts.length) _index = _drafts.length - 1;
        // Stay on the same slide position after a removal.
        if (_pageController.hasClients) {
          _pageController.jumpToPage(_index);
        }
      }
    });
  }

  _PhotoDraft? get _current =>
      _drafts.isEmpty ? null : _drafts[_index.clamp(0, _drafts.length - 1)];

  /// Auto product name: from the variant labels, or the subcategory + a
  /// running number. In a multi-photo batch each product gets its own
  /// number.
  String _autoName(CatalogProvider catalog, _PhotoDraft d, int index) {
    final labels = d.labels();
    final subName = catalog.subcategoryName(d.subcategoryId ?? '');
    String name;
    if (labels.isNotEmpty) {
      var joined = labels.join(' • ');
      if (joined.length > 40) joined = '${labels.take(3).join(' • ')}...';
      name = _drafts.length > 1 ? '$joined ${index + 1}' : joined;
    } else {
      final base =
          catalog.products.where((p) => p.subcategoryId == d.subcategoryId).length;
      final count = base + index;
      name = subName.isEmpty ? 'Product ${count + 1}' : '$subName ${count + 1}';
    }
    // Hard cap: the sync rules reject product names longer than 120
    // chars - never generate one that would be refused upstream.
    return name.length > 120 ? '${name.substring(0, 117)}...' : name;
  }

  /// Validates every slide, then saves all photos as separate products
  /// in one run with live progress.
  Future<void> _saveAll() async {
    final catalog = context.read<CatalogProvider>();
    final showPrice = context.read<SettingsProvider>().showPrice;

    if (_drafts.isEmpty) return _toast('Please add at least one product photo');

    for (var i = 0; i < _drafts.length; i++) {
      final d = _drafts[i];
      if (d.subcategoryId == null) {
        _toast('Photo ${i + 1}: select its category and subcategory first');
        _jumpTo(i);
        return;
      }
      if (showPrice) {
        final r = double.tryParse(d.rate.text.trim());
        if (r == null || r < 0 || !r.isFinite || r > 999999999) {
          _toast('Photo ${i + 1}: enter a valid rate (0 - 99,99,99,999)');
          _jumpTo(i);
          return;
        }
      }
    }

    setState(() {
      _saving = true;
      _savedSoFar = 0;
      _totalToSave = _drafts.length;
    });

    // One product per photo - saved one by one with live progress.
    for (var i = 0; i < _drafts.length; i++) {
      final d = _drafts[i];
      final qtyMap = <String, int>{};
      for (final b in d.boxes) {
        final l = b.label.text.trim();
        if (l.isNotEmpty && b.qty >= 1) qtyMap[l] = b.qty;
      }
      // qtyMap keys are unique by construction, so the variant list can
      // never contain duplicates even if two boxes share a label.
      final labels = qtyMap.keys.toList();
      final rate =
          showPrice ? (double.tryParse(d.rate.text.trim()) ?? 0.0) : 0.0;
      await catalog.addProduct(
        subcategoryId: d.subcategoryId!,
        name: _autoName(catalog, d, i),
        rate: rate,
        sizes: const [],
        variants: labels,
        variantQty: qtyMap,
        photoPath: d.photo.relPath,
        photoBase64: d.photo.base64,
      );
      if (mounted) setState(() => _savedSoFar = i + 1);
    }

    if (!mounted) return;
    final msg = _drafts.length == 1
        ? 'Product added to inventory'
        : '${_drafts.length} products added to inventory';
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// Jump to a slide (validation errors) - only when the pager exists.
  void _jumpTo(int i) {
    setState(() => _index = i);
    if (_pageController.hasClients) _pageController.jumpToPage(i);
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogProvider>();

    return Scaffold(
      appBar: AppBar(
        title: Text(_drafts.length > 1
            ? 'Add Products  (${_index + 1}/${_drafts.length})'
            : 'Add Products'),
      ),
      body: catalog.visibleSubcategories.isEmpty
          ? _needSubcategories(catalog)
          : Column(
              children: [
                _thumbStrip(),
                Expanded(
                  child: _drafts.isEmpty
                      ? _emptyDeck()
                      : PageView.builder(
                          controller: _pageController,
                          itemCount: _drafts.length,
                          onPageChanged: (i) => setState(() => _index = i),
                          itemBuilder: (_, i) => _slide(catalog, i),
                        ),
                ),
                _saveBar(),
              ],
            ),
    );
  }

  /// No subcategory yet? Create one RIGHT HERE - same dialogs as the
  /// manage screen (name + thumbnail). No round trip to the godown.
  Widget _needSubcategories(CatalogProvider catalog) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.category_outlined, size: 64, color: AppColors.textDim),
            const SizedBox(height: 18),
            const Text(
              'Create a subcategory first',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            const Text(
              'Products live inside a subcategory.\nCreate a category and a subcategory right here -\nno need to leave the upload screen.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: AppColors.textDim, height: 1.4),
            ),
            const SizedBox(height: 24),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.accent,
                  foregroundColor: AppColors.onAccent,
                  minimumSize: const Size.fromHeight(52),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: () => showAddCategoryDialog(context),
                icon: const Icon(Icons.add, size: 26),
                label: const Text('Add Category', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800)),
              ),
            ),
            if (catalog.categories.isNotEmpty) ...[
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.accent,
                    side: const BorderSide(color: AppColors.accent, width: 1.4),
                    minimumSize: const Size.fromHeight(52),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: () => showAddSubcategoryDialog(context),
                  icon: const Icon(Icons.add, size: 26),
                  label: const Text('Add Subcategory', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Empty deck: big tap target to start picking photos.
  Widget _emptyDeck() {
    return Center(
      child: GestureDetector(
        onTap: _pickPhotos,
        child: Container(
          margin: const EdgeInsets.all(22),
          padding: const EdgeInsets.all(30),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.border, width: 1.4),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_picking ? Icons.hourglass_top : Icons.add_photo_alternate_outlined,
                  size: 52, color: AppColors.accent),
              const SizedBox(height: 12),
              Text(
                _picking ? 'Loading photos...' : 'Tap to add product photos',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              const Text(
                'Select one or many - each photo becomes a product\nyou can assign separately',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13.5, color: AppColors.textDim, height: 1.4),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Horizontal thumbnail strip: tap a thumb to jump to its slide, red X
  /// to remove it, "Add More" tile at the end.
  Widget _thumbStrip() {
    if (_drafts.isEmpty) return const SizedBox.shrink();
    return Column(
      children: [
        SizedBox(
          height: 92,
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
            scrollDirection: Axis.horizontal,
            itemCount: _drafts.length + 1,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (_, i) {
              if (i == _drafts.length) return _addMoreTile(92);
              final selected = i == _index;
              return GestureDetector(
                onTap: () {
                  _pageController.animateToPage(
                    i,
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeOutCubic,
                  );
                },
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(
                      color: selected ? AppColors.accent : Colors.transparent,
                      width: 2.5,
                    ),
                  ),
                  child: SizedBox(
                    width: 92,
                    height: 92,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(11),
                            child: SyncedImage(
                              photoPath: _drafts[i].photo.relPath,
                              photoBase64: _drafts[i].photo.base64,
                              cacheWidth: 200,
                            ),
                          ),
                        ),
                        // Small slide number badge.
                        Positioned(
                          left: 4,
                          bottom: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.barOverlay,
                              borderRadius: BorderRadius.circular(7),
                            ),
                            child: Text(
                              '${i + 1}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w900,
                                color: AppColors.text,
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 3,
                          right: 3,
                          child: GestureDetector(
                            onTap: () => _removePhoto(i),
                            child: Container(
                              padding: const EdgeInsets.all(3),
                              decoration: const BoxDecoration(
                                color: AppColors.danger,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.close, size: 15, color: Colors.black),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// "Add More" tile at the end of the thumbnail strip.
  Widget _addMoreTile(double size) {
    return GestureDetector(
      onTap: _pickPhotos,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: AppColors.accent, width: 1.4),
        ),
        child: const Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add_photo_alternate_outlined, size: 28, color: AppColors.accent),
            SizedBox(height: 5),
            Text('Add More',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.accent)),
          ],
        ),
      ),
    );
  }

  /// ONE slide = ONE photo with its own assignment: category,
  /// subcategory, rate and variant boxes. Swipe left/right between the
  /// photos of the batch.
  Widget _slide(CatalogProvider catalog, int i) {
    final showPrice = context.watch<SettingsProvider>().showPrice;
    final d = _drafts[i];
    final subs = d.categoryId == null
        ? <SubcategoryView>[]
        : catalog
            .subsOf(d.categoryId!)
            .map((s) => SubcategoryView(s.id, s.name))
            .toList();

    return ListView(
      key: PageStorageKey('slide$i'),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
      children: [
        // --- this photo (big preview) ---
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: SizedBox(
            height: 210,
            child: SyncedImage(
              photoPath: d.photo.relPath,
              photoBase64: d.photo.base64,
              fit: BoxFit.contain,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Center(
          child: Text(
            _drafts.length > 1
                ? 'Photo ${i + 1} of ${_drafts.length} - swipe for the next'
                : 'This photo becomes 1 product',
            style: const TextStyle(fontSize: 12.5, color: AppColors.textDim),
          ),
        ),
        const SizedBox(height: 14),
        // --- category / subcategory for THIS photo ---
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
              value: d.categoryId,
              items: [
                for (final c in catalog.categories)
                  DropdownMenuItem(value: c.id, child: Text(c.name, style: const TextStyle(fontSize: 16))),
              ],
              onChanged: (v) => setState(() {
                d.categoryId = v;
                d.subcategoryId = null;
              }),
            ),
          ),
        ),
        const SizedBox(height: 10),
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
                d.categoryId == null ? 'Select category first' : 'Subcategory',
                style: const TextStyle(fontSize: 16, color: AppColors.textDim),
              ),
              value: d.subcategoryId,
              items: [
                for (final s in subs)
                  DropdownMenuItem(value: s.id, child: Text(s.name, style: const TextStyle(fontSize: 16))),
              ],
              onChanged: d.categoryId == null
                  ? null
                  : (v) => setState(() => d.subcategoryId = v),
            ),
          ),
        ),
        if (showPrice) ...[
          const SizedBox(height: 10),
          TextField(
            controller: d.rate,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            maxLength: 12,
            decoration: const InputDecoration(
              labelText: 'Rate / Price (\u20B9)',
              prefixIcon: Icon(Icons.currency_rupee),
              counterText: '',
            ),
          ),
        ],
        const SizedBox(height: 18),
        // --- variant boxes for THIS photo ---
        Text(
          'Variant Boxes',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        const Text(
          'One box per variant of this photo. Qty sets how many pieces\none "+" tap adds in the catalog.',
          style: const TextStyle(fontSize: 13.5, color: AppColors.textDim, height: 1.4),
        ),
        const SizedBox(height: 12),
        for (var b = 0; b < d.boxes.length; b++) _variantBox(d, b),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.accent,
            side: const BorderSide(color: AppColors.accent, width: 1.4),
            minimumSize: const Size.fromHeight(50),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          // Cap at 50 variant boxes: the sync rules refuse products with
          // more, and the product would silently never sync.
          onPressed: d.boxes.length >= 50
              ? null
              : () => setState(() => d.boxes.add(_VariantBox())),
          icon: const Icon(Icons.add, size: 26),
          label: Text(
              d.boxes.length >= 50 ? 'Variant limit reached (50)' : 'Add Variant',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        ),
      ],
    );
  }

  /// Bottom bar: swipe hint dots + the Save All button.
  Widget _saveBar() {
    if (_drafts.isEmpty) return const SizedBox.shrink();
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.border, width: 1.2)),
        ),
        child: FilledButton(
          onPressed: _saving ? null : _saveAll,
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
              : Text(_drafts.length > 1
                  ? 'Save All ${_drafts.length} Products'
                  : 'Save Product'),
        ),
      ),
    );
  }

  /// One variant box: label input + default quantity stepper at the end
  /// + a small remove button.
  Widget _variantBox(_PhotoDraft d, int index) {
    final box = d.boxes[index];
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
              maxLength: 80,
              decoration: const InputDecoration(
                labelText: 'Variant (e.g. Red, 1kg, A)',
                isDense: true,
                counterText: '',
              ),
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
            onPressed: d.boxes.length <= 1
                ? null
                : () => setState(() => d.boxes.removeAt(index).dispose()),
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
