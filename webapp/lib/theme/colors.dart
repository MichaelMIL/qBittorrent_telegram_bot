import 'package:material_ui/material_ui.dart';

// The palette is hand-picked rather than seeded: "ink" navy surfaces and a
// cornflower primary taken from the app logo, plus one warm accent (marigold,
// the tertiary role) for stars, freeleech and other highlights.
// test/theme_test.dart checks every text pair against WCAG AA.

/// Dark theme colours (the first-class theme: this is a media app).
const darkScheme = ColorScheme(
  brightness: Brightness.dark,
  primary: Color(0xFF9DB4FF),
  onPrimary: Color(0xFF0B1B54),
  primaryContainer: Color(0xFF2A3C8A),
  onPrimaryContainer: Color(0xFFDDE4FF),
  secondary: Color(0xFFB4C0DC),
  onSecondary: Color(0xFF1D2842),
  secondaryContainer: Color(0xFF2D3750),
  onSecondaryContainer: Color(0xFFD8E1F8),
  tertiary: Color(0xFFF5C26B),
  onTertiary: Color(0xFF402B00),
  tertiaryContainer: Color(0xFF5A4010),
  onTertiaryContainer: Color(0xFFFFE3B0),
  error: Color(0xFFFF9E98),
  onError: Color(0xFF5A0A0C),
  errorContainer: Color(0xFF5E1C1F),
  onErrorContainer: Color(0xFFFFDAD7),
  surface: Color(0xFF10131C),
  onSurface: Color(0xFFE6E9F2),
  onSurfaceVariant: Color(0xFFAAB2C5),
  surfaceDim: Color(0xFF0B0E15),
  surfaceBright: Color(0xFF333A4C),
  surfaceContainerLowest: Color(0xFF0A0D14),
  surfaceContainerLow: Color(0xFF161A25),
  surfaceContainer: Color(0xFF1B202D),
  surfaceContainerHigh: Color(0xFF242A39),
  surfaceContainerHighest: Color(0xFF2E3546),
  outline: Color(0xFF737C92),
  outlineVariant: Color(0xFF2F3647),
  inverseSurface: Color(0xFFE6E9F2),
  onInverseSurface: Color(0xFF1B202D),
  inversePrimary: Color(0xFF3248B8),
  surfaceTint: Colors.transparent,
);

/// Light theme colours.
const lightScheme = ColorScheme(
  brightness: Brightness.light,
  primary: Color(0xFF3248B8),
  onPrimary: Color(0xFFFFFFFF),
  primaryContainer: Color(0xFFDFE5FF),
  onPrimaryContainer: Color(0xFF0F1F66),
  secondary: Color(0xFF4D5A78),
  onSecondary: Color(0xFFFFFFFF),
  secondaryContainer: Color(0xFFDCE3F5),
  onSecondaryContainer: Color(0xFF1B2540),
  tertiary: Color(0xFF7E5600),
  onTertiary: Color(0xFFFFFFFF),
  tertiaryContainer: Color(0xFFFFE2AE),
  onTertiaryContainer: Color(0xFF2A1B00),
  error: Color(0xFFB3261E),
  onError: Color(0xFFFFFFFF),
  errorContainer: Color(0xFFFFDAD6),
  onErrorContainer: Color(0xFF6E0E0E),
  surface: Color(0xFFF7F8FC),
  onSurface: Color(0xFF171B26),
  onSurfaceVariant: Color(0xFF4B5468),
  surfaceDim: Color(0xFFD9DCE6),
  surfaceBright: Color(0xFFFFFFFF),
  surfaceContainerLowest: Color(0xFFFFFFFF),
  surfaceContainerLow: Color(0xFFF1F3F9),
  surfaceContainer: Color(0xFFEBEEF6),
  surfaceContainerHigh: Color(0xFFE4E8F2),
  surfaceContainerHighest: Color(0xFFDDE2EE),
  outline: Color(0xFF71798D),
  outlineVariant: Color(0xFFCDD3E0),
  inverseSurface: Color(0xFF242A39),
  onInverseSurface: Color(0xFFF1F3F9),
  inversePrimary: Color(0xFF9DB4FF),
  surfaceTint: Colors.transparent,
);

/// One semantic colour in three roles.
@immutable
class Tone {
  const Tone(this.color, this.container, this.onContainer);

  Tone.lerp(Tone a, Tone b, double t)
    : color = Color.lerp(a.color, b.color, t)!,
      container = Color.lerp(a.container, b.container, t)!,
      onContainer = Color.lerp(a.onContainer, b.onContainer, t)!;

  /// Text, icons and progress fills on any `surface*` colour.
  final Color color;

  /// Chip / banner background.
  final Color container;

  /// Text and icons on [container].
  final Color onContainer;
}

/// Semantic colours the [ColorScheme] has no role for: torrent states and
/// ok / warn / bad health. Read them with `context.appColors`:
///
/// ```dart
/// Icon(Icons.warning_amber, color: context.appColors.warn.color)
/// ```
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.downloading,
    required this.complete,
    required this.paused,
    required this.queued,
    required this.stalled,
    required this.error,
  });

  final Tone downloading;

  /// Seeding or finished.
  final Tone complete;

  /// Also the neutral tone for unknown values.
  final Tone paused;

  /// Queued, checking, allocating, moving.
  final Tone queued;
  final Tone stalled;
  final Tone error;

  Tone get ok => complete;
  Tone get warn => stalled;
  Tone get bad => error;
  Tone get neutral => paused;

  /// Every distinct tone by name (used by the contrast test).
  Map<String, Tone> get tones => {
    'downloading': downloading,
    'complete': complete,
    'paused': paused,
    'queued': queued,
    'stalled': stalled,
    'error': error,
  };

  static const dark = AppColors(
    downloading: Tone(
      Color(0xFF8FB8FF),
      Color(0xFF1B335F),
      Color(0xFFCFE0FF),
    ),
    complete: Tone(Color(0xFF6FD6A0), Color(0xFF123D2A), Color(0xFFB5F0CF)),
    paused: Tone(Color(0xFFAAB2C5), Color(0xFF2B3243), Color(0xFFD3D9E8)),
    queued: Tone(Color(0xFFC4AEFF), Color(0xFF392C66), Color(0xFFE4DAFF)),
    stalled: Tone(Color(0xFFF2BC66), Color(0xFF4A3510), Color(0xFFFFE0AE)),
    error: Tone(Color(0xFFFF9E98), Color(0xFF5E1C1F), Color(0xFFFFDAD7)),
  );

  static const light = AppColors(
    downloading: Tone(
      Color(0xFF1F57B8),
      Color(0xFFD9E6FF),
      Color(0xFF123A80),
    ),
    complete: Tone(Color(0xFF0F6B41), Color(0xFFCDF1DD), Color(0xFF0A4D2E)),
    paused: Tone(Color(0xFF4B5468), Color(0xFFE1E5EF), Color(0xFF3B4355)),
    queued: Tone(Color(0xFF6540B8), Color(0xFFEAE1FF), Color(0xFF47298C)),
    stalled: Tone(Color(0xFF855000), Color(0xFFFFE7BF), Color(0xFF5E3900)),
    error: Tone(Color(0xFFB3261E), Color(0xFFFFDAD6), Color(0xFF7D1510)),
  );

  @override
  AppColors copyWith({
    Tone? downloading,
    Tone? complete,
    Tone? paused,
    Tone? queued,
    Tone? stalled,
    Tone? error,
  }) => AppColors(
    downloading: downloading ?? this.downloading,
    complete: complete ?? this.complete,
    paused: paused ?? this.paused,
    queued: queued ?? this.queued,
    stalled: stalled ?? this.stalled,
    error: error ?? this.error,
  );

  @override
  AppColors lerp(AppColors? other, double t) => other == null
      ? this
      : AppColors(
          downloading: Tone.lerp(downloading, other.downloading, t),
          complete: Tone.lerp(complete, other.complete, t),
          paused: Tone.lerp(paused, other.paused, t),
          queued: Tone.lerp(queued, other.queued, t),
          stalled: Tone.lerp(stalled, other.stalled, t),
          error: Tone.lerp(error, other.error, t),
        );
}

/// Shorthand: `context.appColors.ok.color`.
extension AppColorsX on BuildContext {
  AppColors get appColors {
    final theme = Theme.of(this);
    return theme.extension<AppColors>() ??
        (theme.brightness == Brightness.dark
            ? AppColors.dark
            : AppColors.light);
  }
}
