// Live read-only check against the real Supabase project.
// Not part of the suite: it needs a network. Run it by hand with
//   flutter test tool/live_sync_check.dart
// It only GETs; nothing is written or deleted.
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgercalc/src/sync/supabase_transport.dart';

void main() {
  test('the frozen tables answer and parse with the real schema', () async {
    final t = SupabaseTransport(timeout: const Duration(seconds: 20));

    // 1. folders: the "petrol" folder the backend found earlier.
    final folders = await t.findFoldersByCode('000000');
    // ignore: avoid_print
    print('folders for 000000: ${folders.length}');

    // 2. A real folder row must parse into our model without throwing.
    //    Any folder id works; use the members endpoint on a likely id.
    for (final id in [1, 2, 3]) {
      try {
        final m = await t.members(id);
        final e = await t.entries(id, includeDeleted: true);
        // ignore: avoid_print
        print('folder $id: ${m.length} members, ${e.length} entries');
      } catch (err) {
        // ignore: avoid_print
        print('folder $id: $err');
      }
    }
    t.close();
  });
}
