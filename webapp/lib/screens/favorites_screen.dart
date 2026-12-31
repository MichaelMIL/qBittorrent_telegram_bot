import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/main.dart';
import 'package:qbit_web/models.dart';
import 'package:qbit_web/screens/activity_screen.dart';
import 'package:qbit_web/screens/group_screen.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/widgets/add_flow.dart';
import 'package:qbit_web/widgets/common.dart';
import 'package:qbit_web/widgets/polling.dart';
import 'package:qbit_web/widgets/release_row.dart';
import 'package:qbit_web/widgets/sheets.dart';

/// Starred series: open, toggle auto-add, set/edit the default, remove, and
/// check all of them for new episodes right now.
class FavoritesScreen extends StatefulWidget {
  const FavoritesScreen({super.key});

  @override
  State<FavoritesScreen> createState() => _FavoritesScreenState();
}

class _FavoritesScreenState extends State<FavoritesScreen>
    with VisiblePolling<FavoritesScreen> {
  List<Favorite>? _items;
  ApiException? _error;
  bool _busy = false;
  bool _checking = false;
  String? _opening;
  int _seq = 0; // only the newest answer may touch the list
  int? _revision;

  /// Switches the user has flipped and the server has not confirmed, by gid.
  final Map<String, bool> _pending = {};

  // coming back to the tab reloads at once; while it stays open only the
  // server's own episode check can change something
  @override
  Duration get pollInterval => const Duration(minutes: 1);

  @override
  Future<void> poll() => _load();

  @override
  void didChangeDependencies() {
    // starred or unstarred elsewhere while this tab is showing
    final revision = AppScope.of(context).favoritesRevision;
    final changed = _revision != null && _revision != revision;
    _revision = revision;
    if (changed && _items != null) unawaited(_load());
    super.didChangeDependencies();
  }

  Future<void> _load({bool byUser = false}) async {
    final token = ++_seq;
    if (byUser) setState(() => _busy = true);
    try {
      final data = await AppScope.read(context).api.get('/api/favorites');
      if (!mounted || token != _seq) return;
      setState(() {
        _items = [
          for (final f in jsonList(data['favorites'])) Favorite.fromJson(f),
        ];
        _error = null;
        _busy = false;
      });
    } on ApiException catch (e) {
      if (!mounted || token != _seq) return;
      AppScope.read(context).onLoadError(e);
      setState(() {
        _error = e;
        _busy = false;
      });
    }
  }

  Future<void> _open(Favorite f) async {
    if (_opening != null) return;
    setState(() => _opening = f.gid);
    final data = await guard(
      context,
      () => AppScope.read(
        context,
      ).api.get('/api/group', {'gid': f.gid, 'q': f.query}),
    );
    if (!mounted) return;
    setState(() => _opening = null);
    if (data == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GroupScreen(group: Group.fromJson(data)),
      ),
    );
  }

  Future<void> _toggleAuto(Favorite f, {required bool on}) async {
    if (_pending.containsKey(f.gid)) return;
    final def = f.seriesDefault;
    if (on && (def == null || def.category.isEmpty)) {
      return _setUpAuto(f);
    }
    final api = AppScope.read(context).api;
    // flip at once; a refusal flips it back
    setState(() => _pending[f.gid] = on);
    final ok = await guard(
      context,
      () => api.patch('/api/favorites/${f.gid}', {'auto': on}),
    );
    if (!mounted) return;
    setState(() {
      _pending.remove(f.gid);
      if (ok == null) return;
      for (final item in _items ?? const <Favorite>[]) {
        if (item.gid == f.gid) item.auto = on;
      }
    });
    if (ok == null) return;
    showSnack(
      context,
      on
          ? 'Auto-add on: ${def!.label}'
          : "Auto-add off — you'll just be notified.",
    );
    AppScope.read(context).bumpFavorites(); // the bolts on posters too
  }

  /// Auto-add needs to know where episodes go: walk through that right here.
  Future<void> _setUpAuto(Favorite f) async {
    final go = await confirm(
      context,
      title: 'Auto-add ${f.name}',
      body:
          'This series needs a default (tag, category, resolution) before its '
          'episodes can be auto-added. Set one now?',
      yes: 'Set default',
    );
    if (!go || !mounted) return;
    await runDefaultWizard(context, gid: f.gid, name: f.name, enableAuto: true);
    if (mounted) AppScope.read(context).bumpFavorites();
  }

  Future<void> _menu(Favorite f) async {
    final hasDefault = f.seriesDefault != null;
    final action = await showPicker<String>(
      context,
      title: f.name,
      subtitle: f.lastEpLabel == null
          ? null
          : 'Newest known episode: ${f.lastEpLabel}',
      children: (ctx, _) => [
        ListTile(
          leading: const Icon(Icons.push_pin_outlined),
          title: Text(hasDefault ? 'Edit default' : 'Set default'),
          subtitle: Text(f.seriesDefault?.label ?? 'Not set'),
          onTap: () => Navigator.pop(ctx, 'default'),
        ),
        if (hasDefault)
          ListTile(
            leading: const Icon(Icons.layers_clear_outlined),
            title: const Text('Forget default'),
            subtitle: f.auto ? const Text('Also turns auto-add off') : null,
            onTap: () => Navigator.pop(ctx, 'forget'),
          ),
        ListTile(
          leading: Icon(
            Icons.delete_outline,
            color: Theme.of(ctx).colorScheme.error,
          ),
          title: const Text('Remove from favorites'),
          textColor: Theme.of(ctx).colorScheme.error,
          onTap: () => Navigator.pop(ctx, 'remove'),
        ),
      ],
    );
    if (action == null || !mounted) return;
    final state = AppScope.read(context);
    switch (action) {
      case 'default':
        await runDefaultWizard(
          context,
          gid: f.gid,
          name: f.name,
          current: f.seriesDefault,
        );
      case 'forget':
        final ok = await guard(
          context,
          () => state.api.delete('/api/defaults/${f.gid}'),
        );
        if (ok != null && mounted) {
          showSnack(context, 'Default forgotten, auto-add is off.');
        }
      case 'remove':
        final ok = await guard(
          context,
          () => state.api.delete('/api/favorites/${f.gid}'),
        );
        if (ok != null) {
          state.bumpFavorites(); // reloads this list too
          if (mounted) showSnack(context, 'Removed ${f.name}');
        }
        unawaited(state.refreshStatus());
        return;
    }
    state.bumpFavorites(); // forgetting a default turns auto-add off
    unawaited(state.refreshStatus());
  }

  Future<void> _check() async {
    setState(() => _checking = true);
    final data = await guard(
      context,
      () => AppScope.read(context).api.post('/api/favorites/check'),
    );
    if (!mounted) return;
    setState(() => _checking = false);
    if (data == null) return;
    final found = jsonList(data['notifications']).length;
    unawaited(AppScope.read(context).refreshStatus());
    unawaited(_load());
    if (found == 0) {
      showSnack(context, 'No new episodes for your favorites.');
      return;
    }
    showSnack(
      context,
      found == 1
          ? 'One series has new episodes.'
          : '$found series have new episodes.',
    );
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const ActivityScreen(standalone: true),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final floats = PageAction.floats(context);
    final action = items == null || items.isEmpty
        ? null
        : PageAction(
            icon: Icons.new_releases_outlined,
            label: _checking ? 'Checking…' : 'Check episodes',
            busy: _checking,
            onPressed: _checking ? null : _check,
          );
    return Scaffold(
      appBar: ContentAppBar(
        maxWidth: 1160,
        title: const Text('Favorites'),
        actions: [
          if (action != null && !floats) action,
          IconButton(
            tooltip: 'Reload',
            icon: const Icon(Icons.refresh),
            onPressed: () => _load(byUser: true),
          ),
          const SizedBox(width: Space.xs),
        ],
      ),
      floatingActionButton: floats ? action : null,
      body: DataPane(
        loaded: items != null,
        error: _error,
        busy: _busy,
        onRefresh: _load,
        skeleton: const SkeletonCards(card: _FavoriteSkeleton()),
        empty: items == null || items.isNotEmpty
            ? null
            : EmptyState(
                icon: Icons.star_border,
                title: 'No favorites yet',
                message:
                    'Open a series and add it to your favorites to hear about '
                    'new episodes, or have them added for you.',
                actionLabel: 'Browse series',
                onAction: AppScope.of(context).can('browse')
                    ? () => ShellNav.maybeOf(context)?.goTo('Browse')
                    : null,
              ),
        builder: (context) => CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverContentWidth(
              maxWidth: 1160,
              padding: EdgeInsets.fromLTRB(
                Space.lg,
                Space.sm,
                Space.lg,
                floats ? Space.fabClearance : Space.xxl,
              ),
              sliver: SliverCardGrid(
                itemCount: items!.length,
                itemBuilder: (_, i) => FavoriteCard(
                  key: ValueKey(items[i].gid),
                  favorite: items[i],
                  auto: _pending[items[i].gid] ?? items[i].auto,
                  opening: _opening == items[i].gid,
                  onOpen: () => _open(items[i]),
                  onAuto: (on) => _toggleAuto(items[i], on: on),
                  onMenu: () => _menu(items[i]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Placeholder with the lines and the switch of a [FavoriteCard].
class _FavoriteSkeleton extends StatelessWidget {
  const _FavoriteSkeleton();

  @override
  Widget build(BuildContext context) => const Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: EdgeInsets.all(Space.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.md,
          children: [
            SkeletonBox(width: 180, height: 16),
            SkeletonBox(width: 130, height: 10),
            SkeletonBox(width: 200, height: 10),
          ],
        ),
      ),
      Divider(),
      Padding(
        padding: EdgeInsets.symmetric(horizontal: Space.lg, vertical: Space.md),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            SkeletonBox(width: 150),
            SkeletonBox(width: 52, height: 32, radius: Radii.pill),
          ],
        ),
      ),
    ],
  );
}

/// One starred series: newest episode, what new ones are added with, and the
/// auto-add switch.
class FavoriteCard extends StatelessWidget {
  const FavoriteCard({
    required this.favorite,
    required this.auto,
    required this.opening,
    required this.onOpen,
    required this.onAuto,
    required this.onMenu,
    super.key,
  });
  final Favorite favorite;

  /// What the switch shows; ahead of [favorite] while a change is on its way.
  final bool auto;
  final bool opening;
  final VoidCallback onOpen;
  final ValueChanged<bool> onAuto;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final f = favorite;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final def = f.seriesDefault;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Semantics(
            container: true,
            button: true,
            child: FocusRing(
              radius: Radii.md,
              builder: (context, node) => InkWell(
                focusNode: node,
                onTap: onOpen,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    Space.lg,
                    Space.sm,
                    Space.xs,
                    Space.md,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: Space.sm),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: Space.xs,
                            children: [
                              TitleText(
                                f.name,
                                style: theme.textTheme.titleMedium,
                              ),
                              if (f.lastEpLabel != null)
                                Text(
                                  'Newest episode ${f.lastEpLabel}',
                                  style: muted,
                                ),
                              if (def != null)
                                DefaultSummary(def, style: muted)
                              else
                                Text('No default yet', style: muted),
                            ],
                          ),
                        ),
                      ),
                      if (opening)
                        const Padding(
                          padding: EdgeInsets.all(14),
                          child: SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              semanticsLabel: 'Opening',
                            ),
                          ),
                        )
                      else
                        IconButton(
                          tooltip: 'More for ${f.name}',
                          icon: const Icon(Icons.more_vert),
                          onPressed: onMenu,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Column(
            children: [
              const Divider(),
              _AutoSwitch(name: f.name, value: auto, onChanged: onAuto),
            ],
          ),
        ],
      ),
    );
  }
}

/// Whether new episodes of the series called [name] are added by themselves.
///
/// Not a `SwitchListTile`: a `ListTile` ignores its icon and switch when it
/// tells the grid how tall it wants to be, and overflows once the text wraps.
class _AutoSwitch extends StatelessWidget {
  const _AutoSwitch({
    required this.name,
    required this.value,
    required this.onChanged,
  });
  final String name;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return MergeSemantics(
      child: FocusRing(
        radius: Radii.md,
        builder: (context, node) => InkWell(
          focusNode: node,
          onTap: () => onChanged(!value),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.lg,
              vertical: Space.sm,
            ),
            child: Row(
              spacing: Space.lg,
              children: [
                Icon(
                  value ? Icons.bolt : Icons.notifications_none,
                  color: value ? scheme.primary : scheme.onSurfaceVariant,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Auto-add new episodes',
                        semanticsLabel: 'Auto-add new episodes of $name',
                        style: theme.textTheme.bodyMedium,
                      ),
                      Text(
                        value
                            ? 'Added with the default above'
                            : 'Only notify me',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                // the row is the one stop for the keyboard
                ExcludeFocus(
                  child: Switch(value: value, onChanged: onChanged),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
