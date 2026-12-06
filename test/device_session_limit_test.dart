import 'package:flutter_test/flutter_test.dart';

import 'package:outlet/data/device_session.dart';

/// Phone-limit rules (limit counting), tested against the pure decision
/// function DeviceSession.register() uses:
///
///   - limit 2 with both slots ACTIVE -> a NEW (3rd) phone is blocked;
///   - a phone that already occupies a slot (its own device doc still
///     has a live heartbeat - true right after a restart) is NEVER
///     blocked by the count, even when other phones filled every
///     remaining slot in the meantime.
///
/// The old check (`activeCount > maxDevices`) counted a restarting
/// phone against itself, so the 1st and 2nd phones got blocked as soon
/// as a 3rd phone was running - exactly what these tests pin down.
void main() {
  group('DeviceSession.shouldBlockDevice (phone limit)', () {
    test('limit 2: a 3rd phone is blocked while both slots are active', () {
      expect(
        DeviceSession.shouldBlockDevice(
            alreadyInSlot: false, otherActivePhones: 2, maxDevices: 2),
        isTrue,
      );
    });

    test('limit 2: the 1st phone is NOT blocked on restart', () {
      // Phone 1 restarts: its own slot heartbeat is still live, phone 2
      // is the only OTHER active phone.
      expect(
        DeviceSession.shouldBlockDevice(
            alreadyInSlot: true, otherActivePhones: 1, maxDevices: 2),
        isFalse,
      );
    });

    test('limit 2: the 2nd phone is NOT blocked on restart', () {
      expect(
        DeviceSession.shouldBlockDevice(
            alreadyInSlot: true, otherActivePhones: 1, maxDevices: 2),
        isFalse,
      );
    });

    test('a phone keeps its slot on restart even if others filled the limit',
        () {
      // 3 phones ended up running (a slot freed by a dead heartbeat was
      // taken by a new phone). The phone that ALREADY owns a slot still
      // restarts fine - reopening the app never loses your own slot.
      expect(
        DeviceSession.shouldBlockDevice(
            alreadyInSlot: true, otherActivePhones: 2, maxDevices: 2),
        isFalse,
      );
    });

    test('a NEW phone joins while a slot is free', () {
      expect(
        DeviceSession.shouldBlockDevice(
            alreadyInSlot: false, otherActivePhones: 1, maxDevices: 2),
        isFalse,
      );
    });

    test('regression: the old activeCount check blocked a restarting phone',
        () {
      // What the old code computed for a restarting phone with 3 active
      // apps (itself + 2 others): 3 > 2 -> blocked. We must not do that.
      final oldBehaviorBlocked = 3 > 2; // ignore: prefer_const_declarations
      expect(oldBehaviorBlocked, isTrue);
      expect(
        DeviceSession.shouldBlockDevice(
            alreadyInSlot: true, otherActivePhones: 2, maxDevices: 2),
        isFalse,
      );
    });

    test('other limits scale the same way', () {
      // limit 3: the 4th phone is blocked once 3 slots are active.
      expect(
        DeviceSession.shouldBlockDevice(
            alreadyInSlot: false, otherActivePhones: 3, maxDevices: 3),
        isTrue,
      );
      // limit 3: a new phone fits while only 2 slots are active.
      expect(
        DeviceSession.shouldBlockDevice(
            alreadyInSlot: false, otherActivePhones: 2, maxDevices: 3),
        isFalse,
      );
      // limit 1: the very first other phone blocks a new sign-in.
      expect(
        DeviceSession.shouldBlockDevice(
            alreadyInSlot: false, otherActivePhones: 1, maxDevices: 1),
        isTrue,
      );
    });
  });
}
