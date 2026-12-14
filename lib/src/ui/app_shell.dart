import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../state/ledger_store.dart';
import 'back_controller.dart';
import 'components/app_background.dart';
import 'components/glass.dart';
import 'screens/calc_screen.dart';
import 'screens/insights_screen.dart';
import 'screens/ledger_screen.dart';
import 'screens/settings_screen.dart';
import 'theme/palette.dart';

/// Four destinations, one floating dock. No Material NavigationBar.
class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.store, required this.onThemeChanged});

  final LedgerStore store;
  final ValueChanged<String> onThemeChanged;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;
  double _scroll = 0;

  final _back = BackController();

  /// Set by the first back press on the home tab. A second press within
  /// [_exitWindow] actually closes the app.
  DateTime? _lastBackAt;
  static const _exitWindow = Duration(seconds: 2);

  static const _tabs = [
    (icon: Icons.space_dashboard_rounded, label: 'Ledger'),
    (icon: Icons.calculate_rounded, label: 'Calc'),
    (icon: Icons.insights_rounded, label: 'Insights'),
    // A round gear, not the horizontal sliders: the sliders read as three
    // stacked lines next to the other glyphs and did not look like Settings.
    (icon: Icons.settings_rounded, label: 'Settings'),
  ];

  /// One press never closes the app. It unwinds what is open first — a
  /// selection, then a search, then filters — and only at the root does a
  /// deliberate second press within two seconds exit.
  void _onBackPressed() {
    if (_back.handleFromScreen()) {
      _lastBackAt = null;
      return;
    }

    // On another tab, back goes home rather than out of the app.
    if (_index != 0) {
      setState(() => _index = 0);
      _lastBackAt = null;
      return;
    }

    // A filter or month choice that is not the default is the next thing to
    // undo, so back does not look like it did nothing.
    final store = widget.store;
    if (!store.filter.isEmpty) {
      store.setFilter(const EntryFilter());
      return;
    }

    final now = DateTime.now();
    if (_lastBackAt != null && now.difference(_lastBackAt!) < _exitWindow) {
      _lastBackAt = null;
      SystemNavigator.pop();
      return;
    }
    _lastBackAt = now;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          duration: _exitWindow,
          content: Text('Press back again to close LedgerCalc'),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return PopScope(
      // The app never pops on the first press: either the current screen used
      // it, or the shell moved somewhere sensible.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _onBackPressed();
      },
      child: Scaffold(
        extendBody: true,
        body: AppBackground(
          scroll: _scroll,
          child: SafeArea(
            bottom: false,
            child: NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (n.depth == 0) _scroll = n.metrics.pixels;
                return false;
              },
              // A phone layout stretched across a tablet looks broken: long
              // measure, full-bleed cards, a dock wider than a hand. Cap the
              // column and centre it, and the layout holds at any width.
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: IndexedStack(
                    index: _index,
                    children: [
                      LedgerScreen(
                        store: store,
                        backController: _back,
                        onOpenCalc: () => setState(() => _index = 1),
                      ),
                      CalcScreen(store: store),
                      InsightsScreen(store: store),
                      SettingsScreen(store: store, onThemeChanged: widget.onThemeChanged),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        // The dock used to float in the middle of the screen. A Scaffold measures
        // bottomNavigationBar with a loose, full-height box, so the `Center` here
        // filled that whole box and painted the 62px dock in the middle of the
        // column — straight over the calculator's 4/5/6 keys on a phone. Height is
        // now pinned to what the dock actually draws; the width still centres.
        bottomNavigationBar: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Align(
            alignment: Alignment.bottomCenter,
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 588),
              child: _Dock(index: _index, tabs: _tabs, onSelect: (i) => setState(() => _index = i)),
            ),
          ),
        ),
        floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      ),
    );
  }
}

class _Dock extends StatelessWidget {
  const _Dock({required this.index, required this.tabs, required this.onSelect});

  final int index;
  final List<({IconData icon, String label})> tabs;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Glass(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      radius: 22,
      tint: dark ? const Color(0xE60C0F18) : Colors.white,
      child: Row(
        children: [
          for (var i = 0; i < tabs.length; i++)
            Expanded(
              child: Semantics(
                selected: i == index,
                button: true,
                label: tabs[i].label,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSelect(i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOut,
                    height: 50,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      gradient: i == index
                          ? LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                Palette.violet.withValues(alpha: 0.26),
                                Palette.cyan.withValues(alpha: 0.14),
                              ],
                            )
                          : null,
                      border: Border.all(
                        color: i == index
                            ? Palette.violet.withValues(alpha: 0.42)
                            : Colors.transparent,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          tabs[i].icon,
                          size: 19,
                          color: i == index
                              ? (dark ? Palette.ink : Palette.violetDeep)
                              : (dark ? Palette.inkFaint : const Color(0xFF8A93A6)),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          tabs[i].label,
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 9.5,
                            letterSpacing: 0.2,
                            fontWeight: i == index ? FontWeight.w600 : FontWeight.w500,
                            color: i == index
                                ? (dark ? Palette.ink : Palette.violetDeep)
                                : (dark ? Palette.inkFaint : const Color(0xFF8A93A6)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
