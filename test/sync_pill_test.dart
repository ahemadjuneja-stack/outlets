import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outlet/data/sync_service.dart';
import 'package:outlet/widgets/common.dart';

/// The sync pill: idle = clean static icon, syncing = smooth rotation.
Finder _pillSpin() => find.descendant(
  of: find.byType(SyncPill),
  matching: find.byType(RotationTransition),
);

void main() {
  testWidgets('SyncPill spins WHILE syncing and is static when idle',
      (tester) async {
    final s = SyncService.I;
    s.syncing = false;

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SyncPill())),
    );
    await tester.pump();

    // Idle: a clean static icon, no rotation animation running.
    expect(_pillSpin(), findsNothing);

    // A sync starts: the icon now rotates smoothly.
    s.syncing = true;
    s.notifyListeners();
    await tester.pump();
    expect(_pillSpin(), findsOneWidget);

    // Mid-spin frame: still rotating (continuous, not a one-shot).
    await tester.pump(const Duration(milliseconds: 700));
    expect(_pillSpin(), findsOneWidget);

    // Sync ends: back to the clean static icon.
    s.syncing = false;
    s.notifyListeners();
    await tester.pump();
    expect(_pillSpin(), findsNothing);
  });
}
