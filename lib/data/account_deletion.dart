import 'package:cloud_firestore/cloud_firestore.dart';

/// Deletes EVERY document the app keeps for one vendor from Firestore.
///
/// Order matters:
///   1. Stamp `deletionRequestedAt` on account/main (ONLY if the doc
///      still exists - see below). The security rules only allow the
///      owner to hard-delete catalog/order documents while this flag is
///      present, so normal sync traffic still cannot delete history by
///      accident.
///   2. Delete order line items, then the order documents.
///   3. Delete catalog (products / subcategories / categories) and device
///      records.
///   4. Delete account/main last (removing the flag only after everything
///      else is gone).
///
/// IDempotent by design: if an earlier attempt failed halfway, simply
/// running this again completes the deletion. The flag stamp checks the
/// doc's existence first (a merge `set` would silently RE-CREATE a
/// deleted account doc on a re-run), and every stage just re-lists and
/// deletes whatever is still there. Deleting a doc that no longer exists
/// is a no-op.
///
/// NOTE: the vendor's trialClaims/{email} record is NOT deleted, on
/// purpose: it is the one-trial-per-email ledger that survives account
/// deletion (see firestore.rules). The owner cannot delete it either.
class AccountDeletionService {
  AccountDeletionService._();

  static const List<String> _vendorCollections = [
    'products',
    'subcategories',
    'categories',
    'devices',
    'revokedDevices',
  ];

  static Future<void> deleteCloudData(String uid) async {
    final fs = FirebaseFirestore.instance;
    final vendor = fs.doc('vendors/$uid');
    final account = vendor.collection('account').doc('main');

    // 1) Unlock owner hard-deletes for this explicit deletion request.
    //    Existence check first: on a re-run after the account doc was
    //    already deleted, a blind merge-set would RE-CREATE it (and the
    //    create rules would reject it anyway, failing the retry).
    final accountSnap =
        await account.get(const GetOptions(source: Source.server));
    if (accountSnap.exists) {
      await account.set(
        {'deletionRequestedAt': DateTime.now().millisecondsSinceEpoch},
        SetOptions(merge: true),
      );
    }

    // 2) Orders and their line-item subcollection.
    final orders = await vendor
        .collection('orders')
        .get(const GetOptions(source: Source.server));
    for (final order in orders.docs) {
      final items = await order.reference
          .collection('items')
          .get(const GetOptions(source: Source.server));
      await _deleteAll(items.docs);
      await order.reference.delete();
    }

    // 3) Catalog + device records.
    for (final name in _vendorCollections) {
      final snap = await vendor
          .collection(name)
          .get(const GetOptions(source: Source.server));
      await _deleteAll(snap.docs);
    }

    // 4) The profile/subscription document last.
    await account.delete();
  }

  /// Firestore batches cap at 500 writes; use 400 to leave headroom.
  static Future<void> _deleteAll(
      List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) async {
    const chunk = 400;
    for (var i = 0; i < docs.length; i += chunk) {
      final batch = FirebaseFirestore.instance.batch();
      for (final d in docs.skip(i).take(chunk)) {
        batch.delete(d.reference);
      }
      await batch.commit();
    }
  }
}
