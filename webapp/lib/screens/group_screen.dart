import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/models.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/widgets/add_flow.dart';
import 'package:qbit_web/widgets/common.dart';
import 'package:qbit_web/widgets/page_title.dart';
import 'package:qbit_web/widgets/release_row.dart';
import 'package:url_launcher/url_launcher.dart';

/// Width of the poster column on wide windows, and on a landscape phone.
const _sideWidth = 260.0;
const _shortSideWidth = 180.0;

/// Window height from which the whole poster column fits, and may stay put
/// while the releases scroll.
const _stickyHeight = 760.0;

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
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= Breakpoints.medium;

    final about = _About(
      group: g,
      wide: wide,
      starring: _starring,
      onToggleFavorite: _toggleFavorite,
    );
    final releases = SliverMainAxisGroup(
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
        appBar: AppBar(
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
          builder: (context) => CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverContentWidth(
                maxWidth: 1160,
                padding: const EdgeInsets.only(bottom: Space.xxl),
                sliver: wide
                    ? SliverCrossAxisGroup(
                        slivers: [
                          SliverConstrainedCrossAxis(
                            maxExtent:
                                (size.height < 560
                                    ? _shortSideWidth
                                    : _sideWidth) +
                                Space.lg * 2,
                            sliver: size.height >= _stickyHeight
                                ? PinnedHeaderSliver(child: about)
                                : SliverToBoxAdapter(child: about),
                          ),
                          SliverPadding(
                            padding: const EdgeInsets.only(top: Space.sm),
                            sliver: releases,
                          ),
                        ],
                      )
                    : SliverMainAxisGroup(
                        slivers: [
                          SliverToBoxAdapter(child: about),
                          releases,
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Poster, names and what you can do with the title itself.
class _About extends StatelessWidget {
  const _About({
    required this.group,
    required this.wide,
    required this.starring,
    required this.onToggleFavorite,
  });
  final Group group;
  final bool wide;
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

    final facts = Column(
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
        const SizedBox(height: Space.lg),
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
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
          ],
        ),
      ],
    );
    final poster = AspectRatio(
      aspectRatio: 2 / 3,
      child: Poster(url: g.cover),
    );

    return Padding(
      padding: const EdgeInsets.all(Space.lg),
      child: wide
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.lg,
              children: [poster, facts],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.lg,
              children: [
                SizedBox(width: 120, child: poster),
                Expanded(child: facts),
              ],
            ),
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
