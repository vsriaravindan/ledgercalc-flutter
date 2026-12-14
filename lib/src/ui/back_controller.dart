/// The Android back button, owned in one place.
///
/// The shell asks the visible screen to give up its own state one step at a
/// time before it does anything itself. The ledger screen is the only one with
/// transient state worth stepping out of (a selection, then a search), so it
/// registers a handler here instead of the shell reaching into its State
/// object or the screen importing the shell back.
class BackController {
  /// Returns true when the screen used the press (it closed its selection or
  /// cleared its search) and the shell must stop unwinding.
  bool Function()? onScreen;

  /// Gives the press to the screen. False when the screen has nothing to close,
  /// which is the shell's cue to keep going.
  bool handleFromScreen() => onScreen?.call() ?? false;

  void clear() => onScreen = null;
}
