import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:flutter/foundation.dart';

import '../data/local_db.dart';
import '../models.dart';

/// Watches vendors/{uid}/inboundOrders - orders placed by CUSTOMERS
/// through the share-catalog web link - and handles accept / reject.
///
/// - Accept: imports the order into the local orders table (it becomes
///   a normal order: packable, synced to every device) and flips the
///   inbound status to 'accepted'. Duplicate-import-proof: the local DB
///   dedupes by inbound id.
/// - Reject: flips the status to 'rejected' (kept for history).
class InboundProvider extends ChangeNotifier {
  List<InboundOrder> orders = [];

  String? _uid;

  int get newCount => orders.where((o) => o.isNew).length;

  /// Inbound order (by id) already imported locally - the dedupe map.
  final Map<String, String> _importedAs = {};

  void listen(String uid) {
    if (_uid == uid && _sub != null) return;
    _uid = uid;
    _sub?.cancel();
    _sub = FirebaseFirestore.instance
        .collection('vendors/$uid/inboundOrders')
        .orderBy('createdAt', descending: true)
        .limit(50)
        .snapshots()
        .listen((snap) {
      orders = [
        for (final d in snap.docs)
          InboundOrder.fromMap({...d.data(), 'id': d.id}),
      ];
      notifyListeners();
    }, onError: (Object _) {
      // Offline / permission blip: keep the last list; the stream
      // re-fires automatically when connectivity returns.
    });
  }

  StreamSubscription? _sub;

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  /// Accepts an inbound order: imports it locally (idempotent) and
  /// marks it 'accepted' in the cloud. Returns the LOCAL order id.
  /// Throws only if the cloud update fails after the local import
  /// (the import itself can never duplicate).
  Future<String> accept(InboundOrder o) async {
    final uid = _uid;
    if (uid == null) throw StateError('Not listening');
    // Local import FIRST - the transaction inside dedupes by inbound
    // id, so a double tap or a retry can never create two orders.
    final localId = await LocalDb.I.importInboundOrder(o);
    _importedAs[o.id] = localId;
    await FirebaseFirestore.instance
        .doc('vendors/$uid/inboundOrders/${o.id}')
        .update({'status': 'accepted', 'handledAt': nowMs()});
    return localId;
  }

  /// Rejects an inbound order (cloud status only; nothing local).
  Future<void> reject(InboundOrder o) async {
    final uid = _uid;
    if (uid == null) throw StateError('Not listening');
    await FirebaseFirestore.instance
        .doc('vendors/$uid/inboundOrders/${o.id}')
        .update({'status': 'rejected', 'handledAt': nowMs()});
  }

  /// Local order id this inbound order was imported as, if any.
  String? importedAs(String inboundId) => _importedAs[inboundId];
}
