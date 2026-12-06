import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Device sessions - ACTIVE logins, not dead registrations.
///
/// The 2-phone limit now counts phones where the app is actually OPEN:
///   - While the app runs it writes a heartbeat ("lastSeen") to
///     vendors/{uid}/devices/{deviceId} every 2 minutes.
///   - A device whose heartbeat is older than 10 minutes (app closed,
///     killed, or the app was uninstalled/reinstalled) no longer occupies
///     a slot, so a 3rd phone can sign in as soon as one of the other
///     phones closes the app.
///   - Signing out deletes this phone's device record immediately,
///     freeing the slot at once.
/// Long-dead records (30+ days) are pruned automatically so the list
/// stays clean. Offline sign-ins are still allowed (offline-first) and
/// the check repeats once online - daily work never stops.
class DeviceSession {
  DeviceSession._();
  static final DeviceSession I = DeviceSession._();

  /// A device counts as ACTIVE while its heartbeat is younger than this.
  static const int activeWindowMs = 10 * 60 * 1000; // 10 minutes

  /// How often a running app refreshes its heartbeat.
  static const Duration heartbeatEvery = Duration(minutes: 2);

  /// Device registrations not seen for this long are deleted.
  static const int pruneAfterMs = 30 * 24 * 3600 * 1000; // 30 days

  Timer? _heartbeat;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _deviceListener;
  String? _uid;

  /// Set while the vendor's OWN account deletion is in progress. The
  /// device doc disappearing is then self-inflicted (the deletion flow
  /// removes it), NOT an admin removal - so the remote-sign-out callback
  /// must stay silent: firing it would run AuthProvider.signOut() in the
  /// middle of the deletion and fight it (freeing slots that are already
  /// being deleted, signing out Firebase before user.delete() runs).
  bool _selfDeletion = false;

  /// Set by AuthProvider: called when THIS phone is removed by an admin.
  /// The device doc disappears -> heartbeat/listener notice it and the
  /// local Firebase session is ended (no zombie phone occupying a slot).
  static void Function()? onRemoteSignOut;

  void _remoteSignOut() {
    if (_selfDeletion) return; // our own deletion, not an admin removal
    final cb = onRemoteSignOut;
    if (cb == null) return;
    _heartbeat?.cancel();
    _heartbeat = null;
    _deviceListener?.cancel();
    _deviceListener = null;
    _uid = null;
    cb();
  }

  /// Stable per-install device id (survives updates, new on reinstall).
  Future<String> deviceId() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString('device_id');
    if (id == null) {
      id = 'dev_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(0x7FFFFFFF)}';
      await prefs.setString('device_id', id);
    }
    return id;
  }

  /// Registers this phone for [uid]. Returns false only when the account
  /// is already ACTIVE on the maximum number of OTHER phones, or when an
  /// admin has removed this exact phone (revocation marker).
  Future<bool> register(String uid) async {
    try {
      final fs = FirebaseFirestore.instance;
      final id = await deviceId();

      // Admin removed THIS phone earlier: force a real sign-out and clear
      // the one-shot marker so a later explicit sign-in can work again.
      // Without this check, reopening the app would silently recreate the
      // device doc that the admin deleted.
      final revoked = await fs
          .doc('vendors/$uid/revokedDevices/$id')
          .get(const GetOptions(source: Source.server));
      if (revoked.exists) {
        try {
          await revoked.reference.delete();
        } catch (_) {}
        _remoteSignOut();
        return false;
      }

      final snap = await fs
          .collection('vendors/$uid/devices')
          .get(const GetOptions(source: Source.server));
      final now = DateTime.now().millisecondsSinceEpoch;

      var maxDevices = 2;
      try {
        final acc = await fs
            .doc('vendors/$uid/account/main')
            .get(const GetOptions(source: Source.server));
        maxDevices = ((acc.data()?['maxDevices'] as num?) ?? 2).toInt();
      } catch (_) {}

      final docs = snap.docs;
      // Count ALL active phones, including this one. Previously an
      // already-registered device bypassed the limit entirely, so a 3rd
      // phone could stay logged in forever by simply reopening the app.
      final activeCount = docs
          .where((d) =>
              (((d.data()['lastSeen'] as num?) ?? 0).toInt() >
              now - activeWindowMs))
          .length;
      if (activeCount > maxDevices) {
        return false; // Too many RUNNING apps (including this phone).
      }

      // Occupy the slot with a fresh heartbeat.
      await fs.doc('vendors/$uid/devices/$id').set(
          {'platform': 'android', 'lastSeen': now},
          SetOptions(merge: true));

      // Prune registrations that have been dead for a month (reinstalled
      // phones, thrown-away devices...).
      for (final d in docs) {
        final seen = ((d.data()['lastSeen'] as num?) ?? 0).toInt();
        if (seen > 0 && seen < now - pruneAfterMs) {
          try {
            await d.reference.delete();
          } catch (_) {}
        }
      }

      await startHeartbeat(uid);
      return true;
    } catch (_) {
      // Offline / Firestore unreachable: allow working locally; the
      // check repeats on the next app start or sync.
      return true;
    }
  }

  /// Keeps this phone's slot warm while the app is open, and watches its
  /// own device doc: admin deletion signs this phone out immediately.
  Future<void> startHeartbeat(String uid) async {
    _uid = uid;
    _heartbeat?.cancel();
    _deviceListener?.cancel();
    _heartbeat = Timer.periodic(heartbeatEvery, (_) => beatNow());
    try {
      final id = await deviceId();
      _deviceListener = FirebaseFirestore.instance
          .doc('vendors/$uid/devices/$id')
          .snapshots()
          .listen(
        (snap) {
          if (!snap.exists) _remoteSignOut();
        },
        onError: (_) {}, // offline: the heartbeat retry handles it
      );
    } catch (_) {}
  }

  /// One heartbeat write. Uses update() (NOT set(merge:true)) so an admin
  /// deleting the doc really removes this phone - a merged set would
  /// silently recreate it on the next tick.
  Future<void> beatNow() async {
    final uid = _uid;
    if (uid == null) return;
    try {
      final id = await deviceId();
      await FirebaseFirestore.instance
          .doc('vendors/$uid/devices/$id')
          .update({'lastSeen': DateTime.now().millisecondsSinceEpoch});
    } on FirebaseException catch (e) {
      // Doc removed by admin -> real remote sign-out. Other errors
      // (offline / permission) keep the offline-first session alive.
      if (e.code == 'not-found') _remoteSignOut();
    } catch (_) {}
  }

  /// Called from AuthProvider.deleteAccount() BEFORE the cloud data is
  /// removed: stops the heartbeat and the device-doc listener, and marks
  /// the session so the vanishing device doc is not mistaken for an
  /// admin removal (no remote-sign-out, no zombie heartbeat writes -
  /// a heartbeat landing mid-deletion would just re-create the doc).
  ///
  /// Idempotent: safe to call again if a previous deletion attempt
  /// failed halfway and is being re-run.
  Future<void> stopForSelfDeletion() async {
    _selfDeletion = true;
    _heartbeat?.cancel();
    _heartbeat = null;
    _deviceListener?.cancel();
    _deviceListener = null;
    _uid = null;
  }

  /// Called when a deletion attempt FAILED midway: un-suppresses the
  /// remote-sign-out callback and re-registers this phone (re-creating
  /// the device slot if the deletion got as far as removing it), so the
  /// session keeps working normally and a retry can happen anytime.
  Future<void> resumeAfterFailedDeletion(String uid) async {
    _selfDeletion = false;
    await register(uid);
  }

  /// Called from signOut(): stop the heartbeat and free the slot at once.
  /// Must run while the Firebase session is still signed in (the device
  /// doc lives under the vendor's own subtree).
  Future<void> signOutCleanup(String? uid) async {
    _heartbeat?.cancel();
    _heartbeat = null;
    _deviceListener?.cancel();
    _deviceListener = null;
    final u = uid ?? _uid;
    _uid = null;
    if (u == null) return;
    try {
      final id = await deviceId();
      await FirebaseFirestore.instance
          .doc('vendors/$u/devices/$id')
          .delete();
    } catch (_) {}
  }
}
