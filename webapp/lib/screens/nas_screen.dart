import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/format.dart';
import 'package:qbit_web/models.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/widgets/common.dart';
import 'package:qbit_web/widgets/polling.dart';

/// Room from which disks and volumes go side by side.
const _besideWidth = 760.0;

/// Disk health and storage usage of the QNAP, as reported by the agent that
/// runs next to it (agent/qnap_agent.py). Reloads by itself while visible.
class NasScreen extends StatefulWidget {
  const NasScreen({super.key});

  @override
  State<NasScreen> createState() => _NasScreenState();
}

class _NasScreenState extends State<NasScreen> with VisiblePolling<NasScreen> {
  NasView? _view;
  ApiException? _error;
  bool _busy = false;
  bool _asking = false; // asked the agent, waiting for its report
  int _seq = 0; // only the newest answer may touch the page

  /// The server's .env decides; a minute until it has said so.
  @override
  Duration get pollInterval =>
      Duration(seconds: _view?.pageReloadSeconds ?? 60);

  @override
  Future<void> poll() => _load();

  Future<void> _load({bool byUser = false}) async {
    final token = ++_seq;
    final before = pollInterval;
    if (byUser) setState(() => _busy = true);
    try {
      final data = await AppScope.read(context).api.get('/api/nas');
      if (!mounted || token != _seq) return;
      setState(() {
        _view = NasView.fromJson(data);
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

  /// Ask the agent(s) for a fresh report and wait for it to arrive.
  Future<void> _askAgent() async {
    final state = AppScope.read(context);
    final before = {
      for (final a in _view?.agents ?? <NasAgent>[]) a.name: a.receivedAt,
    };
    setState(() => _asking = true);
    final ok = await guard(context, () => state.api.post('/api/nas/refresh'));
    if (ok == null) {
      if (mounted) setState(() => _asking = false);
      return;
    }
    // the agent checks in every few seconds; wait as long as the server says
    final poll = _view?.refreshPollSeconds ?? 2;
    final rounds = ((_view?.refreshTimeoutSeconds ?? 45) / poll).ceil();
    var fresh = false;
    for (var i = 0; i < rounds && mounted && !fresh; i++) {
      await Future<void>.delayed(Duration(seconds: poll));
      if (!mounted) return;
      await _load();
      final agents = _view?.agents ?? const <NasAgent>[];
      fresh = agents.any((a) => a.receivedAt != before[a.name]);
    }
    if (!mounted) return;
    setState(() => _asking = false);
    showSnack(
      context,
      fresh
          ? 'Fresh report received.'
          : "The agent hasn't answered yet — is it running? The request stays "
                'queued; the page updates when the report lands.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    final hasAgents = view != null && view.agents.isNotEmpty;
    return Scaffold(
      appBar: ContentAppBar(
        maxWidth: 1160,
        title: const Text('NAS'),
        actions: [
          if (hasAgents)
            _AskButton(waiting: _asking, onPressed: _askAgent)
          else
            IconButton(
              tooltip: 'Reload',
              icon: const Icon(Icons.refresh),
              onPressed: () => _load(byUser: true),
            ),
          const SizedBox(width: Space.xs),
        ],
      ),
      body: DataPane(
        loaded: view != null,
        error: _error,
        busy: _busy || _asking,
        onRefresh: _load,
        skeleton: const _ReportSkeleton(),
        empty: hasAgents
            ? null
            : EmptyState(
                icon: Icons.storage_outlined,
                title: view?.configured ?? false
                    ? 'No report yet'
                    : 'NAS monitoring is off',
                message: view?.configured ?? false
                    ? 'Start agent/qnap_agent.py on the machine next to the '
                          'NAS; it reports every few minutes.'
                    : "Set AGENT_TOKEN in the server's .env and run "
                          'agent/qnap_agent.py next to the NAS.',
              ),
        builder: (context) => ContentWidth(
          maxWidth: 1160,
          padding: const EdgeInsets.fromLTRB(
            Space.lg,
            Space.sm,
            Space.lg,
            Space.xxl,
          ),
          builder: (context, padding) => ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: padding,
            itemCount: view!.agents.length,
            separatorBuilder: (_, _) => const SizedBox(height: Space.xxl),
            itemBuilder: (_, i) =>
                _AgentReport(agent: view.agents[i], limits: view),
          ),
        ),
      ),
    );
  }
}

/// Placeholder with the overview, disks and volumes of an [_AgentReport].
class _ReportSkeleton extends StatelessWidget {
  const _ReportSkeleton();

  static const _section = Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: EdgeInsets.fromLTRB(16, 20, 16, 8),
        child: SkeletonBox(width: 110, height: 22),
      ),
      SkeletonPanel(
        child: Column(
          children: [
            SkeletonRow(),
            Divider(),
            SkeletonRow(),
            Divider(),
            SkeletonRow(),
          ],
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => Shimmer(
    child: ContentWidth(
      maxWidth: 1160,
      padding: const EdgeInsets.fromLTRB(Space.lg, Space.sm, Space.lg, 0),
      builder: (context, padding) => ListView(
        primary: false,
        physics: const NeverScrollableScrollPhysics(),
        padding: padding,
        children: [
          const SkeletonPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonRow(),
                Padding(
                  padding: EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.lg),
                  child: SkeletonBox(width: 260, height: 30),
                ),
              ],
            ),
          ),
          LayoutBuilder(
            builder: (context, box) => box.maxWidth >= _besideWidth
                ? const Row(
                    spacing: Space.md,
                    children: [
                      Expanded(child: _section),
                      Expanded(child: _section),
                    ],
                  )
                : _section,
          ),
        ],
      ),
    ),
  );
}

/// Asks the agent for a new report; just an icon on phones.
class _AskButton extends StatelessWidget {
  const _AskButton({required this.waiting, required this.onPressed});
  final bool waiting;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final label = waiting ? 'Waiting for agent…' : 'Refresh now';
    final action = waiting ? null : onPressed;
    return context.windowSize == WindowSize.compact
        ? IconButton(
            tooltip: label,
            icon: const Icon(Icons.sync),
            onPressed: action,
          )
        : TextButton.icon(
            label: Text(label),
            icon: const Icon(Icons.sync),
            onPressed: action,
          );
  }
}

/// What an alert key such as 'disk:2:temp' means, with the reading behind it.
/// Keys come from `evaluate` in qbit_web/agents.py.
String nasAlertText(String key, NasReport report) {
  final parts = key.split(':');
  if (parts.length < 2) return key;
  final what = parts.last;
  // a volume label may itself contain a colon
  final id = parts.sublist(1, parts.length - 1).join(':');
  switch (parts.first) {
    case 'agent' when what == 'offline':
      return 'The agent has stopped reporting';
    case 'agent' when what == 'error':
      return "The agent can't read the NAS";
    case 'system' when what == 'health':
      return 'System health is ${report.system.health}';
    case 'disk':
      final disk = report.disks.where((d) => d.slot == id).firstOrNull;
      return switch (what) {
        'temp' when disk?.tempC != null => 'Disk $id is hot: ${disk!.tempC} °C',
        'temp' => 'Disk $id is hot',
        'health' when disk != null => 'Disk $id health is ${disk.health}',
        _ => 'Disk $id: $what',
      };
    case 'vol':
      final volume = report.volumes.where((v) => v.label == id).firstOrNull;
      return switch (what) {
        'usage' when volume?.usedPercent != null =>
          'Volume $id is ${volume!.usedPercent!.toStringAsFixed(0)}% full',
        'usage' => 'Volume $id is almost full',
        'status' when volume != null => 'Volume $id status is ${volume.status}',
        _ => 'Volume $id: $what',
      };
  }
  return parts.join(' ');
}

/// One NAS: how it is doing at the top, then what needs attention, then disks
/// and volumes (side by side where there is room).
class _AgentReport extends StatelessWidget {
  const _AgentReport({required this.agent, required this.limits});
  final NasAgent agent;
  final NasView limits;

  @override
  Widget build(BuildContext context) {
    final report = agent.report;
    final colors = context.appColors;
    final disks = _Section(
      title: 'Disks (${report.disks.length})',
      icon: Icons.album_outlined,
      children: [
        for (final d in report.disks)
          _DiskRow(disk: d, hot: (d.tempC ?? 0) >= limits.diskTempC),
      ],
    );
    final volumes = _Section(
      title: 'Volumes (${report.volumes.length})',
      icon: Icons.pie_chart_outline,
      children: [
        for (final v in report.volumes)
          _VolumeRow(volume: v, limit: limits.usagePercent),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Overview(agent: agent),
        if (!report.ok) ...[
          const SizedBox(height: Space.md),
          _Notice(
            tone: colors.bad,
            icon: Icons.error_outline,
            title: "The agent can't read the NAS",
            lines: [if (report.error.isNotEmpty) report.error],
          ),
        ] else if (agent.alerts.isNotEmpty) ...[
          const SizedBox(height: Space.md),
          _Notice(
            tone: colors.warn,
            icon: Icons.warning_amber,
            title: 'Needs attention',
            lines: [for (final a in agent.alerts) nasAlertText(a, report)],
          ),
        ],
        if (report.ok)
          LayoutBuilder(
            builder: (context, box) => box.maxWidth >= _besideWidth
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: Space.md,
                    children: [
                      Expanded(child: disks),
                      Expanded(child: volumes),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [volumes, disks],
                  ),
          ),
      ],
    );
  }
}

/// Name, state and vital signs.
class _Overview extends StatelessWidget {
  const _Overview({required this.agent});
  final NasAgent agent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final sys = agent.report.system;
    final seen = agent.receivedAt;
    final reported = seen == null
        ? 'never reported'
        : 'reported ${fmtAgo(seen)}';
    final count = agent.alerts.length;
    final (tone, word) = !agent.online
        ? (colors.bad, 'Offline')
        : count > 0
        ? (colors.warn, '$count alert${count == 1 ? '' : 's'}')
        : (colors.ok, 'Healthy');
    final facts = [
      if (sys.health.isNotEmpty) ('Health', sys.health),
      if (sys.tempC != null) ('System', '${sys.tempC} °C'),
      if (sys.cpuTempC != null) ('CPU', '${sys.cpuTempC} °C'),
      if (sys.cpuPercent != null)
        ('CPU load', '${sys.cpuPercent!.toStringAsFixed(0)}%'),
      if (sys.memoryTotalMb != null && sys.memoryFreeMb != null)
        (
          'Memory',
          '${((sys.memoryTotalMb! - sys.memoryFreeMb!) / 1024).toStringAsFixed(1)} / '
              '${(sys.memoryTotalMb! / 1024).toStringAsFixed(1)} GiB',
        ),
      if (sys.uptimeSeconds > 0) ('Uptime', fmtEta(sys.uptimeSeconds)),
      if (sys.firmware.isNotEmpty) ('Firmware', sys.firmware),
    ];

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(Space.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ToneBadge(Icons.storage, tone: tone),
                const SizedBox(width: Space.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        [
                          if (sys.name.isNotEmpty) sys.name else agent.name,
                          if (sys.model.isNotEmpty) sys.model,
                        ].join(' · '),
                        style: theme.textTheme.titleMedium,
                      ),
                      Text(
                        [
                          word,
                          reported,
                          if (agent.refreshPending) 'refresh requested',
                        ].join(' · '),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tone.color,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (agent.report.ok && facts.isNotEmpty) ...[
              const SizedBox(height: Space.lg),
              Wrap(
                spacing: Space.xl,
                runSpacing: Space.md,
                children: [
                  for (final (name, value) in facts)
                    MergeSemantics(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            name,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          Text(
                            value,
                            style: theme.textTheme.titleSmall?.tabular,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Tinted box for things that are wrong right now.
class _Notice extends StatelessWidget {
  const _Notice({
    required this.tone,
    required this.icon,
    required this.title,
    required this.lines,
  });
  final Tone tone;
  final IconData icon;
  final String title;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tone.container,
        borderRadius: BorderRadius.circular(Radii.md),
      ),
      child: Padding(
        padding: const EdgeInsets.all(Space.lg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: tone.onContainer),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    title,
                    style: text.titleSmall?.copyWith(color: tone.onContainer),
                  ),
                  for (final line in lines)
                    Text(
                      line,
                      style: text.bodyMedium?.copyWith(
                        color: tone.onContainer,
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
}

/// A titled card with one row per child.
class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.icon,
    required this.children,
  });
  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionTitle(title, icon: icon),
      Card(
        margin: EdgeInsets.zero,
        child: children.isEmpty
            ? const Padding(
                padding: EdgeInsets.all(Space.lg),
                child: Text('None reported'),
              )
            : Column(
                children: [
                  for (final (i, child) in children.indexed) ...[
                    if (i > 0) const Divider(),
                    child,
                  ],
                ],
              ),
      ),
    ],
  );
}

class _DiskRow extends StatelessWidget {
  const _DiskRow({required this.disk, required this.hot});
  final NasDisk disk;
  final bool hot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final d = disk;
    return Semantics(
      container: true, // one stop per disk
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Space.lg,
          vertical: Space.md,
        ),
        child: Row(
          spacing: Space.md,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Slot ${d.slot} · ${d.model}',
                    style: theme.textTheme.titleSmall,
                  ),
                  Text(
                    [
                      if (d.type.isNotEmpty) d.type.toUpperCase(),
                      if (d.capacity.isNotEmpty) d.capacity,
                      if (d.serial.isNotEmpty) 'S/N ${d.serial}',
                    ].join(' · '),
                    style: theme.textTheme.bodySmall?.copyWith(color: muted),
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: Space.xs,
              children: [
                HealthChip(d.health),
                if (d.tempC != null)
                  IconText(
                    Icons.thermostat,
                    hot ? '${d.tempC} °C, hot' : '${d.tempC} °C',
                    semanticLabel: 'Temperature',
                    style: theme.textTheme.labelMedium,
                    color: hot ? context.appColors.bad.color : muted,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _VolumeRow extends StatelessWidget {
  const _VolumeRow({required this.volume, required this.limit});
  final NasVolume volume;

  /// Usage in percent that counts as too full.
  final double limit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final v = volume;
    final used = v.usedPercent;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    // the bar's colour, and the word that says the same
    final (tone, word) = used == null
        ? (null, null)
        : used >= limit
        ? (colors.bad, 'Almost full')
        : used >= limit - 10
        ? (colors.warn, 'Filling up')
        : (colors.ok, null);
    return Semantics(
      container: true, // one stop per volume
      child: Padding(
        padding: const EdgeInsets.all(Space.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              spacing: Space.sm,
              children: [
                Expanded(
                  child: Text(v.label, style: theme.textTheme.titleSmall),
                ),
                if (v.status.isNotEmpty) HealthChip(v.status),
              ],
            ),
            const SizedBox(height: Space.md),
            AnimatedProgressBar(
              value: (used ?? 0) / 100,
              height: 10,
              label: '${v.label} used space',
              color: tone?.color,
            ),
            const SizedBox(height: Space.sm),
            if (used == null)
              Text('Usage unknown', style: muted)
            else
              Wrap(
                spacing: Space.md,
                runSpacing: Space.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (tone != null && word != null)
                    ToneChip(word, tone: tone, icon: Icons.warning_amber),
                  Text(
                    '${used.toStringAsFixed(1)}% used',
                    style: theme.textTheme.titleSmall?.tabular,
                  ),
                  Text(
                    '${fmtSize(v.freeBytes)} free of ${fmtSize(v.totalBytes)}',
                    style: muted?.tabular,
                  ),
                ],
              ),
            if (v.folders.isNotEmpty) ...[
              const SizedBox(height: Space.md),
              for (final f in v.folders.take(6))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    spacing: Space.md,
                    children: [
                      Icon(
                        Icons.folder_outlined,
                        size: 16,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      Expanded(child: TitleText(f.name)),
                      Text(fmtSize(f.usedBytes), style: muted?.tabular),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
