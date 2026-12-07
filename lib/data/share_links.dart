import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:cloud_functions/cloud_functions.dart';

import '../config/build_config.dart';

/// One share-catalog link row from
/// vendors/{uid}/shareLinks/{linkId}.
class ShareLink {
  final String id;
  /// The RAW token (from createShareLink only; never stored in
  /// Firestore - only its SHA-256 hash is). Null when this link was
  /// read back from Firestore (the token cannot be recovered).
  final String? token;
  final int createdAt;
  final int expiresAt;
  final int? revokedAt;
  final int orderCount;

  ShareLink({
    required this.id,
    this.token,
    required this.createdAt,
    required this.expiresAt,
    this.revokedAt,
    required this.orderCount,
  });

  int get remainingMs => expiresAt - DateTime.now().millisecondsSinceEpoch;

  bool get revoked => revokedAt != null;

  bool get expired => remainingMs <= 0;

  bool get active => !revoked && !expired;

  /// Full customer URL - only meaningful right after creation (the
  /// raw token is known only then).
  String get url => '${BuildConfig.shareCatalogBaseUrl}/c/$token';

  factory ShareLink.fromDoc(String id, Map<String, dynamic> m) => ShareLink(
        id: id,
        createdAt: (m['createdAt'] as num? ?? 0).toInt(),
        expiresAt: (m['expiresAt'] as num? ?? 0).toInt(),
        revokedAt: (m['revokedAt'] as num?)?.toInt(),
        orderCount: (m['orderCount'] as num? ?? 0).toInt(),
      );
}

/// Creates / revokes share-catalog links (Cloud Functions) and streams
/// the vendor's link list (Firestore read, owner-only per rules).
///
/// The service is an interface-ish class: [ShareLinksScreen] takes it
/// as a constructor argument so widget tests can inject a fake without
/// any Firebase dependency.
class ShareLinksService {
  /// Callable names - must match functions/src/index.js.
  static const _region = 'us-central1';

  FirebaseFunctions get _functions =>
      FirebaseFunctions.instanceFor(region: _region);

  /// Creates a fresh 24-hour link. Returns the link WITH its raw token
  /// (the one moment the token is ever handed to the vendor).
  Future<ShareLink> create() async {
    final res = await _functions
        .httpsCallable('createShareLink')
        .call<Object?>(const {});
    final data = Map<String, dynamic>.from(res.data as Map);
    final now = DateTime.now().millisecondsSinceEpoch;
    return ShareLink(
      id: data['linkId'] as String,
      token: data['token'] as String,
      createdAt: now,
      expiresAt: (data['expiresAtMs'] as num?)?.toInt() ?? now,
      orderCount: 0,
    );
  }

  /// Revokes a link immediately (customers then see "Link expired").
  Future<void> revoke(String linkId) async {
    await _functions
        .httpsCallable('revokeShareLink')
        .call<Object?>({'linkId': linkId});
  }

  /// Live list of the vendor's links, newest first.
  Stream<List<ShareLink>> watch(String uid) {
    return FirebaseFirestore.instance
        .collection('vendors/$uid/shareLinks')
        .orderBy('createdAt', descending: true)
        .limit(30)
        .snapshots()
        .map((snap) => [
              for (final d in snap.docs)
                if (d.data().containsKey('tokenHash'))
                  ShareLink.fromDoc(d.id, d.data()),
            ]);
  }

  /// Human-readable share error (never raw exception text - it can
  /// contain paths; the vendor sees a short actionable message).
  static String describeError(Object e) {
    if (e is FirebaseFunctionsException) {
      switch (e.code) {
        case 'unauthenticated':
          return 'Please sign in again, then retry.';
        case 'permission-denied':
          return 'Your subscription is inactive. Renew it to share your catalog.';
        case 'resource-exhausted':
          return 'Too many links created. Please wait a minute and retry.';
      }
    }
    return 'Could not create the link. Check your connection and retry.';
  }
}
