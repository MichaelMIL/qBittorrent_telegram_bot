/// Spacing scale (logical pixels). Use these instead of magic numbers:
/// `const EdgeInsets.all(Space.lg)`, `const SizedBox(height: Space.sm)`.
abstract final class Space {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;

  /// Bottom padding for a scroll view under a floating action button.
  static const double fabClearance = 88;
}

/// Corner radii: `BorderRadius.circular(Radii.md)`.
abstract final class Radii {
  /// Chips, badges, poster marks.
  static const double sm = 8;

  /// Cards, inputs, buttons, posters, menus.
  static const double md = 12;

  /// Dialogs, bottom sheets.
  static const double lg = 20;

  /// Progress bars and other fully rounded shapes.
  static const double pill = 999;
}

/// Animation durations. For anything longer than a fade, check
/// `MediaQuery.disableAnimationsOf(context)` and use [Duration.zero].
abstract final class Motion {
  static const Duration fast = Duration(milliseconds: 150);
  static const Duration medium = Duration(milliseconds: 300);

  /// Progress bars gliding between two polls.
  static const Duration progress = Duration(milliseconds: 600);
}

/// Window width classes: compact < [compact] <= medium < [medium] <= expanded.
abstract final class Breakpoints {
  /// Below this: phones, bottom navigation bar. From here on the shell shows a
  /// navigation rail (labels beside the icons from [expanded]).
  static const double compact = 600;

  /// Room for wide content such as two columns of cards.
  static const double medium = 840;

  /// Room for two panes / extra columns.
  static const double expanded = 1200;
}
