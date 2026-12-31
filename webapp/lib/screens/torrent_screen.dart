import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/format.dart';
import 'package:qbit_web/models.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/torrent_state.dart';
import 'package:qbit_web/widgets/add_flow.dart';
import 'package:qbit_web/widgets/common.dart';
import 'package:qbit_web/widgets/page_title.dart';
import 'package:qbit_web/widgets/polling.dart';
import 'package:qbit_web/widgets/sheets.dart';

const double _maxWidth = 1120;

/// One torrent: live progress and speeds, pause/resume, tags, category,
/// removal.
class TorrentScreen extends StatefulWidget {
  const TorrentScreen({required this.hash, super.key});
  final String hash;

  @override
  State<TorrentScreen> createState() => _TorrentScreenState();
}

class _TorrentScreenState extends State<TorrentScreen>
    with VisiblePolling<TorrentScreen> {
  Torrent? _t;
  ApiException? _error;
  bool _gone = false;
  bool _over = false; // removed or refused: asking again changes nothing
  int _seq = 0; // stale-response guard, also bumped by edits

  @override
  Duration get pollInterval => const Duration(seconds: 3);

  @override
  Future<void> poll() => _load();

  Future<void> _load() async {
    if (_over) return;
    final state = AppScope.read(context);
    final token = ++_seq;
    final asOf = state.toggles.clock;
    try {
      final data = await state.api.get('/api/torrents/${widget.hash}');
      if (!mounted || token != _seq) return;
      final t = Torrent.fromJson(data);
      state.toggles.reconcile(t, asOf: asOf);
      setState(() {
        _t = t;
        _error = null;
      });
    } on ApiException catch (e) {
      if (!mounted || token != _seq) return;
      state.onLoadError(e);
      setState(() {
        _error = e;
        _gone = e.status == 404;
        _over = _gone || e.forbidden;
        if (e.forbidden) _t = null; // no longer this login's to see
      });
    }
  }

  void _retry() {
    setState(() => _error = null);
    _over = false;
    restartPolling();
  }

  Future<void> _toggle(Torrent t) async {
    await guard<void>(context, () => AppScope.read(context).toggles.toggle(t));
    if (mounted) unawaited(_load());
  }

  Future<void> _setTag(String tag, {required bool on}) async {
    final api = AppScope.read(context).api;
    final data = await guard(
      context,
      () => api.post('/api/torrents/${widget.hash}/tags', {
        if (on) 'add': [tag] else 'remove': [tag],
      }),
    );
    if (data == null || !mounted) return;
    _seq++; // a poll already under way would bring the old tags back
    setState(() => _t = Torrent.fromJson(data));
  }

  Future<void> _newTag() async {
    final name = await promptText(context, title: 'New tag', hint: 'Tag name');
    final tag = name?.replaceAll(',', ' ').trim() ?? '';
    if (tag.isNotEmpty) await _setTag(tag, on: true);
  }

  Future<void> _editTags() async {
    final api = AppScope.read(context).api;
    final tags = await guard(
      context,
      () async => stringList((await api.get('/api/tags'))['tags']),
    );
    if (tags == null || !mounted) return;
    final create = await showPicker<bool>(
      context,
      title: 'Tags',
      children: (ctx, setSheet) => [
        for (final tag in tags)
          CheckboxListTile(
            title: Text(tag),
            value: _t?.tags.contains(tag) ?? false,
            onChanged: (v) async {
              await _setTag(tag, on: v ?? false);
              if (ctx.mounted) setSheet(() {});
            },
          ),
        ListTile(
          leading: const Icon(Icons.add),
          title: const Text('New tag…'),
          onTap: () => Navigator.pop(ctx, true),
        ),
      ],
    );
    if ((create ?? false) && mounted) await _newTag();
  }

  Future<void> _editCategory() async {
    final c = await pickCategory(
      context,
      current: _t?.category,
      title: 'Category',
    );
    if (c == null || !mounted) return;
    final api = AppScope.read(context).api;
    final ok = await guard(
      context,
      () => api.post('/api/torrents/${widget.hash}/category', {
        'category': c.isEmpty ? null : c,
      }),
    );
    if (ok == null || !mounted) return;
    showSnack(
      context,
      c.isEmpty ? 'Category cleared' : 'Category set to “$c”',
    );
    unawaited(_load());
  }

  Future<void> _remove(Torrent t) async {
    final files = await showDialog<bool>(
      context: context,
      builder: (_) => _RemoveDialog(name: t.name),
    );
    if (files == null || !mounted) return;
    final api = AppScope.read(context).api;
    final res = await guard(
      context,
      () => api.delete('/api/torrents/${widget.hash}', {'files': '$files'}),
    );
    if (res == null || !mounted) return;
    _over = true;
    showSnack(
      context,
      '${res['name']} removed${files ? ', files deleted' : ' (files kept)'}.',
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final toggles = AppScope.of(context).toggles;
    return PageTitle(
      title: _t?.name ?? 'Torrent',
      child: Scaffold(
        appBar: const ContentAppBar(
          maxWidth: _maxWidth,
          title: Text('Torrent'),
        ),
        body: ListenableBuilder(
          listenable: toggles,
          builder: (context, _) => _body(context),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final t = _t;
    final error = _error;
    if (_gone) {
      return EmptyState(
        icon: Icons.search_off,
        title: 'This torrent is gone',
        message: 'It is no longer in qBittorrent.',
        actionLabel: 'Back',
        onAction: () => Navigator.of(context).pop(),
      );
    }
    if (t == null) {
      return error == null
          ? const _Skeleton()
          : ErrorState(
              title: error.title,
              message: error.message,
              onRetry: _retry,
            );
    }
    final toggles = AppScope.read(context).toggles;
    final header = _Header(
      torrent: t,
      state: toggles.stateOf(t),
      paused: toggles.pausedOf(t),
      onToggle: () => _toggle(t),
      onRemove: () => _remove(t),
    );
    final stats = _Stats(torrent: t, paused: toggles.pausedOf(t));
    final labels = _Labels(
      torrent: t,
      onCategory: _editCategory,
      onTags: _editTags,
    );
    final facts = _Facts(torrent: t);

    return Column(
      children: [
        if (error != null) StaleBanner(onRetry: _load),
        Expanded(
          child: ContentWidth(
            maxWidth: _maxWidth,
            padding: const EdgeInsets.all(Space.lg),
            builder: (context, padding) => LayoutBuilder(
              builder: (context, box) {
                final twoColumns =
                    box.maxWidth >= Breakpoints.medium &&
                    MediaQuery.textScalerOf(context).scale(1) < 1.5;
                return ListView(
                  padding: padding,
                  children: twoColumns
                      ? [
                          header,
                          const SizedBox(height: Space.lg),
                          stats,
                          const SizedBox(height: Space.lg),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: labels),
                              const SizedBox(width: Space.lg),
                              Expanded(child: facts),
                            ],
                          ),
                        ]
                      : [
                          header,
                          const SizedBox(height: Space.lg),
                          stats,
                          const SizedBox(height: Space.lg),
                          labels,
                          const SizedBox(height: Space.lg),
                          facts,
                        ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// Card with an optional heading, the building block of this screen.
class _Section extends StatelessWidget {
  const _Section({required this.child, this.title});
  final String? title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null) ...[
            Semantics(
              header: true,
              child: Text(
                title!,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: Space.md),
          ],
          child,
        ],
      ),
    ),
  );
}

class _Header extends StatelessWidget {
  const _Header({
    required this.torrent,
    required this.state,
    required this.paused,
    required this.onToggle,
    required this.onRemove,
  });
  final Torrent torrent;
  final String state;
  final bool paused;
  final VoidCallback onToggle;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = torrent;
    final tone = TorrentStateInfo.of(state).group.tone(context);
    final transferring = !paused && !t.done && t.dlspeed > 0;
    final danger = theme.colorScheme.error;
    return _Section(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TitleText(t.name, style: theme.textTheme.titleLarge),
          const SizedBox(height: Space.md),
          Align(
            alignment: Alignment.centerLeft,
            child: StateChip(state),
          ),
          const SizedBox(height: Space.lg),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: Space.lg,
            runSpacing: Space.xs,
            children: [
              Text(
                fmtPercent(t.progress),
                style: theme.textTheme.displaySmall?.tabular.copyWith(
                  color: tone.color,
                ),
              ),
              Text(
                [
                  if (t.done)
                    fmtSize(t.size)
                  else
                    '${fmtSize(t.size * t.progress)} of ${fmtSize(t.size)}',
                  if (transferring) '${fmtEta(t.eta)} left',
                ].join(' · '),
                style: theme.textTheme.bodyMedium?.tabular.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: Space.sm),
          AnimatedProgressBar.torrent(
            state: state,
            value: t.progress,
            height: 10,
          ),
          const SizedBox(height: Space.lg),
          Wrap(
            spacing: Space.md,
            runSpacing: Space.sm,
            children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(128, 48),
                ),
                icon: Icon(paused ? Icons.play_arrow : Icons.pause),
                label: Text(paused ? 'Resume' : 'Pause'),
                onPressed: onToggle,
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  foregroundColor: danger,
                  side: BorderSide(color: danger.withValues(alpha: 0.5)),
                ),
                icon: const Icon(Icons.delete_outline),
                label: const Text('Remove…'),
                onPressed: onRemove,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Stats extends StatelessWidget {
  const _Stats({required this.torrent, required this.paused});
  final Torrent torrent;
  final bool paused;

  @override
  Widget build(BuildContext context) {
    final t = torrent;
    final colors = context.appColors;
    final down = paused ? 0 : t.dlspeed;
    final up = paused ? 0 : t.upspeed;
    final tiles = [
      _Stat(
        Icons.arrow_downward,
        'Download',
        fmtSpeed(down),
        color: down > 0 ? colors.downloading.color : null,
      ),
      _Stat(
        Icons.arrow_upward,
        'Upload',
        fmtSpeed(up),
        color: up > 0 ? colors.complete.color : null,
      ),
      _Stat(
        Icons.schedule,
        'Time left',
        t.done
            ? 'Done'
            : down > 0
            ? fmtEta(t.eta)
            : '–',
      ),
      _Stat(Icons.swap_vert, 'Ratio', t.ratio.toStringAsFixed(2)),
      _Stat(Icons.download_outlined, 'Downloaded', fmtSize(t.downloaded)),
      _Stat(Icons.upload_outlined, 'Uploaded', fmtSize(t.uploaded)),
      _Stat(Icons.cloud_upload_outlined, 'Seeds', '${t.numSeeds}'),
      _Stat(Icons.people_outline, 'Leechers', '${t.numLeechs}'),
    ];
    return _Section(
      title: 'Transfer',
      child: LayoutBuilder(
        builder: (context, box) {
          final least = MediaQuery.textScalerOf(context).scale(132);
          // only divisors of 8, or the last row would have holes
          final fitting = [8, 4, 2, 1].firstWhere(
            (n) => n == 1 || box.maxWidth >= least * n,
          );
          return Column(
            spacing: Space.lg,
            children: [
              for (var i = 0; i < tiles.length; i += fitting)
                Row(
                  children: [
                    for (final tile in tiles.skip(i).take(fitting))
                      Expanded(child: tile),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.icon, this.label, this.value, {this.color});
  final IconData icon;
  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconText(
            icon,
            label,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: theme.textTheme.titleMedium?.tabular.copyWith(color: color),
          ),
        ],
      ),
    );
  }
}

class _Labels extends StatelessWidget {
  const _Labels({
    required this.torrent,
    required this.onCategory,
    required this.onTags,
  });
  final Torrent torrent;
  final VoidCallback onCategory;
  final VoidCallback onTags;

  @override
  Widget build(BuildContext context) {
    final t = torrent;
    Widget group(String label, List<Widget> chips) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: Space.xs),
        Wrap(spacing: Space.sm, runSpacing: Space.xs, children: chips),
      ],
    );
    return _Section(
      title: 'Organize',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          group('Category', [
            ActionChip(
              avatar: Icon(
                t.category.isEmpty ? Icons.add : Icons.folder_outlined,
                size: 18,
              ),
              label: Text(t.category.isEmpty ? 'Set category' : t.category),
              tooltip: 'Change category',
              onPressed: onCategory,
            ),
          ]),
          const SizedBox(height: Space.md),
          group('Tags', [
            for (final tag in t.tags)
              ActionChip(
                avatar: const Icon(Icons.label_outline, size: 18),
                label: Text(tag),
                tooltip: 'Change tags',
                onPressed: onTags,
              ),
            ActionChip(
              avatar: Icon(t.tags.isEmpty ? Icons.add : Icons.edit, size: 18),
              label: Text(t.tags.isEmpty ? 'Add tags' : 'Edit'),
              tooltip: 'Change tags',
              onPressed: onTags,
            ),
          ]),
        ],
      ),
    );
  }
}

class _Facts extends StatelessWidget {
  const _Facts({required this.torrent});
  final Torrent torrent;

  @override
  Widget build(BuildContext context) {
    final t = torrent;
    final theme = Theme.of(context);
    String date(int seconds) =>
        fmtDateTime(DateTime.fromMillisecondsSinceEpoch(seconds * 1000));
    final rows = [
      ('Added', date(t.addedOn)),
      if (t.completionOn > 0) ('Completed', date(t.completionOn)),
      if (t.savePath.isNotEmpty) ('Saved in', t.savePath),
      ('Hash', t.hash),
      // unlike the chip above: exactly what qBittorrent says
      if (t.state.isNotEmpty) ('qBittorrent state', t.state),
    ];
    return _Section(
      title: 'Details',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Space.md,
        children: [
          for (final (label, value) in rows)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                SelectableText(value, style: theme.textTheme.bodyMedium),
              ],
            ),
        ],
      ),
    );
  }
}

/// Pops true (with files) or false (torrent only); null = cancelled.
class _RemoveDialog extends StatefulWidget {
  const _RemoveDialog({required this.name});
  final String name;

  @override
  State<_RemoveDialog> createState() => _RemoveDialogState();
}

class _RemoveDialogState extends State<_RemoveDialog> {
  bool _files = false;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Remove this torrent?'),
    scrollable: true,
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TitleText(widget.name, maxLines: 3),
          const SizedBox(height: Space.md),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Also delete the downloaded files'),
            subtitle: const Text('This cannot be undone'),
            value: _files,
            onChanged: (v) => setState(() => _files = v ?? false),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        style: dangerButtonStyle(context),
        onPressed: () => Navigator.pop(context, _files),
        child: Text(_files ? 'Remove and delete files' : 'Remove'),
      ),
    ],
  );
}

/// The header and transfer cards, while the first answer is on its way.
class _Skeleton extends StatelessWidget {
  const _Skeleton();

  @override
  Widget build(BuildContext context) => Shimmer(
    child: ContentWidth(
      maxWidth: _maxWidth,
      padding: const EdgeInsets.all(Space.lg),
      builder: (_, padding) => ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: padding,
        children: const [
          SkeletonBox(height: 230, radius: Radii.md),
          SizedBox(height: Space.lg),
          SkeletonBox(height: 200, radius: Radii.md),
        ],
      ),
    ),
  );
}
