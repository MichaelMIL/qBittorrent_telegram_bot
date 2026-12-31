import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/format.dart';
import 'package:qbit_web/models.dart';
import 'package:qbit_web/screens/group_screen.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/widgets/common.dart';

/// Keeps the stars on posters that are already loaded true after a series was
/// starred or unstarred on another page: asks for the favorites once, the next
/// time the posters show, and corrects the marks in place.
mixin FavoriteMarks<T extends StatefulWidget> on State<T> {
  int? _revision; // the favorites the marks agree with
  bool _syncing = false;

  /// Every loaded group.
  Iterable<Group> get markedGroups;

  /// The marks are right as they are, e.g. because the page that changed them
  /// was opened from here.
  void favoriteMarksAreCurrent() =>
      _revision = AppScope.read(context).favoritesRevision;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    final revision = state.favoritesRevision;
    _revision ??= revision;
    if (revision == _revision || !TickerMode.valuesOf(context).enabled) return;
    if (markedGroups.isEmpty || !state.can('favorites')) {
      _revision = revision;
    } else if (!_syncing) {
      unawaited(_sync(state));
    }
  }

  Future<void> _sync(AppState state) async {
    _syncing = true;
    try {
      // again if another change came in while this was under way
      while (mounted && _revision != state.favoritesRevision) {
        final revision = state.favoritesRevision;
        final data = await state.api.get('/api/favorites');
        if (!mounted) return;
        final auto = {
          for (final f in jsonList(data['favorites']).map(Favorite.fromJson))
            f.gid: f.auto,
        };
        setState(() {
          _revision = revision;
          for (final g in markedGroups) {
            g
              ..favorite = auto.containsKey(g.gid)
              ..auto = auto[g.gid] ?? false;
          }
        });
      }
    } on ApiException {
      // a detail, not worth an error: the next change or visit tries again
    } finally {
      _syncing = false;
    }
  }
}

/// Poster tiles, one per HeBits group. Shared by search and browse.
///
/// Built on a [CustomScrollView] so a [header] and a [footer] (an end-of-feed
/// note, an error with a retry) scroll along with the grid.
class GroupGrid extends StatelessWidget {
  const GroupGrid({
    required this.groups,
    required this.onChanged,
    super.key,
    this.header,
    this.footer,
    this.controller,
    this.loadingTiles = 0,
    this.showCategory = false,
  });
  final List<Group> groups;

  /// Called after a pushed [GroupScreen] pops (favorite / default may differ).
  final VoidCallback onChanged;

  /// Rendered above the first row.
  final Widget? header;

  /// Rendered below the last row (infinite-scroll status).
  final Widget? footer;
  final ScrollController? controller;

  /// Placeholders after the last tile, while the next page is on its way.
  final int loadingTiles;

  /// Mark each poster with its category, where they are mixed.
  final bool showCategory;

  Future<void> _open(BuildContext context, Group group) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => GroupScreen(group: group)),
    );
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    // a group without releases has nothing to add
    final items = [
      for (final g in groups)
        if (g.torrents.isNotEmpty) g,
    ];
    return CustomScrollView(
      controller: controller,
      // short pages must still scroll or pull-to-refresh does nothing
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (header != null)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              Space.lg,
              Space.md,
              Space.lg,
              0,
            ),
            sliver: SliverToBoxAdapter(child: header),
          ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(
            horizontal: Space.lg,
            vertical: Space.md,
          ),
          sliver: SliverGrid.builder(
            gridDelegate: posterTiles(context),
            itemCount: items.length + loadingTiles,
            itemBuilder: (context, i) => i < items.length
                ? GroupTile(
                    group: items[i],
                    showCategory: showCategory,
                    onTap: () => _open(context, items[i]),
                  )
                // the footer says once that more is on its way
                : const ExcludeSemantics(
                    child: Shimmer(child: SkeletonCard()),
                  ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
            Space.lg,
            0,
            Space.lg,
            Space.fabClearance,
          ),
          sliver: SliverToBoxAdapter(child: footer),
        ),
      ],
    );
  }
}

/// A poster with what matters about a group below it. Lifts slightly under the
/// mouse and outlines itself for the keyboard.
class GroupTile extends StatefulWidget {
  const GroupTile({
    required this.group,
    required this.onTap,
    super.key,
    this.showCategory = false,
  });
  final Group group;
  final VoidCallback onTap;
  final bool showCategory;

  @override
  State<GroupTile> createState() => _GroupTileState();
}

class _GroupTileState extends State<GroupTile> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final group = widget.group;
    final releases = group.torrents;
    final highlighted = _hovered || _focused;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : Motion.fast;

    final resolution = group.resolutions.lastOrNull;
    final detail = releases.length == 1
        ? fmtSize(releases.first.size)
        : '${releases.length} releases';
    // the number of releases outranks their best resolution
    final summary = _FirstThatFits(
      [
        [?resolution, detail].join(' · '),
        if (releases.length > 1) ...[
          detail,
          '${releases.length} rel.',
        ] else
          ?resolution,
      ],
      style: muted,
    );
    final seeders = IconText(
      Icons.eco_outlined,
      '${group.totalSeeders}',
      style: muted,
    );

    return MergeSemantics(
      child: Semantics(
        button: true,
        label: _spoken(
          group,
          summary: [?resolution, detail].join(', '),
          showCategory: widget.showCategory,
        ),
        child: InkWell(
          onTap: widget.onTap,
          onHover: (v) => setState(() => _hovered = v),
          onFocusChange: (v) => setState(() => _focused = v),
          borderRadius: BorderRadius.circular(Radii.md),
          // shown on the poster instead, which would hide the ink
          hoverColor: Colors.transparent,
          focusColor: Colors.transparent,
          child: ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AspectRatio(
                  aspectRatio: 2 / 3,
                  child: AnimatedContainer(
                    duration: duration,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(Radii.md),
                    ),
                    foregroundDecoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(Radii.md),
                      border: Border.all(
                        width: highlighted ? 3 : 1,
                        color: highlighted
                            ? scheme.primary
                            : scheme.outlineVariant,
                      ),
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        AnimatedScale(
                          scale: highlighted ? 1.04 : 1,
                          duration: duration,
                          curve: Curves.easeOut,
                          child: Poster(url: group.cover, radius: 0),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(Space.sm),
                          child: _Marks(
                            group: group,
                            showCategory: widget.showCategory,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  // very large text may not fit; it is all on the next screen
                  child: ClipRect(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(2, Space.sm, 2, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TitleText(
                            group.titleWithYear,
                            maxLines: 2,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: highlighted ? scheme.primary : null,
                            ),
                          ),
                          if (group.nameHe.isNotEmpty &&
                              group.nameHe != group.title)
                            TitleText(group.nameHe, maxLines: 1, style: muted),
                          if (stackedPosterCaption(context)) ...[
                            summary,
                            seeders,
                          ] else
                            Row(
                              children: [
                                Expanded(child: summary),
                                const SizedBox(width: Space.xs),
                                seeders,
                              ],
                            ),
                        ],
                      ),
                    ),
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

/// All a tile shows, in words: its marks are only icons.
String _spoken(
  Group group, {
  required String summary,
  required bool showCategory,
}) => [
  group.titleWithYear,
  if (group.nameHe.isNotEmpty && group.nameHe != group.title) group.nameHe,
  if (showCategory && group.cat.isNotEmpty) IconLabel.category(group.cat).text,
  summary,
  '${group.totalSeeders} seeders',
  ?group.bestLocal?.label,
  if (group.anyFree) 'Freeleech',
  if (group.anySnatched) 'Snatched on HeBits',
  if (group.favorite && group.auto)
    'Favorite, auto-added'
  else if (group.favorite)
    'Favorite',
].join(', ');

/// The first of [options] that fits on one line, or else the last one with an
/// ellipsis.
class _FirstThatFits extends StatelessWidget {
  const _FirstThatFits(this.options, {this.style});
  final List<String> options;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final painter = TextPainter(
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      );
      final base = DefaultTextStyle.of(context).style.merge(style);
      final text = options.firstWhere((option) {
        painter
          ..text = TextSpan(text: option, style: base)
          ..layout();
        return painter.width <= box.maxWidth;
      }, orElse: () => options.last);
      painter.dispose();
      return Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    },
  );
}

/// The corners of a poster: what you have and what it costs on the left, your
/// own star on the right.
class _Marks extends StatelessWidget {
  const _Marks({required this.group, required this.showCategory});
  final Group group;
  final bool showCategory;

  @override
  Widget build(BuildContext context) {
    final local = group.bestLocal;
    final category = IconLabel.category(group.cat);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.xs,
          children: [
            Expanded(
              child: Wrap(
                spacing: Space.xs,
                runSpacing: Space.xs,
                children: [
                  if (local != null)
                    Mark(local.percent, icon: local.icon, tooltip: local.label),
                  if (group.anyFree) const Mark('Free', tooltip: 'Freeleech'),
                  if (group.anySnatched)
                    const Mark(
                      '',
                      icon: Icons.cloud_done_outlined,
                      tooltip: 'Snatched on HeBits',
                    ),
                ],
              ),
            ),
            if (group.favorite)
              Mark(
                '',
                icon: group.auto ? Icons.bolt : Icons.star,
                tooltip: group.auto ? 'Favorite, auto-added' : 'Favorite',
              ),
          ],
        ),
        if (showCategory && group.cat.isNotEmpty)
          Flexible(child: Mark(category.text, icon: category.icon)),
      ],
    );
  }
}
