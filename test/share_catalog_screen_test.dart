import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outlet/app_theme.dart';
import 'package:outlet/data/share_catalog.dart';
import 'package:outlet/screens/godown/share_catalog_screen.dart';
import 'package:outlet/state/auth_provider.dart';
import 'package:outlet/utils/app_share.dart' as app_share;
import 'package:provider/provider.dart';

/// The SINGLE-LINK share screen (v2, fake service, no Firebase):
///  - One link per vendor: created once, then the SAME URL is reused;
///  - NO expiry anywhere in the UI (no "expires in", no 24-hour copy);
///  - Share on WhatsApp is the primary action (WhatsApp deep link first);
///  - Revoke is a confirm-guarded danger action; Create New Link
///    regenerates (old link dies first).
void main() {
  // Record what shareViaWhatsApp does (no platform plugins in the VM).
  final launchedUris = <Uri>[];
  final systemShares = <String>[];

  setUp(() {
    launchedUris.clear();
    systemShares.clear();
    app_share.urlLauncherForTest = (uri) async {
      launchedUris.add(uri);
      return true; // WhatsApp installed -> deep link wins
    };
    app_share.systemSharerForTest = (text) async => systemShares.add(text);
  });

  tearDown(() {
    app_share.urlLauncherForTest = null;
    app_share.systemSharerForTest = null;
  });
  Future<void> pumpScreen(
    WidgetTester tester,
    _FakeShareCatalogService service,
  ) async {
    await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>(
      create: (_) => AuthProvider(),
      child: MaterialApp(
        theme: AppTheme.dark,
        home: ShareCatalogScreen(uid: 'vendor-1', service: service),
      ),
    ));
    await tester.pump(); // let the watch() stream deliver
    await tester.pump(const Duration(milliseconds: 10));
  }

  testWidgets('with no link yet: the primary button creates the link and shares',
      (tester) async {
    final service = _FakeShareCatalogService(hasLink: false);
    await pumpScreen(tester, service);

    expect(find.text('No link yet'), findsOneWidget);
    await tester.ensureVisible(find.text('Share on WhatsApp'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Share on WhatsApp'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(service.createCalls, 1,
        reason: 'the first share creates the ONE link');
    expect(launchedUris.length, 1);
    expect(launchedUris.first.scheme, 'whatsapp');
    final shared = launchedUris.first.queryParameters['text']!;
    // The token rides in the URL (fixed "outlets" branding); the share
    // text is STRICTLY OUTLET-branded - no vendor name lookup, no
    // network round trip before WhatsApp opens.
    expect(shared, contains('/c/outlets-${'a1' * 16}'));
    expect(shared, contains('OUTLET'));
    expect(systemShares, isEmpty,
        reason: 'WhatsApp present -> no system sheet fallback');

    // The link is live ON THE SCREEN immediately - the vendor does NOT
    // have to leave and re-enter the screen to see / re-share it.
    expect(find.text('Your catalog link is active'), findsOneWidget);
    expect(find.textContaining('/c/outlets-'), findsOneWidget);
  });

  testWidgets('an ACTIVE link is reused verbatim - same URL, same device',
      (tester) async {
    final service = _FakeShareCatalogService(hasLink: true);
    await pumpScreen(tester, service);

    expect(find.text('Your catalog link is active'), findsOneWidget);
    expect(find.textContaining('/c/outlets-'), findsOneWidget);
    // NO expiry copy anywhere.
    expect(find.textContaining('24 hour'), findsNothing);
    expect(find.textContaining('Expires'), findsNothing);

    await tester.ensureVisible(find.text('Share on WhatsApp'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Share on WhatsApp'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(service.createCalls, 0,
        reason: 'an active link is NEVER re-created');
    expect(launchedUris.length, 1);
    expect(launchedUris.first.queryParameters['text'],
        contains('/c/outlets-${'a1' * 16}'));
  });

  testWidgets('WhatsApp missing -> the SYSTEM share sheet gets the text',
      (tester) async {
    // Simulate a phone without WhatsApp: the deep link FAILS (still tried
    // first). The recorder stays active.
    app_share.urlLauncherForTest = (uri) async {
      launchedUris.add(uri);
      return false;
    };
    final service = _FakeShareCatalogService(hasLink: true);
    await pumpScreen(tester, service);

    await tester.ensureVisible(find.text('Share on WhatsApp'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Share on WhatsApp'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(launchedUris.length, 1,
        reason: 'WhatsApp is still TRIED first');
    expect(systemShares.length, 1,
        reason: 'the system sheet is the fallback, same text');
    expect(systemShares.first,
        contains('/c/outlets-${'a1' * 16}'));
    // NO clipboard anywhere in the flow.
    expect(systemShares.first.contains('copied'), isFalse);
  });

  testWidgets('Revoke asks for confirmation, then revokes instantly',
      (tester) async {
    final service = _FakeShareCatalogService(hasLink: true);
    await pumpScreen(tester, service);

    await tester.tap(find.text('Revoke Link'));
    await tester.pump();
    expect(find.text('Revoke this link?'), findsOneWidget);
    await tester.tap(find.text('Revoke').last); // the dialog button
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(service.revokeCalls, 1);
    // The stream re-fired with the revoked flag.
    expect(find.text('Link revoked'), findsOneWidget);
  });

  testWidgets('Create New Link regenerates: revoke first, then a fresh token',
      (tester) async {
    final service = _FakeShareCatalogService(hasLink: true);
    await pumpScreen(tester, service);

    await tester.tap(find.text('Create New Link'));
    await tester.pump();
    expect(find.text('Create a new link?'), findsOneWidget);
    await tester.tap(find.text('Create New Link').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(service.revokeCalls, 1,
        reason: 'the OLD link is revoked FIRST');
    expect(service.createCalls, 1);
    expect(service.lastCreateRegenerate, isTrue);
    expect(launchedUris, isEmpty,
        reason: 'regenerating does NOT auto-share');
  });

  testWidgets('a service error surfaces a clean message, not raw text',
      (tester) async {
    final service = _FakeShareCatalogService(hasLink: false, throwOnCreate: true);
    await pumpScreen(tester, service);

    await tester.ensureVisible(find.text('Share on WhatsApp'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Share on WhatsApp'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(service.createCalls, 1);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.textContaining('Could not update the link'), findsOneWidget);
  });
}

/// Deterministic fake of the single-link service: no Firebase needed.
/// (extends, not implements: the private `_functions` getter stays
/// inherited but unused - all public methods are overridden.)
class _FakeShareCatalogService extends ShareCatalogService {
  _FakeShareCatalogService({
    required bool hasLink,
    this.throwOnCreate = false,
  }) : link = hasLink
            ? ShareLinkInfo(
                token: 'outlets-${'a1' * 16}',
                slug: 'outlets',
                createdAt: DateTime.now().millisecondsSinceEpoch,
              )
            : null;

  final bool throwOnCreate;
  ShareLinkInfo? link;
  int createCalls = 0;
  int revokeCalls = 0;
  bool lastCreateRegenerate = false;

  String get token => 'outlets-${'a1' * 16}';

  final _controller = StreamController<ShareLinkInfo?>.broadcast();

  @override
  Future<ShareLinkInfo> createOrGet({bool regenerate = false}) async {
    createCalls++;
    lastCreateRegenerate = regenerate;
    if (throwOnCreate) {
      throw Exception('INTERNAL: callable createShareLink failed');
    }
    link = ShareLinkInfo(
      token: token,
      slug: 'outlets',
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    return link!;
  }

  @override
  Future<void> revoke() async {
    revokeCalls++;
    link = ShareLinkInfo(
      token: token,
      slug: 'outlets',
      createdAt: DateTime.now().millisecondsSinceEpoch,
      revokedAt: DateTime.now().millisecondsSinceEpoch,
    );
    _controller.add(link);
  }

  @override
  Stream<ShareLinkInfo?> watch(String uid) async* {
    yield link;
    await for (final l in _controller.stream) {
      yield l;
    }
  }
}
