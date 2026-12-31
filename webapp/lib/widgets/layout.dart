import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/theme/tokens.dart';

/// Window width class, see [Breakpoints].
enum WindowSize { compact, medium, expanded }

extension WindowSizeX on BuildContext {
  /// `if (context.windowSize == WindowSize.expanded) …`
  WindowSize get windowSize {
    final width = MediaQuery.sizeOf(this).width;
    if (width < Breakpoints.compact) return WindowSize.compact;
    if (width < Breakpoints.medium) return WindowSize.medium;
    return WindowSize.expanded;
  }
}

/// [padding] widened so content [maxWidth] wide sits centred in [available].
EdgeInsets contentInsets(
  double available, {
  double maxWidth = 900,
  EdgeInsets padding = EdgeInsets.zero,
}) {
  final side = math.max<double>(0, (available - maxWidth) / 2);
  return padding + EdgeInsets.symmetric(horizontal: side);
}

/// Caps content width INSIDE a scroll view: the scroll view itself spans the
/// whole pane, so the mouse wheel works over the side margins and the
/// scrollbar sits at the window edge. Hand the computed padding to the scroll
/// view.
///
/// ```dart
/// RefreshIndicator(
///   onRefresh: _load,
///   child: ContentWidth(
///     padding: const EdgeInsets.only(bottom: Space.fabClearance),
///     builder: (context, padding) => ListView.builder(
///       padding: padding,
///       …
///     ),
///   ),
/// )
/// ```
class ContentWidth extends StatelessWidget {
  const ContentWidth({
    required this.builder,
    super.key,
    this.maxWidth = 900,
    this.padding = EdgeInsets.zero,
  });
  final Widget Function(BuildContext context, EdgeInsets padding) builder;
  final double maxWidth;

  /// Padding the content needs anyway, included in what [builder] receives.
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => builder(
      context,
      contentInsets(box.maxWidth, maxWidth: maxWidth, padding: padding),
    ),
  );
}

/// [ContentWidth] for a single sliver of a [CustomScrollView]. A narrow text
/// sliver and a full-width grid can then share one scroll view.
///
/// ```dart
/// SliverContentWidth(sliver: SliverList.list(children: […]))
/// ```
class SliverContentWidth extends StatelessWidget {
  const SliverContentWidth({
    required this.sliver,
    super.key,
    this.maxWidth = 900,
    this.padding = EdgeInsets.zero,
  });
  final Widget sliver;
  final double maxWidth;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, constraints) => SliverPadding(
      padding: contentInsets(
        constraints.crossAxisExtent,
        maxWidth: maxWidth,
        padding: padding,
      ),
      sliver: sliver,
    ),
  );
}

/// Poster grid metrics shared by the real grid and its skeleton, so content
/// does not shift when it replaces the placeholder.
const posterGridDelegate = SliverGridDelegateWithMaxCrossAxisExtent(
  maxCrossAxisExtent: 190,
  mainAxisExtent: 320,
  crossAxisSpacing: Space.md,
  mainAxisSpacing: Space.md,
);

/// Caps the width of content that does NOT scroll (a form, a single card).
///
/// Never wrap a scroll view in this: the wheel then does nothing over the
/// side margins and the scrollbar ends up mid-page. Use [ContentWidth].
class Constrained extends StatelessWidget {
  const Constrained({required this.child, super.key, this.maxWidth = 900});
  final Widget child;
  final double maxWidth;
  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: child,
    ),
  );
}
