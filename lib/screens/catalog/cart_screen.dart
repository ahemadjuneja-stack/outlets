import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../models.dart';
import '../../state/cart_provider.dart';
import '../../state/orders_provider.dart';
import '../../state/settings_provider.dart';
import '../../widgets/common.dart';

/// Cart with a minimal checkout: only Shop Name and City Name show by
/// default. Optional Mobile Number / Address appear behind a clean "+"
/// expand button, so the default screen stays clutter-free for fast order
/// taking. Prices are shown only if "Show Price" is ON in Settings.
class CartScreen extends StatefulWidget {
  const CartScreen({super.key});

  @override
  State<CartScreen> createState() => _CartScreenState();
}

class _CartScreenState extends State<CartScreen> {
  final _shop = TextEditingController();
  final _city = TextEditingController();
  final _address = TextEditingController();
  final _mobile = TextEditingController();
  final _note = TextEditingController();
  bool _moreDetails = false; // + expand: Mobile / Address / Note
  bool _placing = false;

  @override
  void dispose() {
    _shop.dispose();
    _city.dispose();
    _address.dispose();
    _mobile.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _placeOrder() async {
    final cart = context.read<CartProvider>();
    if (cart.items.isEmpty) return;
    if (_shop.text.trim().isEmpty) {
      _toast('Please enter the Shop Name');
      return;
    }
    final mobile = _mobile.text.trim();
    if (_moreDetails && mobile.isNotEmpty && !RegExp(r'^[0-9+\-\s]{6,15}$').hasMatch(mobile)) {
      _toast('Please enter a valid Mobile Number');
      return;
    }

    final shopName = _shop.text.trim();
    setState(() => _placing = true);
    await context.read<OrdersProvider>().placeOrder(
          // Shop name doubles as the customer/display name on the minimal
          // default checkout (Customer Name field is intentionally gone).
          customerName: shopName,
          shopName: shopName,
          city: _city.text,
          address: _address.text,
          mobile: mobile,
          note: _note.text,
          cartItems: cart.items,
        );
    await cart.clear();
    if (!mounted) return;
    setState(() => _placing = false);
    _toast('Order saved - shop staff will see it for packing');
    Navigator.of(context).pop();
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final cart = context.watch<CartProvider>();
    final showPrice = context.watch<SettingsProvider>().showPrice;
    return Scaffold(
      appBar: AppBar(title: Text('My Cart (${cart.count})')),
      body: cart.items.isEmpty
          ? const EmptyState(
              icon: Icons.remove_shopping_cart_outlined,
              title: 'Cart is empty',
              subtitle: 'Browse the Catalog and add products.',
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                ...cart.items.map((it) => _itemTile(it, showPrice)),
                const SizedBox(height: 18),
                _customerForm(),
                const SizedBox(height: 18),
                if (showPrice) ...[
                  _totalRow(cart.total),
                  const SizedBox(height: 14),
                ],
                FilledButton(
                  onPressed: _placing ? null : _placeOrder,
                  child: _placing
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(color: AppColors.onAccent, strokeWidth: 3),
                        )
                      : Text(showPrice ? 'Place Order  •  ${money(cart.total)}' : 'Place Order'),
                ),
                const SizedBox(height: 24),
              ],
            ),
    );
  }

  Widget _itemTile(CartItem it, bool showPrice) {
    final cart = context.read<CartProvider>();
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
              width: 74,
              height: 74,
              child: SyncedImage(photoBase64: it.photoBase64),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  it.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
                if (it.size.isNotEmpty || it.variant.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    [if (it.size.isNotEmpty) it.size, if (it.variant.isNotEmpty) it.variant].join('  •  '),
                    style: const TextStyle(fontSize: 13.5, color: AppColors.textDim),
                  ),
                ],
                const SizedBox(height: 6),
                Text(
                  showPrice ? '${money(it.rate)}  x  ${it.qty}' : 'Qty  ${it.qty}',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: showPrice ? AppColors.accent : AppColors.text,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Column(
            children: [
              QtyStepper(
                value: it.qty,
                size: 36,
                onChanged: (q) {
                  if (it.dbId != null) cart.setQty(it.dbId!, q);
                },
              ),
              IconButton(
                tooltip: 'Remove',
                icon: const Icon(Icons.delete_outline, color: AppColors.danger, size: 24),
                onPressed: it.dbId == null ? null : () => cart.remove(it.dbId!),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Minimal checkout: only Shop Name + City by default; Mobile and
  /// Address appear behind a clean "+" expand button.
  Widget _customerForm() {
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
          const Text('Order Details', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 14),
          TextField(
            controller: _shop,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Shop Name *'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _city,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'City Name'),
          ),
          if (_moreDetails) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _address,
              textCapitalization: TextCapitalization.words,
              maxLines: 2,
              decoration: const InputDecoration(labelText: 'Address'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _mobile,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Mobile Number', prefixIcon: Icon(Icons.call_outlined)),
            ),
            const SizedBox(height: 12),
            // Customer note / instructions - shown to shop staff while
            // packing the order.
            TextField(
              controller: _note,
              textCapitalization: TextCapitalization.sentences,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Note / Instructions',
                prefixIcon: Icon(Icons.sticky_note_2_outlined),
              ),
            ),
          ],
          const SizedBox(height: 14),
          // Clean "+" expand toggle for the optional fields.
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.accent,
                side: BorderSide(color: _moreDetails ? AppColors.border : AppColors.accent, width: 1.4),
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              onPressed: () => setState(() => _moreDetails = !_moreDetails),
              icon: Icon(_moreDetails ? Icons.remove : Icons.add, size: 24),
              label: Text(
                _moreDetails ? 'Hide Mobile & Address' : 'Mobile & Address',
                style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _totalRow(double total) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border, width: 1.2),
      ),
      child: Row(
        children: [
          const Text('Order Total', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const Spacer(),
          Text(money(total), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: AppColors.accent)),
        ],
      ),
    );
  }
}
