import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/theme.dart';

/// WCAG 2 contrast ratio.
double contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return la > lb ? (la + 0.05) / (lb + 0.05) : (lb + 0.05) / (la + 0.05);
}

void main() {
  for (final theme in [AppTheme.dark, AppTheme.light]) {
    final s = theme.colorScheme;
    final surfaces = {
      'surface': s.surface,
      'lowest': s.surfaceContainerLowest,
      'low': s.surfaceContainerLow,
      'container': s.surfaceContainer,
      'high': s.surfaceContainerHigh,
      'highest': s.surfaceContainerHighest,
    };

    group(theme.brightness.name, () {
      void aa(String what, Color fg, Color bg, [double min = 4.5]) => expect(
        contrast(fg, bg),
        greaterThanOrEqualTo(min),
        reason: '$what is ${contrast(fg, bg).toStringAsFixed(2)}:1',
      );

      test('semantic tones meet AA', () {
        final tones = theme.extension<AppColors>()!.tones;
        expect(tones, hasLength(6));
        tones.forEach((name, tone) {
          aa('$name onContainer', tone.onContainer, tone.container);
          surfaces.forEach(
            (where, bg) => aa('$name on $where', tone.color, bg),
          );
        });
      });

      test('scheme text pairs meet AA', () {
        aa('primary', s.onPrimary, s.primary);
        aa('primaryContainer', s.onPrimaryContainer, s.primaryContainer);
        aa('secondary', s.onSecondary, s.secondary);
        aa('secondaryContainer', s.onSecondaryContainer, s.secondaryContainer);
        aa('tertiary', s.onTertiary, s.tertiary);
        aa('tertiaryContainer', s.onTertiaryContainer, s.tertiaryContainer);
        aa('error', s.onError, s.error);
        aa('errorContainer', s.onErrorContainer, s.errorContainer);
        aa('inverseSurface', s.onInverseSurface, s.inverseSurface);
        surfaces.forEach((where, bg) {
          aa('onSurface on $where', s.onSurface, bg);
          aa('onSurfaceVariant on $where', s.onSurfaceVariant, bg);
          aa('primary on $where', s.primary, bg);
          aa('tertiary on $where', s.tertiary, bg);
          aa('error on $where', s.error, bg);
        });
        // control borders are not text: 3:1
        aa('outline', s.outline, s.surface, 3);
      });

      test('uses the bundled fonts', () {
        final style = theme.textTheme.bodyMedium!;
        expect(style.fontFamily, appFontFamily);
        expect(style.fontFamilyFallback, contains(appSymbolsFamily));
        expect(theme.appBarTheme.titleTextStyle!.fontFamily, appFontFamily);
      });
    });
  }
}
