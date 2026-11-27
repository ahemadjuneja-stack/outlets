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
  String? _uid;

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
  /// is already ACTIVE on the maximum number of OTHER phones.
  Future<bool> register(String uid) async {
    try {
      final fs = FirebaseFirestore.instance;
      final id = await deviceId();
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
      final isMine = docs.any((d) => d.id == id);
      final activeOthers = docs
          .where((d) =>
              d.id != id &&
              (((d.data()['lastSeen'] as num?) ?? 0).toInt() > now - activeWindowMs))
          .length;

      if (!isMine && activeOthers >= maxDevices) {
        return false; // Both slots are busy with RUNNING apps.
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

      startHeartbeat(uid);
      return true;
    } catch (_) {
      // Offline / Firestore unreachable: allow working locally; the
      // check repeats on the next app start or sync.
      return true;
    }
  }

  /// Keeps this phone's slot warm while the app is open.
  void startHeartbeat(String uid) {
    _uid = uid;
    _heartbeat?.cancel();
    _heartbeat = Timer.periodic(heartbeatEvery, (_) => beatNow());
  }

  /// One heartbeat write - safe to call on resume, retry, etc.
  Future<void> beatNow() async {
    final uid = _uid;
    if (uid == null) return;
    try {
      final id = await deviceId();
      await FirebaseFirestore.instance
          .doc('vendors/$uid/devices/$id')
          .set({'lastSeen': DateTime.now().millisecondsSinceEpoch},
              SetOptions(merge: true));
    } catch (_) {}
  }

  /// Called from signOut(): stop the heartbeat and free the slot at once.
  /// Must run while the Firebase session is still signed in (the device
  /// doc lives under the vendor's own subtree).
  Future<void> signOutCleanup(String? uid) async {
    _heartbeat?.cancel();
    _heartbeat = null;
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
