import 'dart:async';

import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/format.dart';
import 'package:qbit_web/models.dart';
import 'package:qbit_web/screens/group_screen.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/widgets/add_flow.dart';
import 'package:qbit_web/widgets/common.dart';
import 'package:qbit_web/widgets/page_title.dart';
import 'package:qbit_web/widgets/polling.dart';
import 'package:qbit_web/widgets/release_row.dart';

/// Notification feed: everything the bot would have messaged — new episodes
/// (with one add button per release), auto-adds, completion pings (with a
/// Scan Plex button), stuck/error alerts, Plex scans.
class ActivityScreen extends StatefulWidget {
  const ActivityScreen({super.key, this.standalone = false});
  final bool standalone; // pushed as its own route (shows a back button)

  @override
  State<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends State<ActivityScreen>
    with VisiblePolling<ActivityScreen> {
  List<Event>? _events;
  ApiException? _error;
  bool _busy = false;
  int _seq = 0; // only the newest answer may touch the list

  /// Dismissed here; an answer sent before the server knew must not bring one
  /// back.
  final Set<int> _dismissed = {};

  @override
  Duration get pollInterval => const Duration(seconds: 20);

  @override
  Future<void> poll() => _load();

  Future<void> _load({bool byUser = false}) async {
    final token = ++_seq;
    if (byUser) setState(() => _busy = true);
    try {
      final data = await AppScope.read(context).api.get('/api/events');
      if (!mounted || token != _seq) return;
      setState(() {
        _events = [
          for (final e in jsonList(data['events'])) Event.fromJson(e),
        ]..removeWhere((e) => _dismissed.contains(e.id));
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

  Future<void> _markAllRead() async {
    final state = AppScope.read(context);
    await guard(context, () => state.api.post('/api/events/read', {}));
    if (mounted) await _load();
    unawaited(state.refreshStatus());
  }

  Future<void> _dismiss(Event e) async {
    final state = AppScope.read(context);
    setState(() {
      _dismissed.add(e.id);
      _events?.remove(e);
    });
    final ok = await guard(
      context,
      () => state.api.delete('/api/events/${e.id}'),
    );
    if (ok == null && mounted) {
      _dismissed.remove(e.id);
      await _load(); // it is still there: show it again
    }
    unawaited(state.refreshStatus());
  }

  Future<void> _scanPlex() async {
    final state = AppScope.read(context);
    final data = await guard(
      context,
      () => state.api.post('/api/plex/scan', {'all': true}),
    );
    if (data != null && mounted) {
      final names = [
        for (final s in jsonList(data['scanning']))
          PlexSection.fromJson(s).label,
      ];
      showSnack(context, 'Plex is scanning ${names.join(', ')}…');
    }
  }

  Future<void> _openSeries(Event e) async {
    final data = await guard(
      context,
      () => AppScope.read(context).api.get('/api/group', {'gid': e.gid}),
    );
    if (data == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GroupScreen(group: Group.fromJson(data)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final events = _events;
    final unread = events?.any((e) => !e.read) ?? false;
    final screen = Scaffold(
      appBar: ContentAppBar(
        maxWidth: 1040,
        title: const Text('Activity'),
        actions: [
          if (unread)
            TextButton.icon(
              icon: const Icon(Icons.done_all),
              label: const Text('Mark all read'),
              onPressed: _markAllRead,
            ),
          IconButton(
            tooltip: 'Reload',
            icon: const Icon(Icons.refresh),
            onPressed: () => _load(byUser: true),
          ),
          const SizedBox(width: Space.xs),
        ],
      ),
      body: DataPane(
        loaded: events != null,
        error: _error,
        busy: _busy,
        onRefresh: _load,
        skeleton: const SkeletonList(maxWidth: 1040),
        empty: events == null || events.isNotEmpty
            ? null
            : const EmptyState(
                icon: Icons.notifications_none,
                title: 'Nothing yet',
                message:
                    'New episodes of your favorites, finished downloads and '
                    'warnings about stuck ones show up here (and in Telegram, '
                    'if the bot runs).',
              ),
        builder: (context) => _Timeline(
          events: events!,
          cardFor: (e) => EventCard(
            event: e,
            onScanPlex: _scanPlex,
            onOpenSeries: e.gid.isEmpty ? null : () => _openSeries(e),
            onDismiss: () => _dismiss(e),
          ),
          onDismiss: _dismiss,
        ),
      ),
    );
    return widget.standalone
        ? PageTitle(title: 'Activity', child: screen)
        : screen;
  }
}

/// 'Today', 'Yesterday', 'Friday', or the date for anything older.
String dayLabel(DateTime day, DateTime now) {
  final date = DateTime.utc(day.year, day.month, day.day);
  final today = DateTime.utc(now.year, now.month, now.day);
  return switch (today.difference(date).inDays) {
    0 => 'Today',
    1 => 'Yesterday',
    > 1 && < 7 => DateFormat.EEEE().format(date),
    _ when date.year == today.year => DateFormat('d MMMM').format(date),
    _ => DateFormat('d MMMM y').format(date),
  };
}

/// Events under a heading per day: beside the cards (and staying in view while
/// they scroll) on wide panes, above them on narrow ones.
class _Timeline extends StatelessWidget {
  const _Timeline({
    required this.events,
    required this.cardFor,
    required this.onDismiss,
  });
  final List<Event> events;
  final Widget Function(Event) cardFor;
  final ValueChanged<Event> onDismiss;

  static const _dayWidth = 152.0;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final days = <String, List<Event>>{};
    for (final e in events) {
      days.putIfAbsent(dayLabel(e.ts, now), () => []).add(e);
    }
    return LayoutBuilder(
      builder: (context, box) {
        final beside = box.maxWidth >= 720;
        return CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            for (final MapEntry(key: day, value: ofDay) in days.entries)
              SliverContentWidth(
                key: ValueKey(day),
                maxWidth: 1040,
                padding: const EdgeInsets.symmetric(horizontal: Space.lg),
                sliver: beside
                    ? SliverCrossAxisGroup(
                        slivers: [
                          SliverConstrainedCrossAxis(
                            maxExtent: _dayWidth,
                            sliver: PinnedHeaderSliver(child: _Day(day)),
                          ),
                          _cards(ofDay),
                        ],
                      )
                    : SliverMainAxisGroup(
                        slivers: [
                          SliverToBoxAdapter(child: _Day(day)),
                          _cards(ofDay),
                        ],
                      ),
              ),
            const SliverPadding(padding: EdgeInsets.only(bottom: Space.xxl)),
          ],
        );
      },
    );
  }

  Widget _cards(List<Event> ofDay) => SliverList.builder(
    itemCount: ofDay.length,
    itemBuilder: (context, i) {
      final e = ofDay[i];
      return Dismissible(
        key: ValueKey(e.id),
        direction: DismissDirection.endToStart,
        background: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: Space.xl),
          child: Icon(
            Icons.delete_outline,
            color: Theme.of(context).colorScheme.error,
          ),
        ),
        onDismissed: (_) => onDismiss(e),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: cardFor(e),
        ),
      );
    },
  );
}

class _Day extends StatelessWidget {
  const _Day(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(0, Space.xl, Space.sm, Space.xs),
    child: Semantics(
      header: true,
      child: Text(
        label,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    ),
  );
}

/// One notification: what happened, to what, when, and what to do about it.
class EventCard extends StatelessWidget {
  const EventCard({
    required this.event,
    required this.onScanPlex,
    required this.onDismiss,
    super.key,
    this.onOpenSeries,
  });
  final Event event;
  final VoidCallback onScanPlex;
  final VoidCallback onDismiss;
  final VoidCallback? onOpenSeries;

  (IconData, Tone, String, String) _describe(AppColors colors) {
    final e = event;
    return switch (e.type) {
      'new_episodes' => (
        Icons.new_releases_outlined,
        colors.downloading,
        '${e.series} — new episode${e.episodes.length > 1 ? 's' : ''}: '
            '${e.episodes.join(', ')}',
        'Pick a version to add to qBittorrent.',
      ),
      'auto_added' => (
        Icons.bolt,
        colors.queued,
        '${e.series} — auto-added',
        'With ${e.seriesDefault?.label ?? 'the series default'}.',
      ),
      'completed' => (
        Icons.check,
        colors.ok,
        e.name,
        e.category.isEmpty
            ? 'Download complete, files are in their final location.'
            : 'Download complete, files are in ${e.category}.',
      ),
      'error' => (
        Icons.error_outline,
        colors.bad,
        e.name,
        'Ran into a problem (state: ${e.state}). Check qBittorrent.',
      ),
      'stalled' => (
        Icons.hourglass_empty,
        colors.warn,
        e.name,
        'Stalled at ${(e.progress * 100).round()}% for over ${e.hours} h. '
            'No connectable seeds?',
      ),
      'plex_scan' => (
        Icons.movie_filter_outlined,
        colors.neutral,
        'Plex is scanning ${e.libraries.join(', ')}',
        'Started automatically after a download.',
      ),
      'plex_scan_failed' => (
        Icons.movie_filter_outlined,
        colors.warn,
        'Auto Plex scan failed',
        e.error,
      ),
      'nas_alert' => (
        Icons.storage,
        e.raw['cleared'] == true ? colors.ok : colors.bad,
        ['NAS', if (e.raw['agent'] != null) e.raw['agent']].join(' ') +
            (e.raw['cleared'] == true ? ' — resolved' : ' — needs attention'),
        stringList(e.raw['messages']).join('\n'),
      ),
      _ => (Icons.info_outline, colors.neutral, e.type, ''),
    };
  }

  Future<void> _add(BuildContext context, Release r) async {
    final def = await fetchDefault(context, event.gid);
    if (!context.mounted) return;
    await startAdd(
      context,
      AddSource.hebits(
        tid: r.id,
        title: r.title,
        gid: event.gid,
        series: event.series,
        seriesDefault: def,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final e = event;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final (icon, tone, title, body) = _describe(context.appColors);
    final scan =
        e.type == 'completed' &&
        !e.autoScan &&
        AppScope.of(context).can('plex');
    final open =
        onOpenSeries != null &&
        (e.type == 'new_episodes' || e.type == 'auto_added');

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: e.read
          ? null
          : RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Radii.md),
              side: BorderSide(color: scheme.primary.withValues(alpha: 0.6)),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, 0, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ToneBadge(icon, tone: tone),
                const SizedBox(width: Space.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TitleText(
                        title,
                        maxLines: 4,
                        style: theme.textTheme.titleSmall,
                      ),
                      if (body.isNotEmpty) Text(body, style: muted),
                      const SizedBox(height: 2),
                      Row(
                        spacing: Space.sm,
                        children: [
                          if (!e.read)
                            Icon(
                              Icons.circle,
                              size: 8,
                              color: scheme.primary,
                              semanticLabel: 'Unread',
                            ),
                          Flexible(
                            child: Text(
                              DateFormat.Hm().format(e.ts),
                              style: muted?.tabular,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Dismiss',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: onDismiss,
                ),
              ],
            ),
          ),
          const SizedBox(height: Space.md),
          if (e.type == 'new_episodes')
            for (final r in e.releases) ...[
              const Divider(),
              ReleaseRow(release: r, onTap: () => _add(context, r)),
            ],
          if (e.type == 'auto_added')
            for (final r in e.releases)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Space.lg + 40 + Space.md,
                  0,
                  Space.lg,
                  Space.sm,
                ),
                child: Text(
                  [
                    if (r.episode.isNotEmpty) r.episode,
                    if (r.resolution.isNotEmpty) r.resolution,
                    fmtSize(r.size),
                  ].join(' · '),
                  style: theme.textTheme.bodySmall?.tabular,
                ),
              ),
          if (scan || open) ...[
            const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Space.sm,
                vertical: Space.xs,
              ),
              child: Wrap(
                children: [
                  if (scan)
                    TextButton.icon(
                      icon: const Icon(Icons.movie_filter_outlined, size: 18),
                      label: const Text('Scan Plex now'),
                      onPressed: onScanPlex,
                    ),
                  if (open)
                    TextButton.icon(
                      icon: const Icon(Icons.tv, size: 18),
                      label: const Text('Open series'),
                      onPressed: onOpenSeries,
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
