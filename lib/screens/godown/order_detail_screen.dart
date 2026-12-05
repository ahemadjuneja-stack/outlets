import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app_theme.dart';
import '../../data/local_db.dart';
import '../../models.dart';
import '../../state/catalog_provider.dart';
import '../../state/orders_provider.dart';
import '../../state/settings_provider.dart';
import '../../widgets/common.dart';

/// Full order view for packing: customer details (with their note /
/// instructions), and every ordered item in the same comfortable size
/// box the customer sees - big text, photo at its NATURAL ratio
/// (Pinterest style, any aspect fits). The red OUT OF STOCK toggle sits
/// INSIDE the photo (top-right), not below it. Tapping a photo opens a
/// full-screen viewer where order images can be swiped through
/// smoothly. For a multi-variant image (e.g. A and B in one photo)
/// pressing the toggle keeps the other variants active in the catalog
/// and marks THIS one out of stock in red - pressing it again returns it
/// to In Stock. Out-of-stock items can also be deleted from the order.
class OrderDetailScreen extends StatefulWidget {
  final String orderId;
  const OrderDetailScreen({super.key, required this.orderId});

  @override
  State<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends State<OrderDetailScreen> {
  List<OrderItem>? _items;

  /// Photo files recovered from the live product or the Recently Deleted
  /// snapshot for old items whose own snapshot has no photo.
  final Map<int?, String> _photoPaths = {};

  @override
  void initState() {
    super.initState();
    _loadItems();
  }

  Future<void> _loadItems() async {
    var items = await LocalDb.I.orderItems(widget.orderId);
    items = await _recoverItemPhotos(items);
    if (mounted) setState(() => _items = items);
  }

  /// Order items carry a full snapshot (photo, name, rate, qty) taken
  /// when the order was placed, so products deleted from the catalog
  /// afterwards STILL appear in old orders (with an OUT OF STOCK label).
  /// Some older items have no photo in their snapshot - this fills the
  /// photo from the live product or from the Recently Deleted recovery
  /// snapshot, so the image always shows.
  Future<List<OrderItem>> _recoverItemPhotos(List<OrderItem> items) async {
    if (items.isEmpty) return items;
    final catalog = context.read<CatalogProvider>();
    Map<String, Map<String, dynamic>> tombs = {};
    try {
      tombs = await LocalDb.I.productTombstoneSnapshots();
    } catch (_) {}
    final out = <OrderItem>[];
    for (final it in items) {
      if (it.photoPath == null && it.productId.isNotEmpty) {
        final live = catalog.productById(it.productId);
        final snap = tombs[it.productId];
        final path = live?.photoPath ?? (snap?['photo_path'] as String?);
        if (path != null && path.isNotEmpty) {
          it.photoPath = path;
          if (it.dbId != null) _photoPaths[it.dbId] = path;
        }
        // Base64 only as a fallback when no file can be found. It is
        // never loaded for the order LIST, only for this detail screen.
        if (it.photoBase64 == null || it.photoBase64!.isEmpty) {
          final b64 = live?.photoBase64 ?? (snap?['photo_base64'] as String?);
          if (b64 != null && b64.isNotEmpty) it.photoBase64 = b64;
        }
      }
      // The lean orderItems() query selects NO photo_base64 column. When
      // no file could be found for this row either, load JUST this one
      // row's base64 lazily - one small query per photo-less item,
      // never for the whole list.
      if ((it.photoPath == null || it.photoPath!.isEmpty) &&
          (it.photoBase64 == null || it.photoBase64!.isEmpty) &&
          it.dbId != null) {
        it.photoBase64 = await LocalDb.I.orderItemPhotoBase64(it.dbId!);
      }
      out.add(it);
    }
    return out;
  }

  /// Watched so the status chip/button rebuild right after Mark as Done.
  Order? _current() {
    final orders = context.watch<OrdersProvider>().orders;
    for (final o in orders) {
      if (o.id == widget.orderId) return o;
    }
    return null;
  }

  Future<void> _call(String mobile) async {
    try {
      await launchUrl(Uri(scheme: 'tel', path: mobile));
    } catch (_) {}
  }

  Future<void> _markDone() async {
    await context.read<OrdersProvider>().markPacked(widget.orderId);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Order done ho gaya')));
  }

  /// Changes one line item's quantity (big +/- dialog, then a sync-safe
  /// transactional update).
  Future<void> _editQty(OrderItem it) async {
    final result = await showDialog<int>(
      context: context,
      builder: (_) => _QtyDialog(initial: it.qty, title: it.name),
    );
    if (result == null || result == it.qty || it.dbId == null) return;
    await context.read<OrdersProvider>().updateItemQty(widget.orderId, it.dbId!, result);
    await _loadItems();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Quantity update ho gayi')),
      );
    }
  }

  /// Cancels a pending order after a clear confirmation. Packed orders are
  /// already done and cannot be cancelled from here.
  Future<void> _cancelOrder(Order o) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Order cancel karo?'),
        content: Text(
          'Order ${o.id} cancel ho jayega. History me CANCELLED dikhega, '
          'lekin packing list se hat jayega.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Nahi')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.black,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Cancel order'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await context.read<OrdersProvider>().cancelOrder(widget.orderId);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Order cancel ho gaya')),
      );
    }
  }

  String _labelOfItem(OrderItem it) =>
      it.variant.isNotEmpty ? it.variant : it.size;

  String _orderText(Order o, List<OrderItem> items, bool showPrice) {
    final dt = DateTime.fromMillisecondsSinceEpoch(o.createdAt);
    final when = DateFormat('dd MMM yyyy, hh:mm a').format(dt);
    final b = StringBuffer()
      ..writeln('*OUTLET Order*')
      ..writeln('Order: ${o.id}')
      ..writeln('Date: $when')
      ..writeln('Customer: ${o.customerName}');
    if (o.shopName.isNotEmpty) b.writeln('Shop: ${o.shopName}');
    if (o.city.isNotEmpty) b.writeln('City: ${o.city}');
    if (o.mobile.isNotEmpty) b.writeln('Mobile: ${o.mobile}');
    if (o.address.isNotEmpty) b.writeln('Address: ${o.address}');
    if (o.note.isNotEmpty) b.writeln('Note: ${o.note}');
    b.writeln('---');
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      final label = _labelOfItem(it);
      final line = StringBuffer('${i + 1}. ${it.name}');
      if (label.isNotEmpty) line.write(' ($label)');
      line.write(' x ${it.qty}');
      if (showPrice) line.write('  ${money(it.rate)}');
      b.writeln(line);
    }
    b.writeln('---');
    b.writeln('Total items: ${items.length}');
    if (showPrice) b.writeln('Total: ${money(o.total)}');
    return b.toString();
  }

  /// The default PDF font is Latin-only; replace other scripts with '?' so
  /// a Gujarati/Hindi product name can never crash PDF generation. WhatsApp
  /// text keeps the original Unicode.
  String _pdfSafe(String s) => s.replaceAll(RegExp(r'[^\x20-\x7E\n]'), '?');

  Future<List<int>> _buildPdf(Order o, List<OrderItem> items, bool showPrice) async {
    final dt = DateTime.fromMillisecondsSinceEpoch(o.createdAt);
    final when = DateFormat('dd MMM yyyy, hh:mm a').format(dt);
    final doc = pw.Document();
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => [
          pw.Text('OUTLET',
              style: pw.TextStyle(fontSize: 24, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 4),
          pw.Text('Order ${_pdfSafe(o.id)}',
              style: const pw.TextStyle(fontSize: 13)),
          pw.SizedBox(height: 12),
          pw.Text('Date: $when'),
          pw.Text('Customer: ${_pdfSafe(o.customerName)}'),
          if (o.shopName.isNotEmpty) pw.Text('Shop: ${_pdfSafe(o.shopName)}'),
          if (o.city.isNotEmpty) pw.Text('City: ${_pdfSafe(o.city)}'),
          if (o.mobile.isNotEmpty) pw.Text('Mobile: ${_pdfSafe(o.mobile)}'),
          if (o.address.isNotEmpty) pw.Text('Address: ${_pdfSafe(o.address)}'),
          if (o.note.isNotEmpty) pw.Text('Note: ${_pdfSafe(o.note)}'),
          pw.Divider(),
          for (var i = 0; i < items.length; i++)
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 3),
              child: pw.Text(
                '${i + 1}. ${_pdfSafe(items[i].name)}'
                '${_labelOfItem(items[i]).isEmpty ? '' : ' (${_pdfSafe(_labelOfItem(items[i]))})'}'
                ' x ${items[i].qty}'
                '${showPrice ? '  Rs. ${items[i].rate.toStringAsFixed(2)}' : ''}',
              ),
            ),
          pw.Divider(),
          pw.Text('Total items: ${items.length}'),
          if (showPrice)
            pw.Text('Total: Rs. ${o.total.toStringAsFixed(2)}',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 15)),
        ],
      ),
    );
    return doc.save();
  }

  Future<void> _share(Order o) async {
    final items = _items;
    if (items == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Items load ho rahe hain - ek second ruko')),
      );
      return;
    }
    final showPrice = context.read<SettingsProvider>().showPrice;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(10, 4, 10, 8),
                child: Text('Order share karo',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
              ),
              ListTile(
                minVerticalPadding: 14,
                leading: const Icon(Icons.chat, color: AppColors.ok, size: 30),
                title: const Text('WhatsApp par text bhejo',
                    style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700)),
                subtitle: const Text('Order ki poori detail text me'),
                onTap: () => Navigator.pop(sheetContext, 'text'),
              ),
              ListTile(
                minVerticalPadding: 14,
                leading: const Icon(Icons.picture_as_pdf_outlined,
                    color: AppColors.danger, size: 30),
                title: const Text('PDF share karo',
                    style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700)),
                subtitle: const Text('Saaf PDF - WhatsApp/print ke liye'),
                onTap: () => Navigator.pop(sheetContext, 'pdf'),
              ),
              ListTile(
                minVerticalPadding: 14,
                leading: const Icon(Icons.copy, color: AppColors.accent, size: 28),
                title: const Text('Text copy karo',
                    style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700)),
                onTap: () => Navigator.pop(sheetContext, 'copy'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    final text = _orderText(o, items, showPrice);
    try {
      if (action == 'copy') {
        await Clipboard.setData(ClipboardData(text: text));
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Order text copy ho gaya')),
          );
        }
      } else if (action == 'text') {
        final uri = Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}');
        final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
        if (!ok && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('WhatsApp nahi khul paya')),
          );
        }
      } else if (action == 'pdf') {
        final bytes = await _buildPdf(o, items, showPrice);
        await Printing.sharePdf(
          bytes: Uint8List.fromList(bytes),
          filename: 'OUTLET_${o.id}.pdf',
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Share nahi hua - dobara try karo')),
        );
      }
    }
  }

  /// Deletes an out-of-stock item from this order.
  Future<void> _deleteItem(OrderItem it) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Remove this item?'),
        content: const Text(
          'It will be removed from this order on every device.\n'
          'The product itself stays in the inventory.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger, foregroundColor: Colors.black),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await context.read<OrdersProvider>().deleteOrderItem(widget.orderId, it.dbId!);
    await _loadItems();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Item removed from the order')));
    }
  }

  /// The variant label of an item (new orders use `variant`, very old
  /// orders used `size`).
  String _labelOf(OrderItem it) => it.variant.isNotEmpty ? it.variant : it.size;
  @override
  Widget build(BuildContext context) {
    final o = _current();
    if (o == null) {
      // The order vanished (e.g. purged by the 31-day history cleanup):
      // show a clear not-found state instead of an endless spinner.
      if (_items == null) {
        return const Scaffold(
            body: Center(child: CircularProgressIndicator(color: AppColors.accent)));
      }
      return Scaffold(
        appBar: AppBar(title: const Text('Order')),
        body: const EmptyState(
          icon: Icons.receipt_long_outlined,
          title: 'Order not found',
          subtitle: 'Orders are kept for 30 days - this one was removed\nautomatically after that.',
        ),
      );
    }
    final date = DateFormat('dd MMM yyyy, hh:mm a')
        .format(DateTime.fromMillisecondsSinceEpoch(o.createdAt));

    return Scaffold(
      appBar: AppBar(
        title: Text('Order ${o.id}', style: const TextStyle(fontSize: 19)),
        actions: [
          StatusChip(status: o.status),
          IconButton(
            tooltip: 'Order share karo',
            icon: const Icon(Icons.share_outlined),
            onPressed: () => _share(o),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _customerCard(o, date),
          const SizedBox(height: 16),
          if (_items == null)
            const Center(child: Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator(color: AppColors.accent)))
          else if (_items!.isEmpty)
            const EmptyState(icon: Icons.image_outlined, title: 'No items in this order')
          else
            ..._groupedItemCards(_items!),
          const SizedBox(height: 16),
          _totalCard(o),
          const SizedBox(height: 18),
          if (o.isOpen)
            FilledButton.icon(
              onPressed: _markDone,
              icon: const Icon(Icons.check_circle, size: 28),
              label: const Text('Mark as Done'),
            )
          else if (o.isCancelled)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 18),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.danger, width: 1.4),
              ),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.cancel_outlined, color: AppColors.danger, size: 28),
                  SizedBox(width: 10),
                  Text('Order cancel ho gaya',
                      style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: AppColors.danger)),
                ],
              ),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(vertical: 18),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.ok, width: 1.4),
              ),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.check_circle, color: AppColors.ok, size: 28),
                  SizedBox(width: 10),
                  Text('Done', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AppColors.ok)),
                ],
              ),
            ),
          if (o.isOpen) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.danger,
                side: const BorderSide(color: AppColors.danger, width: 1.4),
                minimumSize: const Size.fromHeight(54),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              onPressed: () => _cancelOrder(o),
              icon: const Icon(Icons.cancel_outlined, size: 24),
              label: const Text('Order cancel karo',
                  style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800)),
            ),
          ],
          const SizedBox(height: 30),
        ],
      ),
    );
  }

  Widget _customerCard(Order o, String date) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(o.customerName,
                    style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
              ),
              if (o.mobile.isNotEmpty)
                IconButton(
                  tooltip: 'Call ${o.mobile}',
                  icon: const Icon(Icons.call, color: AppColors.accent, size: 28),
                  onPressed: () => _call(o.mobile),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(date, style: const TextStyle(fontSize: 13.5, color: AppColors.textDim)),
          const Divider(height: 22),
          _row(Icons.storefront_outlined, [if (o.shopName.isNotEmpty) o.shopName, if (o.city.isNotEmpty) o.city].join('  •  ')),
          if (o.address.isNotEmpty) ...[
            const SizedBox(height: 10),
            _row(Icons.location_on_outlined, o.address),
          ],
          if (o.mobile.isNotEmpty) ...[
            const SizedBox(height: 10),
            _row(Icons.call_outlined, o.mobile),
          ],
          // Customer note / instructions for packing.
          if (o.note.isNotEmpty) ...[
            const SizedBox(height: 10),
            _row(Icons.sticky_note_2_outlined, o.note),
          ],
        ],
      ),
    );
  }

  Widget _row(IconData icon, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: AppColors.textDim),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 15.5, height: 1.4))),
      ],
    );
  }

  /// ONE photo card per PRODUCT, no matter how many variants were
  /// ordered: the image appears once (a product with 10 variants shows
  /// ONE photo, not 10), and every ordered variant is listed inside the
  /// card with its own qty, stock toggle and remove button.
  List<Widget> _groupedItemCards(List<OrderItem> items) {
    final groups = <String, List<OrderItem>>{};
    for (final it in items) {
      groups.putIfAbsent(it.productId.isEmpty ? 'no-id-${it.name}' : it.productId, () => []).add(it);
    }
    return [for (final g in groups.values) _itemCard(g)];
  }

  /// All variant labels of a product (sizes + variants merged, unique).
  List<String> _labelsOfProduct(Product? p) {
    if (p == null) return const [];
    final seen = <String>{};
    final labels = <String>[];
    for (final l in [...p.sizes, ...p.variants]) {
      if (l.isNotEmpty && seen.add(l)) labels.add(l);
    }
    return labels;
  }

  Widget _itemCard(List<OrderItem> group) {
    final showPrice = context.watch<SettingsProvider>().showPrice;
    final catalog = context.watch<CatalogProvider>();
    final first = group.first;
    // The live product (null if it was deleted later - the order then
    // shows the item snapshot with an OUT OF STOCK label).
    final product = first.productId.isEmpty ? null : catalog.productById(first.productId);
    final productGone = product == null;
    final wholeOut = product != null && product.stockOut;
    // SINGLE-VARIANT product: the red button hides/restores the WHOLE
    // image from the catalog. MULTI-VARIANT: only that variant's badge.
    final productLabels = _labelsOfProduct(product);
    final singleVariant = productLabels.length <= 1;
    final totalQty = group.fold<int>(0, (a, i) => a + i.qty);

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border, width: 1.2),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ONE photo per product (natural ratio). The item's OWN
          // snapshot path comes first; the recovered map is only a
          // fallback for legacy rows. Only whole-product states show an
          // overlay badge; per-variant stock lives in the variant rows
          // below. Tap opens the full-screen viewer.
          NaturalPhoto(
            photoPath: first.photoPath ?? _photoPaths[first.dbId],
            photoBase64: first.photoBase64,
            onTap: () => _openViewer(first),
            overlay: productGone || (wholeOut && singleVariant) ? _goneStockBadge() : null,
          ),
          // Product header: name + total qty of all its variants.
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 13, 14, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    first.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 19.5, fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'Qty x $totalQty',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.accent),
                ),
              ],
            ),
          ),
          if (productGone)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 5, 14, 0),
              child: const Text(
                'OUT OF STOCK - no longer in the catalog',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppColors.danger),
              ),
            ),
          // One row per ordered variant ("tap into the photo" detail
          // level): label, qty, price, stock toggle and remove.
          for (final it in group)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 9, 8, 11),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                _labelOf(it).isNotEmpty ? _labelOf(it) : 'Item',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              showPrice
                                  ? '${money(it.rate)}  x  ${it.qty}'
                                  : 'Qty x ${it.qty}',
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                                color: showPrice ? AppColors.accent : AppColors.text,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        if (product != null && (_labelOf(it).isNotEmpty || singleVariant))
                          _stockChip(
                            product: product,
                            label: _labelOf(it),
                            isOut: wholeOut ||
                                (_labelOf(it).isNotEmpty && product!.variantStockOut(_labelOf(it))),
                            alreadyWholeOut: wholeOut,
                            singleVariant: singleVariant,
                            compact: true,
                          ),
                      ],
                    ),
                  ),
                  if (it.dbId != null) ...[
                    IconButton(
                      tooltip: 'Qty badlo',
                      icon: const Icon(Icons.edit_outlined,
                          color: AppColors.accent, size: 24),
                      onPressed: () => _editQty(it),
                    ),
                    IconButton(
                      tooltip: 'Remove this item',
                      icon: const Icon(Icons.delete_outline,
                          color: AppColors.danger, size: 26),
                      onPressed: () => _deleteItem(it),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// Solid red OUT OF STOCK label for products that no longer exist in
  /// the catalog (deleted) or are fully out of stock - static, nothing
  /// to toggle.
  Widget _goneStockBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: AppColors.danger,
        borderRadius: BorderRadius.circular(10),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.block, size: 16, color: Colors.black),
          SizedBox(width: 6),
          Text(
            'OUT OF STOCK',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, letterSpacing: 0.4, color: Colors.black),
          ),
        ],
      ),
    );
  }

  /// Red toggle chip placed INSIDE the photo (top-right). SINGLE-VARIANT
  /// product: pressing it hides the ENTIRE image from the catalog (and
  /// pressing again restores it). MULTI-VARIANT product (e.g. A + B in
  /// one photo): pressing it marks ONLY this variant out of stock in red
  /// - the image stays visible and the other variants stay orderable;
  /// pressing again returns the variant to IN STOCK.
  Widget _stockChip({
    required Product? product,
    required String label,
    required bool isOut,
    required bool alreadyWholeOut,
    bool singleVariant = false,
    bool compact = false,
  }) {
    final enabled = product != null && !alreadyWholeOut;
    return Opacity(
      opacity: enabled ? 1.0 : 0.55,
      child: Material(
        color: isOut ? AppColors.danger : AppColors.barOverlay,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: enabled
              ? () async {
                  final catalog = context.read<CatalogProvider>();
                  if (singleVariant) {
                    // Single variant: toggle the whole product.
                    await catalog.setStockOut(product!, !isOut);
                  } else {
                    // Multi-variant: toggle only this variant label.
                    await catalog.setVariantStockOut(product!.id, label, !isOut);
                  }
                  if (mounted) {
                    final displayName = product!.name;
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(isOut
                          ? (singleVariant
                              ? '"$displayName" is back IN STOCK in the catalog'
                              : '"$label" is back IN STOCK in the catalog')
                          : (singleVariant
                              ? '"$displayName" marked OUT OF STOCK - removed from the catalog'
                              : '"$label" marked OUT OF STOCK in the catalog')),
                    ));
                  }
                }
              : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isOut ? Icons.close : Icons.block,
                  size: 16,
                  color: isOut ? Colors.black : AppColors.danger,
                ),
                const SizedBox(width: 6),
                Text(
                  isOut ? 'OUT OF STOCK' : 'Out of Stock',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.4,
                    color: isOut ? Colors.black : AppColors.danger,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Full-screen swipeable viewer of this order's images.
  void _openViewer(OrderItem it) {
    final items = _items;
    if (items == null || items.isEmpty) return;
    var index = 0;
    for (var i = 0; i < items.length; i++) {
      if (items[i].dbId == it.dbId) {
        index = i;
        break;
      }
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _OrderImageViewer(items: items, initialIndex: index),
      ),
    );
  }

  Widget _totalCard(Order o) {
    final showPrice = context.watch<SettingsProvider>().showPrice;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border, width: 1.2),
      ),
      child: Row(
        children: [
          Text('${o.itemsCount} items', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const Spacer(),
          if (showPrice)
            Text('Total  ${money(o.total)}',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: AppColors.accent)),
        ],
      ),
    );
  }
}

/// Full-screen order image viewer: swipe left/right through the order's
/// images smoothly, pinch to zoom, double-tap to zoom. While a photo is
/// zoomed the page swipe is FROZEN so the photo stays locked on screen
/// until the user zooms back out. A caption bar shows which item (name,
/// variant, qty) you are looking at.
class _OrderImageViewer extends StatefulWidget {
  final List<OrderItem> items;
  final int initialIndex;

  const _OrderImageViewer({required this.items, required this.initialIndex});

  @override
  State<_OrderImageViewer> createState() => _OrderImageViewerState();
}

class _OrderImageViewerState extends State<_OrderImageViewer> {
  late final PageController _controller;
  late int _index;
  final Map<int, TransformationController> _zoomControllers = {};
  bool _viewerLocked = false;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.items.length - 1).toInt();
    _controller = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _controller.dispose();
    for (final c in _zoomControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final it = widget.items[_index];
    final label = it.variant.isNotEmpty ? it.variant : it.size;
    // Decode at ~screen resolution: instant decode, no swipe stutter.
    final cacheW =
        (MediaQuery.of(context).size.width * MediaQuery.of(context).devicePixelRatio).round();
    return Scaffold(
      backgroundColor: AppColors.photoBg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: Text('${_index + 1} / ${widget.items.length}',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      ),
      body: Column(
        children: [
          Expanded(
            child: PageView.builder(
              controller: _controller,
              // Frozen while the visible photo is zoomed (lock fix).
              physics: _viewerLocked
                  ? const NeverScrollableScrollPhysics()
                  : const PageScrollPhysics(),
              // Pre-builds the NEIGHBOUR pages so their photos are already
              // decoded and painted when the swipe starts.
              allowImplicitScrolling: true,
              itemCount: widget.items.length,
              onPageChanged: (i) {
                _zoomControllers[_index]?.value = Matrix4.identity();
                setState(() {
                  _index = i;
                  _viewerLocked = false;
                });
              },
              itemBuilder: (_, i) {
                final cur = widget.items[i];
                final controller =
                    _zoomControllers.putIfAbsent(i, TransformationController.new);
                return RepaintBoundary(
                  child: Container(
                    color: AppColors.photoBg,
                    child: ClipRect(
                      child: Center(
                        child: ZoomablePhoto(
                          controller: controller,
                          onLockChanged: i == _index
                              ? (locked) {
                                  if (mounted && _viewerLocked != locked) {
                                    setState(() => _viewerLocked = locked);
                                  }
                                }
                              : null,
                          child: SyncedImage(
                            photoPath: cur.photoPath,
                            photoBase64: cur.photoBase64,
                            fit: BoxFit.contain,
                            cacheWidth: cacheW,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          // Caption bar: which item this image belongs to.
          Container(
            width: double.infinity,
            color: AppColors.barOverlay,
            padding: EdgeInsets.fromLTRB(18, 12, 18, 12 + MediaQuery.of(context).padding.bottom),
            child: Text(
              label.isNotEmpty
                  ? '${it.name}  •  $label  •  Qty ${it.qty}'
                  : '${it.name}  •  Qty ${it.qty}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.text),
            ),
          ),
        ],
      ),
    );
  }
}

/// Big +/- quantity picker used when editing an existing order line.
class _QtyDialog extends StatefulWidget {
  final int initial;
  final String title;
  const _QtyDialog({required this.initial, required this.title});

  @override
  State<_QtyDialog> createState() => _QtyDialogState();
}

class _QtyDialogState extends State<_QtyDialog> {
  late int _qty = widget.initial < 1 ? 1 : widget.initial;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Nayi quantity chuno',
              style: TextStyle(fontSize: 14.5, color: AppColors.textDim)),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _step(Icons.remove, _qty > 1 ? () => setState(() => _qty--) : null),
              SizedBox(
                width: 76,
                child: Text(
                  '$_qty',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w900,
                      color: AppColors.accent),
                ),
              ),
              _step(Icons.add, () => setState(() => _qty++)),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _qty),
          child: const Text('Save'),
        ),
      ],
    );
  }

  Widget _step(IconData icon, VoidCallback? onTap) {
    return SizedBox(
      width: 56,
      height: 56,
      child: IconButton(
        onPressed: onTap,
        icon: Icon(icon, size: 28, color: AppColors.accent),
      ),
    );
  }
}
