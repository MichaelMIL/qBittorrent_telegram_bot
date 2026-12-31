import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/theme/colors.dart';
import 'package:qbit_web/theme/tokens.dart';

export 'package:qbit_web/theme/colors.dart';
export 'package:qbit_web/theme/tokens.dart';

/// Bundled text font (Latin + Hebrew, variable weight). Its digits all have
/// the same width, so speeds and percentages do not jitter.
const appFontFamily = 'Heebo';

/// Bundled arrows / ∞ / ✓, which Heebo lacks. Without this the engine would
/// download a fallback font from fonts.gstatic.com.
const appSymbolsFamily = 'AppSymbols';

/// The app's Material 3 themes, following the system brightness.
abstract final class AppTheme {
  static final ThemeData light = _build(lightScheme, AppColors.light);
  static final ThemeData dark = _build(darkScheme, AppColors.dark);
}

/// Style for a destructive [FilledButton]: `style: dangerButtonStyle(context)`.
ButtonStyle dangerButtonStyle(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  return FilledButton.styleFrom(
    backgroundColor: scheme.error,
    foregroundColor: scheme.onError,
  );
}

/// Keeps live numbers from jittering whatever font ends up drawing them.
extension TabularFigures on TextStyle {
  /// `Text(fmtSpeed(v), style: theme.textTheme.bodySmall?.tabular)`
  TextStyle get tabular => copyWith(
    fontFeatures: [...?fontFeatures, const FontFeature.tabularFigures()],
  );
}

TextStyle _type(double size, double line, FontWeight weight) => TextStyle(
  fontSize: size,
  height: line / size,
  fontWeight: weight,
  letterSpacing: 0,
);

final _textTheme = TextTheme(
  displayLarge: _type(48, 56, FontWeight.w600),
  displayMedium: _type(40, 48, FontWeight.w600),
  displaySmall: _type(32, 40, FontWeight.w600),
  headlineLarge: _type(28, 36, FontWeight.w600),
  headlineMedium: _type(24, 32, FontWeight.w600),
  headlineSmall: _type(22, 28, FontWeight.w600),
  titleLarge: _type(20, 26, FontWeight.w600),
  titleMedium: _type(16, 22, FontWeight.w600),
  titleSmall: _type(14, 20, FontWeight.w600),
  bodyLarge: _type(15, 21, FontWeight.w400),
  bodyMedium: _type(14, 20, FontWeight.w400),
  bodySmall: _type(12.5, 17, FontWeight.w400),
  labelLarge: _type(14, 20, FontWeight.w600),
  labelMedium: _type(12, 16, FontWeight.w500),
  labelSmall: _type(11, 14, FontWeight.w500),
);

ThemeData _build(ColorScheme scheme, AppColors colors) {
  final dark = scheme.brightness == Brightness.dark;
  final base = ThemeData(
    colorScheme: scheme,
    fontFamily: appFontFamily,
    fontFamilyFallback: const [appSymbolsFamily],
    textTheme: _textTheme,
    scaffoldBackgroundColor: scheme.surface,
    extensions: [colors],
  );
  // Component text styles replace (not merge with) the defaults, so they are
  // derived from the resolved text theme, which carries font and colour.
  final text = base.textTheme;
  final muted = scheme.onSurfaceVariant;

  final smShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(Radii.sm),
  );
  final mdShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(Radii.md),
  );
  final overlay = dark
      ? scheme.surfaceContainerHigh
      : scheme.surfaceContainerLowest;
  // Near-white toasts are glaring on a dark page, so dark lifts the surface.
  final toast = dark ? scheme.surfaceContainerHighest : scheme.inverseSurface;
  final onToast = dark ? scheme.onSurface : scheme.onInverseSurface;

  // Where the keyboard is: an outline on controls, a fill on rows (see
  // FocusRing for the outline of the rows that have one).
  final focusSide = BorderSide(color: scheme.primary, width: 2);
  BorderSide? focusRing(Set<WidgetState> states) =>
      states.contains(WidgetState.focused) ? focusSide : null;

  final buttonStyle = ButtonStyle(
    side: WidgetStateBorderSide.resolveWith(focusRing),
    shape: WidgetStatePropertyAll(mdShape),
    textStyle: WidgetStatePropertyAll(text.labelLarge),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: Space.lg),
    ),
  );
  OutlineInputBorder inputBorder(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(Radii.md),
        borderSide: BorderSide(color: color, width: width),
      );
  TextStyle? navLabel(Set<WidgetState> states) => text.labelMedium?.copyWith(
    color: states.contains(WidgetState.selected) ? scheme.onSurface : muted,
    fontWeight: states.contains(WidgetState.selected)
        ? FontWeight.w600
        : FontWeight.w500,
  );
  IconThemeData navIcon(Set<WidgetState> states) => IconThemeData(
    size: 24,
    color: states.contains(WidgetState.selected)
        ? scheme.onPrimaryContainer
        : muted,
  );

  return base.copyWith(
    focusColor: scheme.primary.withValues(alpha: dark ? 0.24 : 0.2),
    appBarTheme: AppBarThemeData(
      backgroundColor: WidgetStateColor.resolveWith(
        (states) => states.contains(WidgetState.scrolledUnder)
            ? scheme.surfaceContainer
            : scheme.surface,
      ),
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: text.titleLarge,
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 68,
      backgroundColor: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      indicatorColor: scheme.primaryContainer,
      labelTextStyle: WidgetStateProperty.resolveWith(navLabel),
      iconTheme: WidgetStateProperty.resolveWith(navIcon),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      indicatorColor: scheme.primaryContainer,
      selectedLabelTextStyle: navLabel({WidgetState.selected}),
      unselectedLabelTextStyle: navLabel({}),
      selectedIconTheme: navIcon({WidgetState.selected}),
      unselectedIconTheme: navIcon({}),
    ),
    cardTheme: CardThemeData(
      color: dark ? scheme.surfaceContainerLow : scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: mdShape.copyWith(side: BorderSide(color: scheme.outlineVariant)),
    ),
    listTileTheme: ListTileThemeData(
      contentPadding: const EdgeInsets.symmetric(horizontal: Space.lg),
      titleTextStyle: text.bodyLarge?.copyWith(fontWeight: FontWeight.w500),
      subtitleTextStyle: text.bodySmall?.copyWith(color: muted),
      leadingAndTrailingTextStyle: text.labelMedium?.copyWith(color: muted),
      iconColor: muted,
      selectedColor: scheme.primary,
    ),
    chipTheme: ChipThemeData(
      color: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? scheme.primaryContainer
            : scheme.surfaceContainerLow,
      ),
      side: WidgetStateBorderSide.resolveWith(
        // the fill alone is hard to tell from the page
        (states) =>
            focusRing(states) ??
            (states.contains(WidgetState.selected)
                ? BorderSide(color: scheme.primary, width: 1.5)
                : BorderSide(color: scheme.outlineVariant)),
      ),
      shape: smShape,
      labelStyle: text.labelLarge?.copyWith(
        fontWeight: FontWeight.w500,
        color: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.onPrimaryContainer
              : scheme.onSurface,
        ),
      ),
      checkmarkColor: scheme.onPrimaryContainer,
      deleteIconColor: muted,
      iconTheme: IconThemeData(color: muted, size: 18),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: buttonStyle.copyWith(
        // the primary colour would vanish on the button's own fill
        side: WidgetStateBorderSide.resolveWith(
          (states) => states.contains(WidgetState.focused)
              ? BorderSide(color: scheme.onSurface, width: 2)
              : null,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: buttonStyle.copyWith(
        side: WidgetStateProperty.resolveWith(
          (states) =>
              focusRing(states) ??
              BorderSide(
                color: states.contains(WidgetState.disabled)
                    ? scheme.outlineVariant
                    : scheme.outline,
              ),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: buttonStyle.copyWith(
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: Space.md),
        ),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(mdShape),
        side: WidgetStateBorderSide.resolveWith(focusRing),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(mdShape),
        textStyle: WidgetStatePropertyAll(text.labelLarge),
        // segments share one outline, so the choice shows in a strong fill
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) &&
                  !states.contains(WidgetState.disabled)
              ? scheme.primary
              : null,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? null
              : states.contains(WidgetState.selected)
              ? scheme.onPrimary
              : scheme.onSurface,
        ),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.lg),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: dark
          ? scheme.surfaceContainerLow
          : scheme.surfaceContainerLowest,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: Space.md,
        vertical: 14,
      ),
      border: inputBorder(scheme.outline),
      enabledBorder: inputBorder(scheme.outline),
      disabledBorder: inputBorder(scheme.outlineVariant),
      focusedBorder: inputBorder(scheme.primary, 2),
      errorBorder: inputBorder(scheme.error),
      focusedErrorBorder: inputBorder(scheme.error, 2),
      hintStyle: text.bodyLarge?.copyWith(color: muted),
      prefixIconColor: muted,
      suffixIconColor: muted,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: overlay,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.lg),
      ),
      titleTextStyle: text.titleLarge,
      contentTextStyle: text.bodyMedium,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: overlay,
      modalBackgroundColor: overlay,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: scheme.outline,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.lg)),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: overlay,
      surfaceTintColor: Colors.transparent,
      shape: mdShape.copyWith(side: BorderSide(color: scheme.outlineVariant)),
      labelTextStyle: WidgetStatePropertyAll(text.bodyLarge),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: toast,
      contentTextStyle: text.bodyMedium?.copyWith(color: onToast),
      actionTextColor: dark ? scheme.primary : scheme.inversePrimary,
      closeIconColor: onToast,
      shape: mdShape,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.surfaceContainerHighest,
      linearMinHeight: 6,
      borderRadius: BorderRadius.circular(Radii.pill),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      space: 1,
      thickness: 1,
    ),
    switchTheme: SwitchThemeData(
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Colors.transparent
            : scheme.outline,
      ),
    ),
    tabBarTheme: TabBarThemeData(
      labelStyle: text.labelLarge,
      unselectedLabelStyle: text.labelLarge?.copyWith(
        fontWeight: FontWeight.w500,
      ),
      labelColor: scheme.primary,
      unselectedLabelColor: muted,
      indicatorColor: scheme.primary,
      dividerColor: scheme.outlineVariant,
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 500),
      decoration: BoxDecoration(
        color: toast,
        borderRadius: BorderRadius.circular(Radii.sm),
      ),
      textStyle: text.labelMedium?.copyWith(color: onToast),
    ),
    scrollbarTheme: ScrollbarThemeData(
      radius: const Radius.circular(Radii.pill),
      thickness: const WidgetStatePropertyAll(8),
      crossAxisMargin: 2,
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => muted.withValues(
          alpha:
              states.contains(WidgetState.hovered) ||
                  states.contains(WidgetState.dragged)
              ? 0.7
              : 0.4,
        ),
      ),
    ),
  );
}
