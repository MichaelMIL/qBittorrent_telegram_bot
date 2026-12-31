import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/theme/tokens.dart';

export 'package:qbit_web/widgets/focus_ring.dart';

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

/// An [AppBar] whose title, actions and [bottom] line up with a centred column
/// of content [maxWidth] wide, instead of sitting at the edges of a wide
/// window. Use the same [maxWidth] as the [ContentWidth] below it.
///
/// ```dart
/// Scaffold(
///   appBar: ContentAppBar(maxWidth: 760, title: const Text('Settings')),
///   body: ContentWidth(maxWidth: 760, …),
/// )
/// ```
class ContentAppBar extends StatelessWidget implements PreferredSizeWidget {
  const ContentAppBar({
    required this.title,
    super.key,
    this.actions = const [],
    this.bottom,
    this.maxWidth = 900,
    this.toolbarHeight,
  });
  final Widget title;
  final List<Widget> actions;
  final PreferredSizeWidget? bottom;
  final double maxWidth;
  final double? toolbarHeight;

  @override
  Size get preferredSize =>
      AppBar(toolbarHeight: toolbarHeight, bottom: bottom).preferredSize;

  @override
  Widget build(BuildContext context) {
    final back = ModalRoute.of(context)?.impliesAppBarDismissal ?? false;
    return LayoutBuilder(
      builder: (context, box) {
        final side = contentInsets(box.maxWidth, maxWidth: maxWidth).left;
        // the back arrow hangs in the margin where there is one
        final leading = math.max<double>(kToolbarHeight, side);
        return AppBar(
          toolbarHeight: toolbarHeight,
          automaticallyImplyLeading: false,
          leadingWidth: leading,
          leading: back
              ? Padding(
                  padding: EdgeInsets.only(left: leading - kToolbarHeight),
                  child: const BackButton(),
                )
              : null,
          titleSpacing: Space.lg + (back ? 0 : side),
          title: title,
          actionsPadding: EdgeInsets.only(right: side),
          actions: actions,
          bottom: bottom == null
              ? null
              : PreferredSize(
                  preferredSize: bottom!.preferredSize,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: side),
                    child: bottom,
                  ),
                ),
        );
      },
    );
  }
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
/// does not shift when it replaces the placeholder. Get one from
/// [PosterGridDelegate.of], which knows the text size.
///
/// As many columns as fit at up to [maxTileWidth] each. Tiles are a 2:3 poster
/// with [textHeight] below it, so artwork is never cropped and lines up across
/// a row whatever the titles are.
@immutable
class PosterGridDelegate extends SliverGridDelegate {
  const PosterGridDelegate({
    this.textHeight = 88,
    this.maxTileWidth = 190,
    this.spacing = Space.md,
  });

  /// Leaves room for enlarged text, and keeps a whole tile in view on a
  /// landscape phone.
  factory PosterGridDelegate.of(BuildContext context) => PosterGridDelegate(
    textHeight: 14 + MediaQuery.textScalerOf(context).scale(74),
    maxTileWidth: MediaQuery.sizeOf(context).height < 480 ? 130 : 190,
  );

  /// Room below the poster for a two-line title and two more lines.
  final double textHeight;
  final double maxTileWidth;
  final double spacing;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final extent = constraints.crossAxisExtent;
    final columns = math.max(1, (extent / (maxTileWidth + spacing)).ceil());
    final width = math.max<double>(
      0,
      (extent - spacing * (columns - 1)) / columns,
    );
    final height = width * 1.5 + textHeight;
    return SliverGridRegularTileLayout(
      crossAxisCount: columns,
      mainAxisStride: height + spacing,
      crossAxisStride: width + spacing,
      childMainAxisExtent: height,
      childCrossAxisExtent: width,
      reverseCrossAxis: axisDirectionIsReversed(constraints.crossAxisDirection),
    );
  }

  @override
  bool shouldRelayout(PosterGridDelegate old) =>
      old.textHeight != textHeight ||
      old.maxTileWidth != maxTileWidth ||
      old.spacing != spacing;
}

/// Cards in as many equal-width columns as fit (at least [minWidth] each, at
/// most [maxColumns]), every row as tall as its tallest card. For short lists
/// of cards whose height depends on their text; do not use a `LayoutBuilder`
/// inside a card.
class SliverCardGrid extends StatelessWidget {
  const SliverCardGrid({
    required this.itemCount,
    required this.itemBuilder,
    super.key,
    this.minWidth = 360,
    this.maxColumns = 3,
    this.spacing = Space.md,
  });
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double minWidth;
  final int maxColumns;
  final double spacing;

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, constraints) {
      final fit =
          (constraints.crossAxisExtent + spacing) ~/ (minWidth + spacing);
      final columns = fit.clamp(1, maxColumns);
      return SliverList.separated(
        itemCount: (itemCount / columns).ceil(),
        separatorBuilder: (_, _) => SizedBox(height: spacing),
        itemBuilder: (context, row) {
          final first = row * columns;
          if (columns == 1) return itemBuilder(context, first);
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: spacing,
              children: [
                for (var i = first; i < first + columns; i++)
                  Expanded(
                    child: i < itemCount
                        ? itemBuilder(context, i)
                        : const SizedBox.shrink(),
                  ),
              ],
            ),
          );
        },
      );
    },
  );
}
