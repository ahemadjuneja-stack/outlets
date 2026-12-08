import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:cloud_functions/cloud_functions.dart';

import '../config/build_config.dart';

/// The vendor's SINGLE customer catalog link (v2).
///
/// One document per vendor at vendors/{uid}/shareLink/main, created /
/// reused / revoked through Cloud Functions. NO EXPIRY: the link works
/// until the vendor revokes or regenerates it. Every device can re-read
/// the same link, so "Share" always sends the SAME professional URL:
///   <SHARE_CATALOG_BASE_URL>/c/outlets-<random>
/// ("outlets" is fixed OUTLET branding - never the shop name.)
class ShareLinkInfo {
  final String token;
  final String slug;
  final int createdAt;
  final int? revokedAt;

  const ShareLinkInfo({
    required this.token,
    required this.slug,
    required this.createdAt,
    this.revokedAt,
  });

  bool get revoked => revokedAt != null;

  /// The full customer URL. [token] already carries the fixed "outlets"
  /// slug: "outlets-3f9c..." -> .../c/outlets-3f9c...
  String get url => '${BuildConfig.shareCatalogBaseUrl}/c/$token';

  factory ShareLinkInfo.fromMap(Map<String, dynamic> m) => ShareLinkInfo(
        token: (m['token'] ?? '') as String,
        slug: (m['slug'] ?? '') as String,
        createdAt: (m['createdAt'] as num? ?? 0).toInt(),
        revokedAt: (m['revokedAt'] as num?)?.toInt(),
      );
}

/// Creates / reuses / revokes the single catalog link (Cloud Functions)
/// and watches the link document (owner-only Firestore read).
///
/// The service is an interface-ish class: screens take it as a
/// constructor argument so widget tests can inject a fake without any
/// Firebase dependency.
class ShareCatalogService {
  /// Callable names - must match functions/src/index.js.
  static const _region = 'us-central1';

  FirebaseFunctions get _functions =>
      FirebaseFunctions.instanceFor(region: _region);

  /// Creates the vendor's link or returns the SAME active link again.
  /// [regenerate] revokes the old link first and creates a fresh one
  /// ("Create new link" button).
  Future<ShareLinkInfo> createOrGet({bool regenerate = false}) async {
    final res = await _functions
        .httpsCallable('createShareLink')
        .call<Object?>({'regenerate': regenerate});
    final data = Map<String, dynamic>.from(res.data as Map);
    return ShareLinkInfo(
      token: data['token'] as String,
      slug: (data['slug'] ?? '') as String,
      createdAt: (data['createdAt'] as num?)?.toInt() ?? 0,
      revokedAt: null,
    );
  }

  /// Revokes the link immediately (customers then see "Link revoked").
  Future<void> revoke() async {
    await _functions
        .httpsCallable('revokeShareLink')
        .call<Object?>(const {});
  }

  /// Live state of the vendor's single link (null = never created).
  Stream<ShareLinkInfo?> watch(String uid) {
    return FirebaseFirestore.instance
        .doc('vendors/$uid/shareLink/main')
        .snapshots()
        .map((snap) {
      if (!snap.exists) return null;
      final m = snap.data()!;
      if (!m.containsKey('tokenHash')) return null;
      return ShareLinkInfo(
        token: (m['token'] ?? '') as String,
        slug: (m['slug'] ?? '') as String,
        createdAt: (m['createdAt'] as num? ?? 0).toInt(),
        revokedAt: (m['revokedAt'] as num?)?.toInt(),
      );
    });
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
          return 'Too many attempts. Please wait a minute and retry.';
      }
    }
    return 'Could not update the link. Check your connection and retry.';
  }
}
