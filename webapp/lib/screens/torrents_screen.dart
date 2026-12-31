import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/format.dart';
import 'package:qbit_web/models.dart';
import 'package:qbit_web/screens/torrent_screen.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/torrent_state.dart';
import 'package:qbit_web/widgets/add_flow.dart';
import 'package:qbit_web/widgets/common.dart';
import 'package:qbit_web/widgets/polling.dart';
import 'package:qbit_web/widgets/sheets.dart';
import 'package:qbit_web/widgets/torrent_row.dart';

/// What the server is asked for; both null = everything. A record, so two
/// equal filters compare equal.
typedef _Filter = ({String? tag, String? category});

const _Filter _everything = (tag: null, category: null);

/// Chip labels of the state groups, in the order they are offered.
const Map<TorrentGroup, String> _groupLabels = {
  TorrentGroup.downloading: 'Downloading',
  TorrentGroup.stalled: 'Stalled',
  TorrentGroup.queued: 'Queued',
  TorrentGroup.paused: 'Paused',
  TorrentGroup.complete: 'Complete',
  TorrentGroup.error: 'Errors',
  TorrentGroup.unknown: 'Other',
};

/// Everything in qBittorrent, live-refreshing: filterable by state and name
/// (here) and by tag or category (on the server).
class TorrentsScreen extends StatefulWidget {
  const TorrentsScreen({super.key});

  @override
  State<TorrentsScreen> createState() => _TorrentsScreenState();
}

class _TorrentsScreenState extends State<TorrentsScreen>
    with VisiblePolling<TorrentsScreen> {
  final _scroll = ScrollController();
  final _searchField = TextEditingController();

  List<Torrent>? _torrents;
  ApiException? _error;
  _Filter _filter = _everything;
  _Filter _loadedFilter = _everything; // what [_torrents] answers to
  int _seq = 0; // monotonic request sequence: stale-response guard
  bool _busy = false; // a load the user asked for (not a background poll)

  TorrentGroup? _group;
  TorrentSort _sort = TorrentSort.added;
  bool _reversed = false;

  /// Built rows by torrent, reused while what they show stays the same, so a
  /// poll only rebuilds the rows it changed.
  final Map<String, (Object, Widget)> _rows = {};

  @override
  Duration get pollInterval => const Duration(seconds: 5);

  @override
  Future<void> poll() => _load();

  @override
  void dispose() {
    _scroll.dispose();
    _searchField.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    final token = ++_seq;
    final filter = _filter;
    final asOf = state.toggles.clock;
    try {
      final data = await state.api.get('/api/torrents', {
        'tag': filter.tag,
        'category': filter.category,
      });
      if (!mounted || token != _seq) return;
      final torrents = [
        for (final t in jsonList(data['torrents'])) Torrent.fromJson(t),
      ];
      for (final t in torrents) {
        state.toggles.reconcile(t, asOf: asOf);
      }
      setState(() {
        _torrents = torrents;
        _loadedFilter = filter;
        _error = null;
        _busy = false;
      });
    } on ApiException catch (e) {
      if (!mounted || token != _seq) return;
      if (e.unauthorized) unawaited(state.connect());
      if (e.forbidden) unawaited(state.refreshStatus());
      setState(() {
        _error = e;
        _busy = false;
      });
    }
  }

  /// A load the user asked for: shows the progress line.
  Future<void> _reload() {
    setState(() {
      _busy = true;
      if (_torrents == null) _error = null; // back to the skeleton
    });
    return _load();
  }

  void _setFilter(_Filter filter) {
    if (filter == _filter) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _filter = filter;
      _error = null;
    });
    unawaited(_reload());
  }

  void _clearFilters() {
    _searchField.clear();
    setState(() => _group = null);
    _setFilter(_everything);
  }

  Future<void> _pickFilter() async {
    final api = AppScope.read(context).api;
    final data = await guard(context, () async {
      final r = await Future.wait([
        api.get('/api/tags'),
        api.get('/api/categories'),
      ]);
      return (stringList(r[0]['tags']), stringList(r[1]['categories']));
    });
    if (data == null || !mounted) return;
    final (tags, categories) = data;
    final choice = await showPicker<_Filter>(
      context,
      title: 'Show torrents',
      children: (ctx, _) {
        Widget option(IconData icon, String label, _Filter filter) => ListTile(
          leading: Icon(icon),
          title: Text(label),
          selected: _filter == filter,
          trailing: _filter == filter ? const Icon(Icons.check) : null,
          onTap: () => Navigator.pop(ctx, filter),
        );
        Widget heading(String text) => ListTile(
          dense: true,
          title: Text(
            text,
            style: Theme.of(ctx).textTheme.titleSmall?.copyWith(
              color: Theme.of(ctx).colorScheme.onSurfaceVariant,
            ),
          ),
        );
        Widget nothing(String text) => ListTile(
          title: Text(text, style: Theme.of(ctx).textTheme.bodySmall),
        );
        return [
          option(Icons.all_inclusive, 'All torrents', _everything),
          heading('Tags'),
          if (tags.isEmpty)
            nothing("No tags yet. Add one from a torrent's page."),
          for (final t in tags)
            option(Icons.label_outline, t, (tag: t, category: null)),
          heading('Categories'),
          if (categories.isEmpty)
            nothing('No categories defined in qBittorrent.'),
          for (final c in categories)
            option(Icons.folder_outlined, c, (tag: null, category: c)),
        ];
      },
    );
    if (choice != null && mounted) _setFilter(choice);
  }

  void _sortBy(TorrentSort sort) => setState(() {
    // the same column again turns it around, a third time drops it
    if (sort != _sort) {
      _sort = sort;
      _reversed = false;
    } else if (!_reversed) {
      _reversed = true;
    } else {
      _sort = TorrentSort.added;
      _reversed = false;
    }
  });

  Future<void> _toggle(Torrent t) async {
    await guard<void>(context, () => AppScope.read(context).toggles.toggle(t));
    if (mounted) unawaited(_load());
  }

  Future<void> _open(Torrent t) => Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => TorrentScreen(hash: t.hash)),
  );

  Future<void> _add() async {
    await addManually(context);
    if (mounted) unawaited(_load());
  }

  /// An error or an empty library brings its own button, which the floating
  /// one would sit on in a short window.
  bool get _paneHasButton =>
      (_error != null && (_torrents == null || _loadedFilter != _filter)) ||
      (_filter == _everything && (_torrents?.isEmpty ?? false));

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    // a landscape phone is wide too, but the long button would cover a row
    final roomy =
        context.windowSize == WindowSize.expanded &&
        MediaQuery.sizeOf(context).height >= 560;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Library'),
        actions: [
          if (_torrents != null) _TotalSpeeds(_torrents!),
          const SizedBox(width: Space.sm),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _reload,
          ),
          const SizedBox(width: Space.xs),
        ],
      ),
      floatingActionButton: !state.can('add') || _paneHasButton
          ? null
          : roomy
          ? FloatingActionButton.extended(
              heroTag: 'library-add',
              icon: const Icon(Icons.add),
              label: const Text('Add torrent'),
              onPressed: _add,
            )
          : FloatingActionButton(
              heroTag: 'library-add',
              tooltip: 'Add torrent',
              onPressed: _add,
              child: const Icon(Icons.add),
            ),
      body: ListenableBuilder(
        listenable: state.toggles,
        builder: (context, _) => _body(state),
      ),
    );
  }

  Widget _body(AppState state) {
    final all = _torrents;
    final error = _error;
    // data of another filter must not pass for this one's
    if (error != null && (all == null || _loadedFilter != _filter)) {
      return ErrorState(
        title: error.title,
        message: error.message,
        onRetry: _reload,
      );
    }
    if (all == null) return const SkeletonList();

    final counts = <TorrentGroup, int>{};
    for (final t in all) {
      final group = TorrentStateInfo.of(state.toggles.stateOf(t)).group;
      counts[group] = (counts[group] ?? 0) + 1;
    }
    final needle = _searchField.text.trim().toLowerCase();
    final items = [
      for (final t in all)
        if ((needle.isEmpty || t.name.toLowerCase().contains(needle)) &&
            (_group == null ||
                TorrentStateInfo.of(state.toggles.stateOf(t)).group == _group))
          t,
    ];
    _sort.apply(items, reversed: _reversed);
    _rows.removeWhere((hash, _) => !all.any((t) => t.hash == hash));

    final switching = _loadedFilter != _filter;
    return Column(
      children: [
        if (error != null) StaleBanner(onRetry: _reload),
        SizedBox(
          height: 2,
          child: _busy || switching
              ? const LinearProgressIndicator(minHeight: 2)
              : null,
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final table = TorrentColumns.fit(context, box.maxWidth);
              return RefreshIndicator(
                onRefresh: _reload,
                child: Scrollbar(
                  controller: _scroll,
                  child: CustomScrollView(
                    controller: _scroll,
                    // an empty list must still pull to refresh
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: _slivers(
                      state,
                      items,
                      total: all.length,
                      counts: counts,
                      table: table,
                      dimmed: switching,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  List<Widget> _slivers(
    AppState state,
    List<Torrent> items, {
    required int total,
    required Map<TorrentGroup, int> counts,
    required bool table,
    required bool dimmed,
  }) {
    final maxWidth = table ? 1440.0 : 900.0;
    return [
      SliverContentWidth(
        maxWidth: maxWidth,
        sliver: SliverToBoxAdapter(
          child: _controls(total, counts, table: table),
        ),
      ),
      if (items.isEmpty)
        SliverFillRemaining(hasScrollBody: false, child: _empty(total))
      else ...[
        if (table)
          PinnedHeaderSliver(
            child: ColoredBox(
              color: Theme.of(context).colorScheme.surface,
              child: ContentWidth(
                maxWidth: maxWidth,
                builder: (context, padding) => Padding(
                  padding: padding,
                  child: TorrentTableHeader(
                    sort: _sort,
                    reversed: _reversed,
                    onSort: _sortBy,
                  ),
                ),
              ),
            ),
          ),
        SliverAnimatedOpacity(
          opacity: dimmed ? 0.5 : 1,
          duration: Motion.fast,
          sliver: SliverContentWidth(
            maxWidth: maxWidth,
            padding: const EdgeInsets.only(bottom: Space.fabClearance),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (_, i) => _row(state, items[i], table: table),
                childCount: items.length,
                findChildIndexCallback: (key) {
                  final hash = (key as ValueKey<String>).value;
                  final i = items.indexWhere((t) => t.hash == hash);
                  return i < 0 ? null : i;
                },
              ),
            ),
          ),
        ),
      ],
    ];
  }

  Widget _row(AppState state, Torrent t, {required bool table}) {
    final shown = state.toggles.stateOf(t);
    // t.state too: the callbacks below hold on to this very answer
    final fingerprint = (table, t.state, TorrentRow.fingerprint(t, shown));
    final cached = _rows[t.hash];
    if (cached != null && cached.$1 == fingerprint) return cached.$2;
    final row = TorrentRow(
      key: ValueKey(t.hash),
      torrent: t,
      state: shown,
      paused: state.toggles.pausedOf(t),
      table: table,
      onTap: () => _open(t),
      onToggle: () => _toggle(t),
    );
    _rows[t.hash] = (fingerprint, row);
    return row;
  }

  Widget _empty(int total) {
    if (_searchField.text.trim().isNotEmpty) {
      return EmptyState(
        icon: Icons.search_off,
        title: 'No torrent matches “${_searchField.text.trim()}”',
        actionLabel: 'Clear filters',
        onAction: _clearFilters,
      );
    }
    if (total > 0 || _filter != _everything) {
      return EmptyState(
        icon: Icons.filter_list_off,
        title: 'Nothing here right now',
        message: 'No torrent matches the current filter.',
        actionLabel: 'Show all torrents',
        onAction: _clearFilters,
      );
    }
    final canAdd = AppScope.read(context).can('add');
    return EmptyState(
      icon: Icons.inbox_outlined,
      title: 'No torrents yet',
      message: canAdd
          ? 'Add a magnet link or a .torrent file to get going.'
          : 'Whatever is added to qBittorrent shows up here.',
      actionLabel: 'Add torrent',
      onAction: canAdd ? _add : null,
    );
  }

  Widget _controls(
    int total,
    Map<TorrentGroup, int> counts, {
    required bool table,
  }) {
    final search = TextField(
      controller: _searchField,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search, size: 20),
        hintText: 'Find by name',
        suffixIcon: _searchField.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear',
                icon: const Icon(Icons.close, size: 20),
                onPressed: () => setState(_searchField.clear),
              ),
      ),
      onChanged: (_) => setState(() {}),
    );
    final filtered = _filter != _everything;
    final chips = [
      // narrow panes offer an unused filter as an icon next to the search
      if (table || filtered) _filterChip(),
      _GroupChip(
        label: 'All',
        count: total,
        selected: _group == null,
        onSelected: () => setState(() => _group = null),
      ),
      for (final MapEntry(key: group, value: label) in _groupLabels.entries)
        if (counts.containsKey(group) || _group == group)
          _GroupChip(
            label: label,
            count: counts[group] ?? 0,
            color: group.tone(context).color,
            selected: _group == group,
            // tapping the active one goes back to everything
            onSelected: () =>
                setState(() => _group = _group == group ? null : group),
          ),
    ];
    if (table) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          Space.lg,
          Space.sm,
          Space.lg,
          Space.md,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 260, child: search),
            const SizedBox(width: Space.lg),
            Expanded(
              child: Wrap(
                spacing: Space.sm,
                runSpacing: Space.sm,
                children: chips,
              ),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.lg, Space.xs, Space.xs, 0),
          child: Row(
            children: [
              Expanded(child: search),
              const SizedBox(width: Space.xs),
              if (!filtered)
                IconButton(
                  tooltip: 'Tag or category',
                  icon: const Icon(Icons.filter_list),
                  onPressed: _pickFilter,
                ),
              PopupMenuButton<TorrentSort>(
                tooltip: 'Sort',
                icon: const Icon(Icons.swap_vert),
                onSelected: _sortBy,
                itemBuilder: (_) => [
                  for (final s in TorrentSort.values)
                    CheckedPopupMenuItem(
                      value: s,
                      checked: s == _sort,
                      child: Text(s.menuLabel),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.sm),
        ScrollConfiguration(
          // a mouse can drag this row too: it has no scrollbar to grab
          behavior: ScrollConfiguration.of(context).copyWith(
            scrollbars: false,
            dragDevices: PointerDeviceKind.values.toSet(),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: Space.lg),
            child: Row(spacing: Space.sm, children: chips),
          ),
        ),
        const SizedBox(height: Space.xs),
      ],
    );
  }

  Widget _filterChip() {
    final tag = _filter.tag;
    final category = _filter.category;
    if (tag == null && category == null) {
      return ActionChip(
        avatar: const Icon(Icons.filter_list, size: 18),
        label: const Text('Tag or category'),
        onPressed: _pickFilter,
      );
    }
    return InputChip(
      avatar: Icon(
        tag == null ? Icons.folder_outlined : Icons.label_outline,
        size: 18,
      ),
      label: Text(tag ?? category!),
      selected: true,
      showCheckmark: false,
      tooltip: 'Change the tag or category',
      deleteButtonTooltipMessage: 'Show all torrents',
      onPressed: _pickFilter,
      onDeleted: () => _setFilter(_everything),
    );
  }
}

class _GroupChip extends StatelessWidget {
  const _GroupChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onSelected,
    this.color,
  });
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onSelected;
  final Color? color;

  @override
  Widget build(BuildContext context) => ChoiceChip(
    selected: selected,
    showCheckmark: false,
    onSelected: (_) => onSelected(),
    label: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (color != null) ...[
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: Space.sm),
        ],
        Text('$label $count'),
      ],
    ),
  );
}

/// Both transfer totals, in the app bar.
class _TotalSpeeds extends StatelessWidget {
  const _TotalSpeeds(this.torrents);
  final List<Torrent> torrents;

  @override
  Widget build(BuildContext context) {
    final down = torrents.fold<int>(0, (a, t) => a + t.dlspeed);
    final up = torrents.fold<int>(0, (a, t) => a + t.upspeed);
    final colors = context.appColors;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final speeds = [
      IconText(
        Icons.arrow_downward,
        fmtSpeed(down),
        color: down > 0 ? colors.downloading.color : muted,
        semanticLabel: 'Total download speed',
      ),
      IconText(
        Icons.arrow_upward,
        fmtSpeed(up),
        color: up > 0 ? colors.complete.color : muted,
        semanticLabel: 'Total upload speed',
      ),
    ];
    // the bar has a fixed height; AppBar limits its title in the same way
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.34,
      child: context.windowSize == WindowSize.compact
          ? Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: speeds,
            )
          : Row(spacing: Space.lg, children: speeds),
    );
  }
}
