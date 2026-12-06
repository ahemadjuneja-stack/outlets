import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:outlet/data/update_service.dart';

/// The ETag commit protocol: an ETag from a 200 GitHub response is HELD
/// in memory and may only be saved once the update was actually acted
/// on (prompt shown / nothing to show at all). Saving it right after the
/// fetch - what the old code did - silently hid updates: if the prompt
/// was then skipped (open cart, dead context, ...), every later check
/// answered 304 "nothing changed" and the update was never shown.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    UpdateService.beginEtagCheck(); // clean slate for every test
  });

  test('a fetched ETag is NOT saved before the prompt was shown', () async {
    UpdateService.holdEtag('W/"release-3001"'); // what a 200 response does
    final prefs = await SharedPreferences.getInstance();
    // The old code saved it right here - the update could then be
    // permanently hidden behind a 304 if the prompt never showed.
    expect(prefs.getString('ota_github_etag_v2'), isNull);
  });

  test('committing after the prompt was shown saves the ETag', () async {
    UpdateService.holdEtag('W/"release-3001"');
    await UpdateService.commitPendingEtag(); // called from _openGate
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('ota_github_etag_v2'), 'W/"release-3001"');
  });

  test('a fresh check discards a held-but-uncommitted stale ETag', () async {
    UpdateService.holdEtag('W/"old"');
    UpdateService.beginEtagCheck(); // the next check starts (old fetch is over)
    await UpdateService.commitPendingEtag(); // nothing may be committed
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('ota_github_etag_v2'), isNull);
  });

  test('committing with nothing held is a safe no-op', () async {
    await UpdateService.commitPendingEtag();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('ota_github_etag_v2'), isNull);
  });
}
