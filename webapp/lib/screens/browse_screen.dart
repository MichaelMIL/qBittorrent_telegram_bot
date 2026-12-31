import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/main.dart';
import 'package:qbit_web/models.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/widgets/common.dart';
import 'package:qbit_web/widgets/filter_bar.dart';
import 'package:qbit_web/widgets/group_grid.dart';
import 'package:qbit_web/widgets/sheets.dart';

/// The categories of the HeBits "newest uploads" feed, in tab order.
const browseCats = [('series', 'Series'), ('movies', 'Movies')];

/// How close to the bottom (in pixels) the user must scroll before the next
/// page is requested.
const _loadMoreThreshold = 600.0;

/// Everything one category tab remembers, so switching tabs keeps the feed,
/// the genre filter and (via the kept-alive grid) the scroll offset.
class _CatState {
  final List<Group> groups = []; // pages 1..loaded, appended in order
  int loaded = 0; // pages fetched so far (0 = nothing yet)
  int pages = 1; // total pages the server reported
  bool busy = false; // a request is in flight
  int fetching = 0; // page of the request in flight (0 = none)
  bool pulled = false; // that request shows its own (pull) indicator
  ApiException? error; // why the last request failed
  int errorPage = 0; // and which page it was for
  int seq = 0; // monotonic request sequence — stale-response guard
  bool started = false; // first load fired for this category
  String? genre; // active genre tag filter (server-side), null = all
  String? shownGenre; // the filter [groups] were loaded with
  List<Genre> genres = const []; // last genre list the server sent
  final ScrollController scroll = ScrollController();

  bool get hasMore => loaded < pages;

  /// [groups] answer another question than the one the chip asks: the genre
  /// just picked is still loading, or failed to.
  bool get outdated => genre != shownGenre;

  /// The next page failed to load, as opposed to a refresh.
  bool get moreFailed => error != null && errorPage > 1;

  /// English label of the active genre filter, if there is one.
  String? get genreLabel => labelOf(genre);

  String? labelOf(String? tag) => tag == null
      ? null
      : genres.where((g) => g.tag == tag).map((g) => g.label).firstOrNull ??
            tag;
}

/// Newest uploads on HeBits, one tab per category, filtered by genre, loading
/// the next page automatically as the user nears the bottom.
class BrowseScreen extends StatefulWidget {
  const BrowseScreen({super.key});

  @override
  State<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends State<BrowseScreen>
    with FavoriteMarks<BrowseScreen> {
  String _cat = 'series';
  final Map<String, _CatState> _state = {
    for (final (id, _) in browseCats) id: _CatState(),
  };

  @override
  Iterable<Group> get markedGroups => _state.values.expand((s) => s.groups);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The shell keeps every screen mounted; only fetch once we are visible.
    if (TickerMode.valuesOf(context).enabled) _ensureLoaded(_cat);
  }

  @override
  void dispose() {
    for (final s in _state.values) {
      s.scroll.dispose();
    }
    super.dispose();
  }

  void _ensureLoaded(String cat) {
    final s = _state[cat]!;
    if (s.started) return;
    s.started = true;
    unawaited(_refresh(cat));
  }

  /// Start over from page 1 (first load, reload, pull-to-refresh, new genre).
  Future<void> _refresh(String cat, {bool pulled = false}) =>
      _fetch(cat, page: 1, pulled: pulled);

  /// Fetch the page after the last loaded one, if there is one.
  Future<void> _loadMore(String cat, {bool retry = false}) async {
    final s = _state[cat]!;
    // after a failed load-more, only the footer's Retry asks again (scrolling
    // would otherwise hammer a dead server)
    if (s.busy || !s.hasMore || (s.moreFailed && !retry)) return;
    // the next page of one genre does not belong below another one: that takes
    // page 1, which the banner's Retry asks for
    if (s.outdated) return;
    await _fetch(cat, page: s.loaded + 1);
  }

  Future<void> _fetch(
    String cat, {
    required int page,
    bool pulled = false,
  }) async {
    final s = _state[cat]!;
    final token = ++s.seq;
    final genre = s.genre;
    setState(() {
      s
        ..busy = true
        ..pulled = pulled
        ..fetching = page
        ..error = null;
    });
    try {
      final json = await AppScope.read(context).api.get('/api/browse', {
        'cat': cat,
        'page': '$page',
        'genre': genre,
      });
      if (!mounted || token != s.seq) return;
      final parsed = BrowsePage.fromJson(json);
      // a fresh feed starts at the top (reload, pull-to-refresh, new genre)
      if (page == 1 && s.scroll.hasClients) s.scroll.jumpTo(0);
      setState(() {
        if (page == 1) s.groups.clear();
        s.groups.addAll(parsed.groups);
        s
          ..shownGenre = genre
          ..loaded = parsed.current
          ..pages = parsed.pageCount;
        if (parsed.genres.isNotEmpty) s.genres = parsed.genres;
      });
      // A short page (few tiles, big screen, narrow genre) never scrolls, so
      // the scroll trigger would never fire: keep loading until it can.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || cat != _cat || !s.scroll.hasClients) return;
        final pos = s.scroll.position;
        if (pos.maxScrollExtent - pos.pixels < _loadMoreThreshold) {
          unawaited(_loadMore(cat));
        }
      });
    } on ApiException catch (e) {
      if (!mounted || token != s.seq) return;
      AppScope.read(context).onLoadError(e);
      setState(() {
        s
          ..error = e
          ..errorPage = page;
      });
    } finally {
      if (mounted && token == s.seq) {
        setState(() {
          s
            ..busy = false
            ..fetching = 0;
        });
      }
    }
  }

  bool _onScroll(String cat, ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    final remaining = n.metrics.maxScrollExtent - n.metrics.pixels;
    if (remaining < _loadMoreThreshold) unawaited(_loadMore(cat));
    return false;
  }

  /// Pick a genre for the current tab (server-side filter); null = all.
  Future<void> _pickGenre() async {
    final s = _state[_cat]!;
    final choice = await showPicker<String>(
      context,
      title: 'Genre',
      children: (ctx, _) => [
        _genreTile(ctx, 'All genres', tag: null, active: s.genre),
        for (final g in s.genres)
          _genreTile(ctx, g.label, tag: g.tag, active: s.genre),
      ],
    );
    if (choice == null || !mounted) return;
    await _setGenre(choice.isEmpty ? null : choice);
  }

  Widget _genreTile(
    BuildContext context,
    String label, {
    required String? tag,
    required String? active,
  }) => ListTile(
    title: Text(label),
    subtitle: tag == null ? null : Text(tag),
    selected: tag == active,
    trailing: tag == active ? const Icon(Icons.check) : null,
    onTap: () => Navigator.pop(context, tag ?? ''),
  );

  Future<void> _setGenre(String? genre) async {
    final s = _state[_cat]!;
    if (genre == s.genre) return;
    s.genre = genre;
    await _refresh(_cat);
  }

  @override
  Widget build(BuildContext context) {
    final cur = _state[_cat]!;
    final genreLabel = cur.genreLabel;
    return Scaffold(
      appBar: AppBar(
        title: const Text('New on HeBits'),
        actions: [
          if (AppScope.of(context).can('search'))
            IconButton(
              tooltip: 'Search HeBits',
              icon: const Icon(Icons.search),
              onPressed: () => ShellNav.maybeOf(context)?.goTo('Search'),
            ),
          IconButton(
            tooltip: 'Reload',
            icon: const Icon(Icons.refresh),
            onPressed: () => _refresh(_cat),
          ),
          const SizedBox(width: Space.xs),
        ],
        bottom: FilterBar(
          children: [
            SegmentedButton<String>(
              segments: [
                for (final (id, label) in browseCats)
                  ButtonSegment(
                    value: id,
                    label: Text(label, maxLines: 1, softWrap: false),
                  ),
              ],
              selected: {_cat},
              showSelectedIcon: false,
              onSelectionChanged: (sel) {
                setState(() => _cat = sel.first);
                _ensureLoaded(_cat);
              },
            ),
            InputChip(
              tooltip: 'Filter by genre',
              avatar: const Icon(Icons.filter_list),
              label: Text(genreLabel ?? 'Genre'),
              selected: genreLabel != null,
              showCheckmark: false,
              isEnabled: cur.genres.isNotEmpty,
              onPressed: _pickGenre,
              onDeleted: genreLabel == null ? null : () => _setGenre(null),
              deleteButtonTooltipMessage: 'Show all genres',
            ),
            if (cur.groups.isNotEmpty)
              Text(
                '${cur.groups.length} titles${cur.hasMore ? '' : ' · all'}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
      body: IndexedStack(
        index: browseCats.indexWhere((c) => c.$1 == _cat),
        children: [
          for (final (id, _) in browseCats)
            TickerMode(
              enabled: id == _cat,
              child: _Feed(
                state: _state[id]!,
                onRefresh: () => _refresh(id, pulled: true),
                onRetryMore: () => _loadMore(id, retry: true),
                onScroll: (n) => _onScroll(id, n),
                onChanged: () => setState(favoriteMarksAreCurrent),
              ),
            ),
        ],
      ),
    );
  }
}

/// The body of one category tab.
class _Feed extends StatelessWidget {
  const _Feed({
    required this.state,
    required this.onRefresh,
    required this.onRetryMore,
    required this.onScroll,
    required this.onChanged,
  });
  final _CatState state;
  final RefreshCallback onRefresh;
  final VoidCallback onRetryMore;
  final bool Function(ScrollNotification) onScroll;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final s = state;
    final refreshing = s.busy && s.fetching == 1;
    return DataPane(
      loaded: s.loaded > 0,
      error: s.moreFailed ? null : s.error,
      onRefresh: onRefresh,
      busy: refreshing && !s.pulled,
      dimmed: refreshing && s.outdated,
      staleMessage: s.outdated
          ? "Couldn't load ${s.genreLabel ?? 'all genres'} — still showing "
                '${s.labelOf(s.shownGenre) ?? 'all genres'}'
          : null,
      skeleton: const SkeletonGrid(),
      empty: s.groups.isNotEmpty
          ? null
          : EmptyState(
              icon: Icons.inbox_outlined,
              title: s.shownGenre == null
                  ? 'HeBits had nothing new here.'
                  : 'Nothing in this genre.',
              actionLabel: 'Reload',
              onAction: onRefresh,
            ),
      builder: (context) => NotificationListener<ScrollNotification>(
        onNotification: onScroll,
        child: GroupGrid(
          groups: s.groups,
          controller: s.scroll,
          onChanged: onChanged,
          loadingTiles: s.busy && s.fetching > 1 ? 8 : 0,
          footer: _FeedEnd(state: s, onRetry: onRetryMore),
        ),
      ),
    );
  }
}

/// Below the last row: why the next page is missing, or that this is all.
class _FeedEnd extends StatelessWidget {
  const _FeedEnd({required this.state, required this.onRetry});
  final _CatState state;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (state.moreFailed) {
      return Column(
        children: [
          Semantics(
            container: true,
            liveRegion: true,
            child: Text(
              state.error!.message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
          const SizedBox(height: Space.sm),
          FilledButton.tonal(onPressed: onRetry, child: const Text('Retry')),
        ],
      );
    }
    if (state.hasMore) {
      final loading = state.busy && state.fetching > 1;
      return Semantics(
        container: true,
        liveRegion: loading,
        label: loading ? 'Loading more titles' : null,
        child: const SizedBox(height: 48), // scroll trigger
      );
    }
    return Padding(
      padding: const EdgeInsets.all(Space.lg),
      child: Text(
        "That's everything — ${state.groups.length} titles.",
        textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
