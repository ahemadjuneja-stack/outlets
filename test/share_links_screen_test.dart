import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outlet/app_theme.dart';
import 'package:outlet/config/build_config.dart';
import 'package:outlet/data/share_links.dart';
import 'package:outlet/screens/share_links_screen.dart';

/// Share catalog link UI (fake service, no Firebase):
///  - Create shows the new link card with the URL from the callable;
///  - the link list (Firestore watch) shows remaining time and the
///    order count, and updates when the stream re-fires;
///  - Revoke calls the service and the link leaves the Active set.
void main() {
  Future<void> pumpScreen(
    WidgetTester tester,
    _FakeShareLinksService service,
  ) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: ShareLinksScreen(uid: 'vendor-1', service: service),
    ));
    await tester.pump(); // let the watch() stream deliver
  }

  testWidgets('create shows the new link card with the URL', (tester) async {
    final service = _FakeShareLinksService();
    await pumpScreen(tester, service);

    expect(find.text('Create new link (valid 24 hours)'), findsOneWidget);
    await tester.tap(find.text('Create new link (valid 24 hours)'));
    await tester.pumpAndSettle();

    expect(service.createCalls, 1);
    expect(find.text('New link created'), findsOneWidget);
    expect(
      find.text(
          '${BuildConfig.shareCatalogBaseUrl}/c/${service.lastCreatedToken}'),
      findsOneWidget,
    );
  });

  testWidgets('the links list shows remaining time and order count',
      (tester) async {
    final service = _FakeShareLinksService();
    await pumpScreen(tester, service);

    expect(find.text('Your links'), findsOneWidget);
    expect(find.textContaining('Expires in 2'), findsOneWidget);
    expect(find.textContaining('3 orders'), findsOneWidget);
    expect(find.text('Revoke'), findsOneWidget);
  });

  testWidgets('revoke calls the service for the active link',
      (tester) async {
    final service = _FakeShareLinksService();
    await pumpScreen(tester, service);

    await tester.tap(find.text('Revoke'));
    await tester.pumpAndSettle();

    expect(service.revokedIds, ['lnk_active']);
    // The stream re-fired with the revoked flag -> no more Revoke button.
    expect(find.text('Revoke'), findsNothing);
    expect(find.text('Revoked'), findsOneWidget);
  });

  testWidgets('a service error surfaces a clean message, not raw text',
      (tester) async {
    final service = _FakeShareLinksService(throwOnCreate: true);
    await pumpScreen(tester, service);

    await tester.tap(find.text('Create new link (valid 24 hours)'));
    await tester.pumpAndSettle();

    expect(service.createCalls, 1);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.textContaining('Could not create the link'), findsOneWidget);
  });
}

/// Deterministic fake of the share-link service: no Firebase needed.
/// (extends, not implements: the private `_functions` getter stays
/// inherited but unused - all public methods are overridden.)
class _FakeShareLinksService extends ShareLinksService {
  _FakeShareLinksService({this.throwOnCreate = false});

  final bool throwOnCreate;
  int createCalls = 0;
  String lastCreatedToken = 'f' * 32;
  List<String> revokedIds = [];

  final _controller = StreamController<List<ShareLink>>.broadcast();

  List<ShareLink> get _links => [
        ShareLink(
          id: 'lnk_active',
          createdAt: DateTime.now().millisecondsSinceEpoch,
          expiresAt:
              DateTime.now().millisecondsSinceEpoch + 2 * 3600 * 1000 + 5 * 60 * 1000,
          orderCount: 3,
        ),
      ];

  @override
  Future<ShareLink> create() async {
    createCalls++;
    if (throwOnCreate) {
      throw Exception('INTERNAL /vendors/vendor-1/shareLinks refused');
    }
    return ShareLink(
      id: 'lnk_new',
      token: lastCreatedToken,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      expiresAt:
          DateTime.now().millisecondsSinceEpoch + 24 * 3600 * 1000,
      orderCount: 0,
    );
  }

  @override
  Future<void> revoke(String linkId) async {
    revokedIds.add(linkId);
    _controller.add([
      ShareLink(
        id: 'lnk_active',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        expiresAt:
            DateTime.now().millisecondsSinceEpoch + 2 * 3600 * 1000,
        revokedAt: DateTime.now().millisecondsSinceEpoch,
        orderCount: 3,
      ),
    ]);
  }

  @override
  Stream<List<ShareLink>> watch(String uid) async* {
    yield _links;
    await for (final links in _controller.stream) {
      yield links;
    }
  }
}
