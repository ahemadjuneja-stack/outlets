import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:outlet/data/pin_service.dart';

/// Wrong-PIN lockout: 5 wrong attempts start a temporary wait, every
/// further lockout doubles it (30s, 60s, 120s ... capped at 15 min),
/// the correct PIN is refused DURING the wait, and the whole state is
/// persisted so killing the app does not escape it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// Controllable clock: no real waiting, and the doubling is verifiable.
  var now = DateTime(2026, 12, 6, 10);

  setUp(() async {
    now = DateTime(2026, 12, 6, 10);
    PinService.clock = () => now;
    SharedPreferences.setMockInitialValues({});
    await PinService.I.clearPin();
    await PinService.I.setPin('1234');
  });

  tearDownAll(() {
    PinService.clock = DateTime.now; // restore the real clock
  });

  Future<void> wrongTimes(int n) async {
    for (var i = 0; i < n; i++) {
      await PinService.I.verify('0000');
    }
  }

  test('five wrong PINs start a lockout; the right PIN is refused during it',
      () async {
    await wrongTimes(4);
    expect(PinService.I.isLockedOut, isFalse,
        reason: '4 wrong attempts must not lock yet');

    await wrongTimes(1); // the 5th wrong attempt
    expect(PinService.I.isLockedOut, isTrue);
    expect(PinService.I.lockoutRemaining!.inSeconds, 30);

    // Even the CORRECT PIN is refused while locked out - otherwise the
    // lockout would be a free brute-force oracle.
    expect(await PinService.I.verify('1234'), isFalse);
    // ... and the refused attempt did NOT extend or restart the wait.
    expect(PinService.I.lockoutRemaining!.inSeconds, 30);
  });

  test('every further lockout doubles the wait (30s -> 60s -> 120s)',
      () async {
    await wrongTimes(5);
    expect(PinService.I.lockoutRemaining!.inSeconds, 30);

    now = now.add(const Duration(seconds: 31)); // wait out the first one
    expect(PinService.I.isLockedOut, isFalse);

    await wrongTimes(5);
    expect(PinService.I.lockoutRemaining!.inSeconds, 60,
        reason: 'the second lockout must wait twice as long');

    now = now.add(const Duration(seconds: 61));
    expect(PinService.I.isLockedOut, isFalse);

    await wrongTimes(5);
    expect(PinService.I.lockoutRemaining!.inSeconds, 120,
        reason: 'the third lockout must wait four times the base');
  });

  test('the correct PIN resets the attempt counter', () async {
    await wrongTimes(4);
    expect(await PinService.I.verify('1234'), isTrue);
    // The counter starts from zero again: 4 fresh wrongs do not lock.
    await wrongTimes(4);
    expect(PinService.I.isLockedOut, isFalse);
  });

  test('a running lockout survives an app restart', () async {
    await wrongTimes(5);
    expect(PinService.I.isLockedOut, isTrue);

    // Simulate a fresh launch: the gate state is re-read from storage.
    await PinService.I.load();
    expect(PinService.I.isLockedOut, isTrue,
        reason: 'killing the app must not escape the wait');
    expect(PinService.I.lockoutRemaining!.inSeconds, 30);
  });
}
