import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/models.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/widgets/common.dart';
import 'package:qbit_web/widgets/polling.dart';

/// Plex libraries with one-tap scans; polls fast while one is scanning.
class PlexScreen extends StatefulWidget {
  const PlexScreen({super.key});

  @override
  State<PlexScreen> createState() => _PlexScreenState();
}

class _PlexScreenState extends State<PlexScreen>
    with VisiblePolling<PlexScreen> {
  List<PlexSection>? _sections;
  ApiException? _error;
  bool _busy = false;
  int _seq = 0; // only the newest answer may touch the list

  /// Scans asked for here and not finished yet, by library key.
  final Map<String, DateTime> _started = {};

  bool get _scanning =>
      _started.isNotEmpty || (_sections?.any((s) => s.refreshing) ?? false);

  @override
  Duration get pollInterval => Duration(seconds: _scanning ? 5 : 60);

  @override
  Future<void> poll() => _load();

  /// Polls now and at the current [pollInterval], which the mixin only reads
  /// when it starts its timer.
  void _restartPolling() {
    stopPolling();
    didChangeDependencies();
  }

  Future<void> _load({bool byUser = false}) async {
    final token = ++_seq;
    final before = pollInterval;
    if (byUser) setState(() => _busy = true);
    try {
      final data = await AppScope.read(context).api.get('/api/plex/sections');
      if (!mounted || token != _seq) return;
      final sections = [
        for (final s in jsonList(data['sections'])) PlexSection.fromJson(s),
      ];
      final now = DateTime.now();
      final finished = <String>[];
      for (final s in sections) {
        final started = _started[s.key];
        if (started == null || s.refreshing) continue;
        // Plex takes a moment to report a scan it was just asked for
        if (now.difference(started) < const Duration(seconds: 2)) continue;
        _started.remove(s.key);
        finished.add(s.label);
      }
      if (finished.isNotEmpty) {
        showSnack(context, 'Plex finished scanning ${finished.join(', ')}.');
      }
      setState(() {
        _sections = sections;
        _error = null;
        _busy = false;
      });
    } on ApiException catch (e) {
      if (!mounted || token != _seq) return;
      if (e.unauthorized) unawaited(AppScope.read(context).connect());
      setState(() {
        _error = e;
        _busy = false;
      });
    }
    if (pollInterval != before) _restartPolling();
  }

  Future<void> _scan({List<String> keys = const [], bool all = false}) async {
    final data = await guard(
      context,
      () => AppScope.read(
        context,
      ).api.post('/api/plex/scan', {'keys': keys, 'all': all}),
    );
    if (data == null || !mounted) return;
    final targets = [
      for (final s in jsonList(data['scanning'])) PlexSection.fromJson(s),
    ];
    setState(() {
      for (final s in targets) {
        _started[s.key] = DateTime.now();
      }
    });
    showSnack(
      context,
      'Plex is scanning ${targets.map((s) => s.label).join(', ')}…',
    );
    _restartPolling();
  }

  @override
  Widget build(BuildContext context) {
    final sections = _sections;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Plex libraries'),
        actions: [
          IconButton(
            tooltip: 'Reload',
            icon: const Icon(Icons.refresh),
            onPressed: () => _load(byUser: true),
          ),
          const SizedBox(width: Space.xs),
        ],
      ),
      floatingActionButton: sections == null || sections.isEmpty
          ? null
          : FloatingActionButton.extended(
              heroTag: 'plex-all',
              onPressed: () => _scan(all: true),
              icon: const Icon(Icons.sync),
              label: const Text('Scan all'),
            ),
      body: DataPane(
        loaded: sections != null,
        error: _error,
        busy: _busy,
        onRefresh: _load,
        skeleton: const SkeletonList(count: 4, maxWidth: 1160),
        empty: sections == null || sections.isNotEmpty
            ? null
            : const EmptyState(
                icon: Icons.video_library_outlined,
                title: 'No libraries found',
                message: 'Plex answered, but it has no libraries to scan.',
              ),
        builder: (context) => CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverContentWidth(
              maxWidth: 1160,
              padding: const EdgeInsets.fromLTRB(
                Space.lg,
                Space.sm,
                Space.lg,
                Space.fabClearance,
              ),
              sliver: SliverCardGrid(
                minWidth: 280,
                itemCount: sections!.length,
                itemBuilder: (_, i) => _LibraryCard(
                  section: sections[i],
                  scanning:
                      sections[i].refreshing ||
                      _started.containsKey(sections[i].key),
                  onScan: () => _scan(keys: [sections[i].key]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LibraryCard extends StatelessWidget {
  const _LibraryCard({
    required this.section,
    required this.scanning,
    required this.onScan,
  });
  final PlexSection section;
  final bool scanning;
  final VoidCallback onScan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: scanning ? null : onScan,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(Space.lg),
              child: Row(
                children: [
                  ToneBadge(
                    section.icon,
                    tone: scanning ? colors.downloading : colors.neutral,
                  ),
                  const SizedBox(width: Space.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TitleText(
                          section.title,
                          maxLines: 2,
                          style: theme.textTheme.titleMedium,
                        ),
                        Text(
                          scanning ? 'Scanning…' : 'Tap to scan for new files',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scanning
                                ? colors.downloading.color
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!scanning)
                    Icon(
                      Icons.sync,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                ],
              ),
            ),
            SizedBox(
              height: 3,
              child: scanning
                  ? LinearProgressIndicator(
                      minHeight: 3,
                      borderRadius: BorderRadius.zero,
                      semanticsLabel: 'Scanning ${section.title}',
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}
