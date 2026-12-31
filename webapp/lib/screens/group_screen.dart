import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/models.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/widgets/add_flow.dart';
import 'package:qbit_web/widgets/common.dart';
import 'package:qbit_web/widgets/page_title.dart';
import 'package:qbit_web/widgets/release_row.dart';
import 'package:url_launcher/url_launcher.dart';

const _maxWidth = 1160.0;

/// How the page is arranged, from the room it has next to the navigation.
enum _Arrangement {
  /// Small poster beside the names, releases below: phones held upright.
  narrow,

  /// The poster above the names: phones with enlarged text, where the names
  /// and buttons need the whole width.
  stacked,

  /// Small poster, names and buttons in one row: landscape phones.
  short,

  /// Poster and names in a column of their own, releases beside it.
  columns;

  factory _Arrangement.of(BuildContext context, double width) {
    final scaler = MediaQuery.textScalerOf(context);
    if (width - _posterWidth - Space.lg * 3 < scaler.scale(150)) return stacked;
    if (MediaQuery.sizeOf(context).height < 560 && width >= scaler.scale(360)) {
      return short;
    }
    return width >= 760 ? columns : narrow;
  }

  static const double _posterWidth = 120;
}

/// Detail page for one HeBits group: poster, titles, IMDB, favorite toggle,
/// season navigation and one row per release that starts the add flow. Two
/// columns where there is room.
class GroupScreen extends StatefulWidget {
  const GroupScreen({required this.group, super.key});
  final Group group;

  @override
  State<GroupScreen> createState() => _GroupScreenState();
}

class _GroupScreenState extends State<GroupScreen> {
  late Group _group = widget.group;
  int? _season;
  bool _refreshing = false;
  bool _starring = false;

  List<int> get _seasons {
    final s = {for (final t in _group.torrents) t.season}.toList()
      ..sort((a, b) => b.compareTo(a));
    return s; // newest first, "Other" (-1) last
  }

  Future<void> _refresh() async {
    setState(() => _refreshing = true);
    final data = await guard(
      context,
      () => AppScope.read(
        context,
      ).api.get('/api/group', {'gid': _group.gid, 'q': _group.query}),
    );
    if (!mounted) return;
    setState(() {
      _refreshing = false;
      if (data != null) _setGroup(Group.fromJson(data));
    });
  }

  /// Newer data, also handed to the poster grid this page was opened from.
  void _setGroup(Group group) {
    _group = group;
    widget.group
      ..favorite = group.favorite
      ..auto = group.auto
      ..seriesDefault = group.seriesDefault;
  }

  Future<void> _toggleFavorite() async {
    final state = AppScope.read(context);
    final star = !_group.favorite;
    setState(() => _starring = true);
    final ok = await guard(
      context,
      () => star
          ? state.api.post('/api/favorites', {
              'gid': _group.gid,
              'name': _group.titleWithYear,
              'query': _group.query,
            })
          : state.api.delete('/api/favorites/${_group.gid}'),
    );
    if (ok != null) {
      _group.favorite = star;
      if (!star) _group.auto = false;
      _setGroup(_group);
      state.bumpFavorites();
      unawaited(state.refreshStatus());
    }
    if (!mounted) return;
    setState(() => _starring = false);
    if (ok != null) {
      showSnack(
        context,
        star ? 'Added to favorites' : 'Removed from favorites',
      );
    }
  }

  Future<void> _add(Release t) async {
    if (!AppScope.read(context).can('add')) {
      showSnack(context, 'Adding torrents is not enabled for this login.');
      return;
    }
    final added = await startAdd(
      context,
      AddSource.hebits(
        tid: t.id,
        title: t.title,
        gid: _group.gid.isEmpty ? null : _group.gid,
        series: _group.title,
        seriesDefault: _group.seriesDefault,
      ),
    );
    // pick up the new local status / default
    if (added && mounted) unawaited(_refresh());
  }

  @override
  Widget build(BuildContext context) {
    final g = _group;
    final seasons = _seasons;
    final season = seasons.contains(_season) ? _season : seasons.firstOrNull;
    final items = [
      for (final t in g.torrents)
        if (t.season == season) t,
    ];

    Widget releases({required bool wide}) => SliverMainAxisGroup(
      slivers: [
        if (seasons.length > 1)
          SliverToBoxAdapter(
            child: _SeasonPicker(
              seasons: seasons,
              current: season,
              wrap: wide,
              onSelected: (s) => setState(() => _season = s),
            ),
          ),
        if (items.isEmpty)
          const SliverToBoxAdapter(
            child: EmptyState(
              icon: Icons.inbox_outlined,
              title: 'No releases',
              message: 'HeBits has nothing to download here right now.',
            ),
          )
        else ...[
          SliverToBoxAdapter(
            child: SectionTitle(
              '${items.length} release${items.length == 1 ? '' : 's'}'
              ' — tap one to add',
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: Space.lg),
            sliver: _ReleaseList(items: items, onAdd: _add),
          ),
        ],
      ],
    );

    return PageTitle(
      title: g.title,
      child: Scaffold(
        appBar: ContentAppBar(
          maxWidth: _maxWidth,
          title: Text(g.title),
          actions: [
            IconButton(
              tooltip: 'Reload from HeBits',
              icon: const Icon(Icons.refresh),
              onPressed: _refreshing ? null : _refresh,
            ),
            const SizedBox(width: Space.xs),
          ],
        ),
        body: DataPane(
          loaded: true,
          busy: _refreshing,
          onRefresh: _refresh,
          skeleton: const SkeletonList(),
          builder: (context) => LayoutBuilder(
            builder: (context, box) {
              final arrangement = _Arrangement.of(context, box.maxWidth);
              final about = _About(
                group: g,
                arrangement: arrangement,
                starring: _starring,
                onToggleFavorite: _toggleFavorite,
              );
              return CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverContentWidth(
                    maxWidth: _maxWidth,
                    padding: const EdgeInsets.only(bottom: Space.xxl),
                    sliver: arrangement == _Arrangement.columns
                        ? SliverCrossAxisGroup(
                            slivers: [
                              SliverConstrainedCrossAxis(
                                maxExtent: 260 + Space.lg * 2,
                                sliver: _SliverPinnedIfItFits(child: about),
                              ),
                              SliverPadding(
                                padding: const EdgeInsets.only(top: Space.sm),
                                sliver: releases(wide: true),
                              ),
                            ],
                          )
                        : SliverMainAxisGroup(
                            slivers: [
                              SliverToBoxAdapter(child: about),
                              releases(wide: box.maxWidth >= 760),
                            ],
                          ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Keeps [child] in view while the slivers beside it scroll, but only if it is
/// no taller than the viewport: anything else would never show its lower end.
/// A taller one scrolls along like a `SliverToBoxAdapter`.
class _SliverPinnedIfItFits extends SingleChildRenderObjectWidget {
  const _SliverPinnedIfItFits({required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSliverPinnedIfItFits();
}

class _RenderSliverPinnedIfItFits extends RenderSliverToBoxAdapter {
  bool _pinned = false;

  @override
  void performLayout() {
    final child = this.child!
      ..layout(constraints.asBoxConstraints(), parentUsesSize: true);
    final extent = child.size.height;
    _pinned = extent <= constraints.viewportMainAxisExtent;
    if (!_pinned) return super.performLayout();
    geometry = SliverGeometry(
      scrollExtent: extent,
      paintOrigin: constraints.overlap,
      paintExtent: (constraints.remainingPaintExtent - constraints.overlap)
          .clamp(0, extent),
      layoutExtent: (extent - constraints.scrollOffset).clamp(
        0,
        constraints.remainingPaintExtent,
      ),
      maxPaintExtent: extent,
      maxScrollObstructionExtent: extent,
      cacheExtent: calculateCacheOffset(constraints, from: 0, to: extent),
      hasVisualOverflow: true,
    );
    (child.parentData! as SliverPhysicalParentData).paintOffset = Offset.zero;
  }

  @override
  double childMainAxisPosition(RenderBox child) =>
      _pinned ? 0 : super.childMainAxisPosition(child);
}

/// Poster, names and what you can do with the title itself.
class _About extends StatelessWidget {
  const _About({
    required this.group,
    required this.arrangement,
    required this.starring,
    required this.onToggleFavorite,
  });
  final Group group;
  final _Arrangement arrangement;
  final bool starring;
  final VoidCallback onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final g = group;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final category = IconLabel.category(g.cat);
    final def = g.seriesDefault;

    final names = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          container: true,
          header: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TitleText(g.titleWithYear, style: theme.textTheme.headlineSmall),
              if (g.nameHe.isNotEmpty && g.nameHe != g.title)
                TitleText(
                  g.nameHe,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: Space.sm),
        Wrap(
          spacing: Space.md,
          runSpacing: Space.xs,
          children: [
            if (g.cat.isNotEmpty)
              IconText(
                category.icon,
                category.text,
                style: muted,
                color: muted?.color,
              ),
            Text(
              '${g.torrents.length} '
              'release${g.torrents.length == 1 ? '' : 's'}',
              style: muted,
            ),
          ],
        ),
        if (def != null) ...[
          const SizedBox(height: Space.md),
          Text('Series default', style: theme.textTheme.labelMedium),
          const SizedBox(height: Space.xs),
          DefaultSummary(def, style: muted),
        ],
      ],
    );
    final buttons = [
      if (AppScope.of(context).can('favorites'))
        FilledButton.tonalIcon(
          icon: Icon(g.favorite ? Icons.star : Icons.star_border),
          label: Text(g.favorite ? 'Favorite' : 'Add to favorites'),
          onPressed: starring ? null : onToggleFavorite,
        ),
      if (g.imdb.isNotEmpty)
        OutlinedButton.icon(
          icon: const Icon(Icons.open_in_new, size: 18),
          label: const Text('IMDB'),
          onPressed: () => launchUrl(
            Uri.parse(g.imdb),
            mode: LaunchMode.externalApplication,
          ),
        ),
    ];
    final facts = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        names,
        if (buttons.isNotEmpty)
          Wrap(spacing: Space.sm, runSpacing: Space.sm, children: buttons),
      ],
    );
    final poster = AspectRatio(
      aspectRatio: 2 / 3,
      child: Poster(url: g.cover),
    );

    return Padding(
      padding: const EdgeInsets.all(Space.lg),
      child: switch (arrangement) {
        _Arrangement.columns => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.lg,
          children: [
            // leaves room for the names, so that the column can stay put
            Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * 0.42,
                ),
                child: poster,
              ),
            ),
            facts,
          ],
        ),
        _Arrangement.stacked => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.lg,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(width: _Arrangement._posterWidth, child: poster),
            ),
            facts,
          ],
        ),
        _Arrangement.narrow => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.lg,
          children: [
            SizedBox(width: _Arrangement._posterWidth, child: poster),
            Expanded(child: facts),
          ],
        ),
        _Arrangement.short => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.lg,
          children: [
            SizedBox(width: 88, child: poster),
            Expanded(child: names),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: Space.sm,
              children: buttons,
            ),
          ],
        ),
      },
    );
  }
}

/// One chip per season: wrapped where a mouse is likely, else one row to swipe.
class _SeasonPicker extends StatelessWidget {
  const _SeasonPicker({
    required this.seasons,
    required this.current,
    required this.wrap,
    required this.onSelected,
  });
  final List<int> seasons;
  final int? current;
  final bool wrap;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final chips = [
      for (final s in seasons)
        ChoiceChip(
          label: Text(s >= 0 ? 'S${'$s'.padLeft(2, '0')}' : 'Other'),
          selected: s == current,
          showCheckmark: false,
          onSelected: (_) => onSelected(s),
        ),
    ];
    const padding = EdgeInsets.fromLTRB(Space.lg, Space.sm, Space.lg, 0);
    return wrap
        ? Padding(
            padding: padding,
            child: Wrap(spacing: Space.sm, children: chips),
          )
        : SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            primary: false,
            padding: padding,
            child: Row(spacing: Space.sm, children: chips),
          );
  }
}

/// The releases as one card, built lazily.
class _ReleaseList extends StatelessWidget {
  const _ReleaseList({required this.items, required this.onAdd});
  final List<Release> items;
  final ValueChanged<Release> onAdd;

  @override
  Widget build(BuildContext context) {
    final card = Theme.of(context).cardTheme;
    return DecoratedSliver(
      decoration: ShapeDecoration(color: card.color, shape: card.shape!),
      sliver: SliverList.separated(
        itemCount: items.length,
        separatorBuilder: (_, _) => const Divider(),
        itemBuilder: (_, i) =>
            ReleaseRow(release: items[i], onTap: () => onAdd(items[i])),
      ),
    );
  }
}
