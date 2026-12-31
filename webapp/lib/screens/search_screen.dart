import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/models.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/widgets/add_flow.dart';
import 'package:qbit_web/widgets/common.dart';
import 'package:qbit_web/widgets/filter_bar.dart';
import 'package:qbit_web/widgets/group_grid.dart';

const searchFilters = [('a', 'All'), ('1', 'Movies'), ('2', 'Series')];

typedef _Request = ({String query, String cat, int page});

/// Search on HeBits. Results stay on screen while the next ones load. Nothing
/// is sent before the user submits: the tracker is not ours to hammer with
/// every keystroke.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen>
    with FavoriteMarks<SearchScreen> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  String _cat = 'a';
  SearchPage? _page;
  _Request? _shown; // what [_page] answers
  _Request? _last; // the newest request, answered or not
  bool _loading = false;
  bool _pulled = false;
  ApiException? _error;
  int _seq = 0; // only the newest request may touch the screen
  bool _opened = false;

  @override
  Iterable<Group> get markedGroups => _page?.groups ?? const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_opened || !TickerMode.valuesOf(context).enabled) return;
    _opened = true;
    // ready to type on the first visit
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _submit() {
    final query = _controller.text.trim();
    if (query.isEmpty) return;
    _focus.unfocus();
    unawaited(_run((query: query, cat: _cat, page: 1)));
  }

  void _setCat(String cat) {
    setState(() => _cat = cat);
    final last = _last;
    if (last != null) {
      unawaited(_run((query: last.query, cat: cat, page: 1)));
    }
  }

  void _clear() {
    _seq++; // whatever is on its way is not wanted any more
    _controller.clear();
    setState(() {
      _page = null;
      _shown = null;
      _last = null;
      _error = null;
      _loading = false;
    });
    _focus.requestFocus();
  }

  Future<void> _again({bool pulled = false}) async {
    final last = _last;
    if (last != null) await _run(last, pulled: pulled);
  }

  Future<void> _run(_Request request, {bool pulled = false}) async {
    final token = ++_seq;
    setState(() {
      _last = request;
      _loading = true;
      _pulled = pulled;
      _error = null;
    });
    try {
      final data = await AppScope.read(context).api.get('/api/search', {
        'q': request.query,
        'cat': request.cat,
        'page': '${request.page}',
      });
      if (!mounted || token != _seq) return;
      if (_scroll.hasClients) _scroll.jumpTo(0);
      setState(() {
        _page = SearchPage.fromJson(data);
        _shown = request;
      });
    } on ApiException catch (e) {
      if (!mounted || token != _seq) return;
      AppScope.read(context).onLoadError(e);
      setState(() => _error = e);
    } finally {
      if (mounted && token == _seq) setState(() => _loading = false);
    }
  }

  void _toPage(int page) {
    final shown = _shown;
    if (shown == null) return;
    unawaited(_run((query: shown.query, cat: shown.cat, page: page)));
  }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    final shown = _shown;
    final error = _error;
    final floats = PageAction.floats(context);
    final action = AppScope.of(context).can('add')
        ? PageAction(
            icon: Icons.add,
            label: 'Magnet / .torrent',
            onPressed: () => addManually(context),
          )
        : null;
    final pager = page == null || shown == null || page.pages < 2
        ? null
        : Pager(page: page.page, pages: page.pages, onPage: _toPage);
    // next to the filters while there is room for both, else on the page
    final pagerInBar =
        MediaQuery.sizeOf(context).width >=
        MediaQuery.textScalerOf(context).scale(Breakpoints.compact);
    return Scaffold(
      appBar: AppBar(
        excludeHeaderSemantics: true, // a search field is no heading
        toolbarHeight: 72,
        titleSpacing: Space.lg,
        title: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: _SearchField(
            controller: _controller,
            focusNode: _focus,
            onSubmit: _submit,
            onClear: _clear,
          ),
        ),
        actions: [
          if (action != null && !floats) ...[
            action,
            const SizedBox(width: Space.lg),
          ],
        ],
        bottom: FilterBar(
          children: [
            SegmentedButton<String>(
              segments: [
                for (final (id, label) in searchFilters)
                  ButtonSegment(
                    value: id,
                    label: Text(label, maxLines: 1, softWrap: false),
                  ),
              ],
              selected: {_cat},
              showSelectedIcon: false,
              onSelectionChanged: (s) => _setCat(s.first),
            ),
            if (pagerInBar) ?pager,
          ],
        ),
      ),
      floatingActionButton: floats ? action : null,
      body: _last == null
          ? const _Intro()
          : DataPane(
              loaded: page != null,
              error: error,
              onRefresh: () => _again(pulled: true),
              busy: _loading && !_pulled,
              dimmed: _loading && !_pulled,
              staleMessage: error == null || page == null
                  ? null
                  : '${error.message} Still showing “${page.query}”.',
              skeleton: const SkeletonGrid(),
              empty: page == null || page.groups.isNotEmpty
                  ? null
                  : EmptyState(
                      icon: Icons.search_off,
                      title: 'No results on HeBits for “${page.query}”.',
                      message: shown?.cat == 'a'
                          ? 'Check the spelling, or try the other language.'
                          : 'Only one category was searched.',
                      actionLabel: 'Search all',
                      onAction: shown?.cat == 'a' ? null : () => _setCat('a'),
                    ),
              builder: (context) => GroupGrid(
                groups: page!.groups,
                controller: _scroll,
                showCategory: true,
                header: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: Space.md,
                  children: [
                    Semantics(
                      container: true,
                      header: true,
                      liveRegion: true,
                      child: Text(
                        'Results for “${page.query}”',
                        semanticsLabel: page.pages < 2
                            ? null
                            : 'Results for “${page.query}”, '
                                  'page ${page.page} of ${page.pages}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    if (!pagerInBar) ?pager,
                  ],
                ),
                // at the end of a page the pager may be out of sight
                footer: page.page >= page.pages
                    ? null
                    : Center(
                        child: FilledButton.tonal(
                          onPressed: () => _toPage(page.page + 1),
                          child: const Text('Next page'),
                        ),
                      ),
                onChanged: () => setState(favoriteMarksAreCurrent),
              ),
            ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.focusNode,
    required this.onSubmit,
    required this.onClear,
  });
  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onSubmit;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller,
    // the hint is gone as soon as there is text; this name stays
    builder: (context, value, _) => Semantics(
      label: 'Search HeBits',
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => onSubmit(),
        decoration: InputDecoration(
          hintText: 'Search HeBits…',
          prefixIcon: IconButton(
            tooltip: 'Start search',
            icon: const Icon(Icons.search),
            onPressed: onSubmit,
          ),
          suffixIcon: value.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.clear),
                  onPressed: onClear,
                ),
        ),
      ),
    ),
  );
}

/// Before the first search: what to do, and what the marks on posters mean.
class _Intro extends StatelessWidget {
  const _Intro();

  static const List<(IconData?, String, String)> _legend = [
    (null, 'Free', 'Freeleech'),
    (Icons.cloud_done_outlined, '', 'Snatched on HeBits'),
    (Icons.check_circle, '', 'Downloaded'),
    (Icons.downloading, '', 'Downloading'),
    (Icons.history, '', 'Added before'),
    (Icons.star, '', 'Favorite'),
    (Icons.bolt, '', 'Favorite, auto-added'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.fromLTRB(
          Space.lg,
          Space.lg,
          Space.lg,
          Space.fabClearance,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            children: [
              const EmptyState(
                announce: false,
                icon: Icons.travel_explore,
                title: 'Find a movie or a series',
                message: 'Type its name in English or Hebrew, like “fauda”.',
              ),
              Semantics(
                container: true,
                header: true,
                child: Text(
                  'Marks on posters',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: Space.md),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: Space.lg,
                runSpacing: Space.md,
                children: [
                  for (final (icon, text, meaning) in _legend)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: Space.sm,
                      children: [
                        Mark(text, icon: icon),
                        Flexible(
                          child: Text(
                            meaning,
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
