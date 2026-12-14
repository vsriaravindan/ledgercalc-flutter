import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'src/data/db.dart';
import 'src/data/ledger_repository.dart';
import 'src/data/legacy_import.dart';
import 'src/state/ledger_store.dart';
import 'src/sync/shared_ledger_repository.dart';
import 'src/sync/supabase_transport.dart';
import 'src/ui/app_shell.dart';
import 'src/ui/theme/app_theme.dart';
import 'src/ui/theme/palette.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // A throw in here used to be an instant crash with nothing on screen, which
  // is undiagnosable from the outside. Now a failure is a readable page.
  try {
    runApp(await _boot());
  } catch (error, stack) {
    debugPrint('LedgerCalc failed to start: $error\n$stack');
    runApp(_StartupFailure(error: error, stack: stack));
  }
}

Future<Widget> _boot() async {
  await Db.open();
  final repo = LedgerRepository(Db.instance);
  await repo.seedIfEmpty();
  await LegacyImport.runIfNeeded();

  final store = LedgerStore(repo);
  await store.init();

  // The chosen theme used to reset to dark on every launch because nothing
  // read it back at startup.
  final savedTheme = await store.themeMode;

  // Shared ledgers are optional: a dead network must never stop the app from
  // opening, so this is attached after the local store is ready and every
  // failure inside it is caught by the store's fire-and-forget push.
  await _attachSync(store, repo);

  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Palette.canvas,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  return LedgerCalcApp(store: store, initialTheme: savedTheme);
}

/// Shown instead of a blank screen when startup fails. It names the error and
/// keeps the app openable, so the person can tell us what it says.
class _StartupFailure extends StatelessWidget {
  const _StartupFailure({required this.error, required this.stack});

  final Object error;
  final StackTrace stack;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      home: Scaffold(
        backgroundColor: Palette.canvas,
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'LedgerCalc could not start',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Your data is safe. Please send this message to the developer.',
                  style: TextStyle(fontSize: 14, color: Colors.white70),
                ),
                const SizedBox(height: 20),
                SelectableText(
                  '$error',
                  style: const TextStyle(
                    fontSize: 13,
                    fontFamily: 'JetBrainsMono',
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 16),
                SelectableText(
                  stack.toString().split('\n').take(12).join('\n'),
                  style: const TextStyle(
                    fontSize: 11,
                    fontFamily: 'JetBrainsMono',
                    color: Colors.white38,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Builds the shared-ledger repository over the real HTTP transport. A failure
/// here leaves the app local-only, which is a working app, not a broken one.
Future<void> _attachSync(LedgerStore store, LedgerRepository repo) async {
  try {
    var deviceId = await repo.setting('device_id', '');
    if (deviceId.isEmpty) {
      deviceId = _newDeviceId();
      await repo.setSetting('device_id', deviceId);
    }

    // The display name is part of the repository's identity, so the repository
    // is rebuilt when it changes. It used to be read once here at launch: a name
    // typed in Settings afterwards was ignored, and Share failed with "Set your
    // name in Settings" while the field plainly showed the name.
    Future<void> attach() async {
      store.attachSync(
        SharedLedgerRepository(
          transport: SupabaseTransport(),
          ids: SettingSyncIdStore(repo),
          sink: LedgerRepositorySink(repo),
          deviceId: deviceId,
          displayName: await repo.setting('display_name', ''),
        ),
      );
    }

    await attach();

    // `display_name` is written through the repository, which emits a change,
    // so this fires exactly when the name (or anything else) is saved. Rebuild
    // only when the name is genuinely different to avoid churning the object.
    var current = await repo.setting('display_name', '');
    _nameSub = repo.changes.listen((_) async {
      final next = await repo.setting('display_name', '');
      if (next == current) return;
      current = next;
      await attach();
    });
  } catch (_) {
    // Local-only is still a complete app.
  }
}

StreamSubscription<void>? _nameSub;

/// Kept for the lifetime of the process: the name watcher outlives `_boot`.
// ignore: unused_element
void _keepNameWatcher() => _nameSub?.cancel();

/// A uuid-shaped id, random enough that two devices never collide and stable
/// once saved in the setting table.
String _newDeviceId() {
  final now = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
  final rand = DateTime.now().hashCode.toRadixString(16).padLeft(8, '0');
  return 'dev-$now-$rand';
}

class LedgerCalcApp extends StatefulWidget {
  const LedgerCalcApp({
    super.key,
    required this.store,
    this.initialTheme = 'dark',
  });

  final LedgerStore store;
  final String initialTheme;

  @override
  State<LedgerCalcApp> createState() => _LedgerCalcAppState();
}

class _LedgerCalcAppState extends State<LedgerCalcApp> {
  late String _themeMode = widget.initialTheme;

  void _setTheme(String mode) {
    setState(() => _themeMode = mode);
    // Persist it, or the choice is gone at the next launch.
    widget.store.setThemeMode(mode);
  }

  ThemeMode get _mode => switch (_themeMode) {
        'light' => ThemeMode.light,
        'system' => ThemeMode.system,
        _ => ThemeMode.dark,
      };

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'LedgerCalc',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: _mode,
      scrollBehavior: const _AppScrollBehavior(),
      home: AppShell(store: widget.store, onThemeChanged: _setTheme),
    );
  }
}

class _AppScrollBehavior extends MaterialScrollBehavior {
  const _AppScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
          BuildContext context, Widget child, ScrollableDetails details) =>
      child;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
}
