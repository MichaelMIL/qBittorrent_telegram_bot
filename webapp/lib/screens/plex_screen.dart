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
      AppScope.read(context).onLoadError(e);
      setState(() {
        _error = e;
        _busy = false;
      });
    }
    if (pollInterval != before) restartPolling();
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
    restartPolling();
  }

  @override
  Widget build(BuildContext context) {
    final sections = _sections;
    final floats = PageAction.floats(context);
    final action = sections == null || sections.isEmpty
        ? null
        : PageAction(
            icon: Icons.sync,
            label: 'Scan all',
            onPressed: () => _scan(all: true),
          );
    final size = MediaQuery.sizeOf(context);
    final roomy = size.width >= Breakpoints.medium && size.height >= 560;
    return Scaffold(
      appBar: ContentAppBar(
        maxWidth: 1160,
        title: const Text('Plex libraries'),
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
        loaded: sections != null,
        error: _error,
        busy: _busy,
        onRefresh: _load,
        skeleton: SkeletonCards(
          minWidth: 280,
          count: roomy ? 3 : 4,
          header: roomy ? const SkeletonPanel(child: SkeletonRow()) : null,
          card: roomy ? const _LibrarySkeleton() : const SkeletonRow(),
        ),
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
              padding: EdgeInsets.fromLTRB(
                Space.lg,
                Space.sm,
                Space.lg,
                floats ? Space.fabClearance : Space.xxl,
              ),
              sliver: SliverMainAxisGroup(
                slivers: [
                  if (roomy)
                    SliverPadding(
                      padding: const EdgeInsets.only(bottom: Space.md),
                      sliver: SliverToBoxAdapter(
                        child: _Overview(
                          libraries: sections!.length,
                          scanning: sections.where(_isScanning).length,
                        ),
                      ),
                    ),
                  SliverCardGrid(
                    minWidth: 280,
                    // two libraries should not leave a hole beside them
                    maxColumns: sections!.length < 3 ? 2 : 3,
                    itemCount: sections.length,
                    itemBuilder: (_, i) => _LibraryCard(
                      section: sections[i],
                      scanning: _isScanning(sections[i]),
                      roomy: roomy,
                      onScan: () => _scan(keys: [sections[i].key]),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool _isScanning(PlexSection s) =>
      s.refreshing || _started.containsKey(s.key);
}

/// What the server is doing, and whether finished downloads get scanned by
/// themselves.
class _Overview extends StatelessWidget {
  const _Overview({required this.libraries, required this.scanning});
  final int libraries;
  final int scanning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final state = AppScope.of(context);
    final auto = state.status?.settings.autoPlexScan ?? false;
    final canSet = state.can('settings');
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(Space.lg),
        child: Row(
          spacing: Space.md,
          children: [
            ToneBadge(
              Icons.video_library_outlined,
              tone: scanning > 0 ? colors.downloading : colors.ok,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    scanning > 0
                        ? 'Scanning $scanning of $libraries'
                        : libraries == 1
                        ? '1 library, up to date'
                        : '$libraries libraries, none scanning',
                    style: theme.textTheme.titleMedium,
                  ),
                  Text(
                    auto
                        ? 'Finished downloads are scanned automatically. Scan '
                              'by hand after adding files yourself.'
                        : 'Scan after a download to make it show up in Plex.'
                              '${canSet ? ' Settings can automate that.' : ''}',
                    style: muted,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Placeholder with the lines of a roomy [_LibraryCard].
class _LibrarySkeleton extends StatelessWidget {
  const _LibrarySkeleton();

  @override
  Widget build(BuildContext context) => const Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: EdgeInsets.all(Space.xl),
        child: Row(
          spacing: Space.lg,
          children: [
            SkeletonBox(width: 56, height: 56, radius: Radii.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Space.md,
                children: [
                  SkeletonBox(width: 120, height: 16),
                  SkeletonBox(width: 80, height: 10),
                ],
              ),
            ),
          ],
        ),
      ),
      Divider(),
      Padding(
        padding: EdgeInsets.symmetric(horizontal: Space.xl, vertical: Space.lg),
        child: Align(
          alignment: Alignment.centerLeft,
          child: SkeletonBox(width: 140, height: 14),
        ),
      ),
      SizedBox(height: 3),
    ],
  );
}

/// One library; tapping anywhere scans it.
class _LibraryCard extends StatelessWidget {
  const _LibraryCard({
    required this.section,
    required this.scanning,
    required this.roomy,
    required this.onScan,
  });
  final PlexSection section;
  final bool scanning;

  /// What to do gets a line of its own instead of a place below the title.
  final bool roomy;
  final VoidCallback onScan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final muted = theme.colorScheme.onSurfaceVariant;
    final small = theme.textTheme.bodySmall?.copyWith(color: muted);
    final status = Text(
      scanning ? 'Scanning…' : 'Scan for new files',
      style: roomy
          ? theme.textTheme.labelLarge?.copyWith(
              color: scanning
                  ? colors.downloading.color
                  : theme.colorScheme.primary,
            )
          : small?.copyWith(
              color: scanning ? colors.downloading.color : muted,
            ),
    );
    final head = Padding(
      padding: EdgeInsets.all(roomy ? Space.xl : Space.lg),
      child: Row(
        spacing: roomy ? Space.lg : Space.md,
        children: [
          ToneBadge(
            section.icon,
            size: roomy ? 56 : 40,
            tone: scanning ? colors.downloading : colors.neutral,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TitleText(
                  section.title,
                  style: roomy
                      ? theme.textTheme.titleLarge
                      : theme.textTheme.titleMedium,
                ),
                if (roomy) Text(section.typeLabel, style: small) else status,
              ],
            ),
          ),
          if (!roomy && !scanning) Icon(Icons.sync, color: muted),
        ],
      ),
    );
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        container: true,
        button: true,
        enabled: !scanning,
        child: FocusRing(
          radius: Radii.md,
          builder: (context, node) => InkWell(
            focusNode: node,
            onTap: scanning ? null : onScan,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                head,
                if (roomy) ...[
                  const Divider(),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: Space.xl,
                      vertical: Space.lg,
                    ),
                    child: Row(
                      children: [
                        Expanded(child: status),
                        // keeps its place, so the card does not jump
                        Icon(
                          Icons.sync,
                          color: scanning
                              ? Colors.transparent
                              : theme.colorScheme.primary,
                        ),
                      ],
                    ),
                  ),
                ],
                SizedBox(
                  height: 3,
                  child: scanning
                      ? const ExcludeSemantics(
                          child: LinearProgressIndicator(
                            minHeight: 3,
                            borderRadius: BorderRadius.zero,
                          ),
                        )
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
