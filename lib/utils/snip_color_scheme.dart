import 'package:material_ui/material_ui.dart';

import 'snip_theme.dart';

/// Builds the root [ColorScheme] entirely from [t]'s tokens, filling every
/// M3 colour role explicitly rather than deriving one from a seed colour.
///
/// `ColorScheme.fromSeed` cannot be used here: its `SchemeTonalSpot`
/// algorithm hardcodes non-zero chroma for `secondary` (16), `tertiary`
/// (24), and every `*Container`/`outline`/`surfaceContainer*` role
/// *regardless of the seed colour's own chroma* — so even a perfectly
/// neutral seed like [SnipTheme.ink] leaks colour into roles this app never
/// reads directly, but that stock Material widgets do: an `AlertDialog`'s
/// icon defaults to `colorScheme.secondary`, its background to
/// `surfaceContainerHigh`, a `PopupMenuButton`'s highlight to `secondary`,
/// and so on. `copyWith`-ing a handful of roles after `fromSeed` is
/// whack-a-mole against a ~30-role scheme; constructing every role
/// explicitly removes the entire class of leak instead.
///
/// Only [SnipTheme.danger]/[SnipTheme.onDanger] are allowed to carry
/// chroma here — the one sanctioned exception, same as everywhere else in
/// this design language. `test/main_screen_color_scheme_test.dart` asserts
/// every other role stays neutral.
///
/// A top-level function (not a method on `_MainScreenState`) so it is
/// importable and unit-testable without pumping `MainScreen` — which
/// cannot be widget-tested (it builds an `EditorCanvas`, which emits
/// `Image.file`, which hangs `flutter_tester`).
ColorScheme snipColorScheme(SnipTheme t) {
  final brightness = t.isDark ? Brightness.dark : Brightness.light;
  return ColorScheme(
    brightness: brightness,
    primary: t.ink,
    onPrimary: t.onActive,
    primaryContainer: t.activeFill,
    onPrimaryContainer: t.onActive,
    primaryFixed: t.activeFill,
    primaryFixedDim: t.activeFill,
    onPrimaryFixed: t.onActive,
    onPrimaryFixedVariant: t.onActive,
    secondary: t.inkMuted,
    onSecondary: t.surfaceRaised,
    secondaryContainer: t.surfaceRaised,
    onSecondaryContainer: t.ink,
    secondaryFixed: t.surfaceRaised,
    secondaryFixedDim: t.surface,
    onSecondaryFixed: t.ink,
    onSecondaryFixedVariant: t.ink,
    tertiary: t.inkMuted,
    onTertiary: t.surfaceRaised,
    tertiaryContainer: t.surfaceRaised,
    onTertiaryContainer: t.ink,
    tertiaryFixed: t.surfaceRaised,
    tertiaryFixedDim: t.surface,
    onTertiaryFixed: t.ink,
    onTertiaryFixedVariant: t.ink,
    error: t.danger,
    onError: t.onDanger,
    errorContainer: t.danger,
    onErrorContainer: t.onDanger,
    surface: t.surface,
    onSurface: t.ink,
    surfaceDim: t.canvas,
    surfaceBright: t.surfaceRaised,
    surfaceContainerLowest: t.canvas,
    surfaceContainerLow: t.surface,
    surfaceContainer: t.surface,
    surfaceContainerHigh: t.surfaceRaised,
    surfaceContainerHighest: t.surfaceRaised,
    onSurfaceVariant: t.inkMuted,
    outline: t.border,
    outlineVariant: t.border,
    // Deliberately not per-mode: see SnipTheme.scrim's own doc comment.
    shadow: SnipTheme.scrim,
    scrim: SnipTheme.scrim,
    inverseSurface: t.activeFill,
    onInverseSurface: t.onActive,
    inversePrimary: t.onActive,
    // Killed rather than mapped: M3's default elevation overlay tints raised
    // surfaces with `surfaceTint` (normally `primary`), which would wash
    // higher-elevation panels with a visible grey overlay — exactly the kind
    // of unearned visual weight the hairline/flat skeleton language avoids.
    surfaceTint: Colors.transparent,
  );
}
