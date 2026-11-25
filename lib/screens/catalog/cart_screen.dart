import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../models.dart';
import '../../state/cart_provider.dart';
import '../../state/orders_provider.dart';
import '../../widgets/common.dart';

/// Cart with customer details. Placing an order saves it locally first
/// (works fully offline) and syncs it later with a snapshot of every item
/// (photo, name, rate, size, variant, quantity).
class CartScreen extends StatefulWidget {
  const CartScreen({super.key});

  @override
  State<CartScreen> createState() => _CartScreenState();
}

class _CartScreenState extends State<CartScreen> {
  final _name = TextEditingController();
  final _shop = TextEditingController();
  final _city = TextEditingController();
  final _address = TextEditingController();
  final _mobile = TextEditingController();
  bool _placing = false;

  @override
  void dispose() {
    _name.dispose();
    _shop.dispose();
    _city.dispose();
    _address.dispose();
    _mobile.dispose();
    super.dispose();
  }

  Future<void> _placeOrder() async {
    final cart = context.read<CartProvider>();
    if (cart.items.isEmpty) return;
    if (_name.text.trim().isEmpty) {
      _toast('Please enter Customer Name');
      return;
    }
    final mobile = _mobile.text.trim();
    if (mobile.isEmpty || !RegExp(r'^[0-9+\-\s]{6,15}$').hasMatch(mobile)) {
      _toast('Please enter a valid Mobile Number');
      return;
    }

    setState(() => _placing = true);
    await context.read<OrdersProvider>().placeOrder(
          customerName: _name.text,
          shopName: _shop.text,
          city: _city.text,
          address: _address.text,
          mobile: mobile,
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
                ...cart.items.map(_itemTile),
                const SizedBox(height: 18),
                _customerForm(),
                const SizedBox(height: 18),
                _totalRow(cart.total),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: _placing ? null : _placeOrder,
                  child: _placing
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(color: AppColors.onAccent, strokeWidth: 3),
                        )
                      : Text('Place Order  •  ${money(cart.total)}'),
                ),
                const SizedBox(height: 24),
              ],
            ),
    );
  }

  Widget _itemTile(CartItem it) {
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
                const SizedBox(height: 4),
                Text(
                  [
                    if (it.size.isNotEmpty) 'Size: ${it.size}',
                    if (it.variant.isNotEmpty) 'Variant: ${it.variant}',
                  ].join('  •  '),
                  style: const TextStyle(fontSize: 13.5, color: AppColors.textDim),
                ),
                const SizedBox(height: 6),
                Text(
                  '${money(it.rate)}  x  ${it.qty}',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.accent),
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
          const Text('Customer Details', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 14),
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Customer Name *'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _shop,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Shop Name'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _city,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'City'),
          ),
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
            decoration: const InputDecoration(labelText: 'Mobile Number *', prefixIcon: Icon(Icons.call_outlined)),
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
