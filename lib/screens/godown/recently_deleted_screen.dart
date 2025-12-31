import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_theme.dart';
import '../../data/local_db.dart';
import '../../data/sync_service.dart';
import '../../models.dart';
import '../../state/catalog_provider.dart';
import '../../widgets/common.dart';

/// Recently Deleted - 30 day recovery for accidentally deleted
/// categories, subcategories and products.
class RecentlyDeletedScreen extends StatefulWidget {
  const RecentlyDeletedScreen({super.key});

  @override
  State<RecentlyDeletedScreen> createState() => _RecentlyDeletedScreenState();
}

class _RecentlyDeletedScreenState extends State<RecentlyDeletedScreen> {
  List<Tombstone>? _rows;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await LocalDb.I.purgeOldTombstones();
    final rows = await LocalDb.I.tombstones();
    if (mounted) setState(() => _rows = rows);
  }

  bool _restoring = false;

  Future<void> _restore(Tombstone t) async {
    if (_restoring) return; // double-tap guard
    _restoring = true;
    try {
      final result = await LocalDb.I.restoreTombstone(t.id);
      if (!mounted) return;
      if (result == 'ok') {
        await context.read<CatalogProvider>().reload();
        // Push the resurrection to the cloud right away.
        SyncService.I.schedule();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${t.name} restored')),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result)));
      }
      _load();
    } finally {
      _restoring = false;
    }
  }

  Future<void> _clearAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Clear all?'),
        // The dialog text must match what the button REALLY does:
        // clearTombstones() removes EVERY tombstone - including items
        // deleted today - so say exactly that.
        content: const Text(
            'ALL items in this list will be gone forever and cannot be restored - including items deleted today.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger, foregroundColor: Colors.black),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await LocalDb.I.clearTombstones();
      _load();
    }
  }

  IconData _icon(String type) => switch (type) {
        'category' => Icons.folder_outlined,
        'subcategory' => Icons.grid_view_outlined,
        _ => Icons.inventory_2_outlined,
      };

  String _typeLabel(String type) => switch (type) {
        'category' => 'Category',
        'subcategory' => 'Subcategory',
        _ => 'Product',
      };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Recently Deleted'),
        actions: [
          if (_rows != null && _rows!.isNotEmpty)
            IconButton(
              tooltip: 'Clear all',
              icon: const Icon(Icons.delete_forever_outlined, color: AppColors.danger),
              onPressed: _clearAll,
            ),
          const SizedBox(width: 6),
        ],
      ),
      body: _rows == null
          ? const Center(child: CircularProgressIndicator(color: AppColors.accent))
          : _rows!.isEmpty
              ? const EmptyState(
                  icon: Icons.restore,
                  title: 'Nothing deleted',
                  subtitle: 'Deleted categories, subcategories and products\nstay recoverable here for 30 days.',
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _rows!.length,
                  itemBuilder: (_, i) {
                    final t = _rows![i];
                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppColors.border, width: 1.2),
                      ),
                      child: Row(
                        children: [
                          Icon(_icon(t.entityType), size: 34, color: AppColors.textDim),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                                const SizedBox(height: 4),
                                Text(
                                  '${_typeLabel(t.entityType)}  •  deleted ${timeAgo(t.deletedAt)}',
                                  style: const TextStyle(fontSize: 13, color: AppColors.textDim),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed: () => _restore(t),
                            child: const Text('Restore', style: TextStyle(color: AppColors.accent)),
                          ),
                        ],
                      ),
                    );
                  },
                ),
    );
  }
}
