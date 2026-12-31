import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/format.dart';
import 'package:qbit_web/models.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/widgets/common.dart';

/// Tone of a release's standing in qBittorrent, for its badge and chip.
Tone localTone(BuildContext context, LocalStatus local) {
  final colors = context.appColors;
  return switch (local.status) {
    'done' => colors.complete,
    'dl' => colors.downloading,
    _ => colors.neutral,
  };
}

/// One release to add: episode, resolution and size first, then what sets it
/// apart (freeleech, already here), its full name, and the swarm.
class ReleaseRow extends StatelessWidget {
  const ReleaseRow({
    required this.release,
    required this.onTap,
    super.key,
    this.padding = const EdgeInsets.symmetric(
      horizontal: Space.lg,
      vertical: Space.md,
    ),
  });
  final Release release;
  final VoidCallback onTap;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final r = release;
    final theme = Theme.of(context);
    final colors = context.appColors;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final local = r.local;
    final headline = [
      if (r.episode.isNotEmpty) r.episode,
      if (r.resolution.isNotEmpty)
        r.resolution
      else if (r.container.isNotEmpty)
        r.container,
    ].join(' · ');

    return MergeSemantics(
      child: Semantics(
        button: true,
        child: Material(
          type: MaterialType.transparency,
          child: FocusRing(
            builder: (context, node) => InkWell(
              focusNode: node,
              onTap: onTap,
              child: Padding(
                padding: padding,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Tooltip(
                      message: local?.label ?? 'Add to qBittorrent',
                      child: ToneBadge(
                        local?.icon ?? Icons.add,
                        tone: local == null
                            ? Tone(
                                theme.colorScheme.primary,
                                theme.colorScheme.primaryContainer,
                                theme.colorScheme.onPrimaryContainer,
                              )
                            : localTone(context, local),
                      ),
                    ),
                    const SizedBox(width: Space.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: Space.xs,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: Space.sm,
                            children: [
                              Expanded(
                                child: Wrap(
                                  spacing: Space.sm,
                                  runSpacing: Space.xs,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      headline.isEmpty
                                          ? 'Unknown quality'
                                          : headline,
                                      style:
                                          theme.textTheme.titleMedium?.tabular,
                                    ),
                                    if (r.free)
                                      ToneChip('Freeleech', tone: colors.warn),
                                    if (local != null)
                                      ToneChip(
                                        local.shortLabel,
                                        tone: localTone(context, local),
                                      ),
                                    if (r.snatched)
                                      ToneChip(
                                        'Snatched',
                                        tone: colors.neutral,
                                      ),
                                  ],
                                ),
                              ),
                              Text(
                                fmtSize(r.size),
                                style: theme.textTheme.titleSmall?.tabular,
                              ),
                            ],
                          ),
                          TitleText(r.title, maxLines: 2, style: muted),
                          ReleaseStats(release: r, style: muted),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Seeders, leechers, snatches, subtitles and codec of a release. Seeders are
/// coloured: without them nothing downloads.
class ReleaseStats extends StatelessWidget {
  const ReleaseStats({required this.release, super.key, this.style});
  final Release release;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final r = release;
    final colors = context.appColors;
    final seeds = r.seeders == 0
        ? colors.bad
        : r.seeders < 5
        ? colors.warn
        : colors.ok;
    Widget stat(IconData icon, String text, String meaning, {Color? color}) =>
        Tooltip(
          message: meaning,
          excludeFromSemantics: true, // the icon's label says the same
          child: IconText(
            icon,
            text,
            semanticLabel: meaning,
            style: style,
            color: color ?? style?.color,
          ),
        );
    return Wrap(
      spacing: Space.md,
      runSpacing: Space.xs,
      children: [
        stat(
          Icons.eco_outlined,
          '${r.seeders}',
          'Seeders',
          color: seeds.color,
        ),
        stat(Icons.arrow_downward, '${r.leechers}', 'Leechers'),
        stat(Icons.download_done, '${r.snatches}', 'Snatches'),
        if (r.subs.isNotEmpty)
          stat(Icons.subtitles_outlined, r.subs, 'Subtitles'),
        if (r.codec.isNotEmpty) stat(Icons.videocam_outlined, r.codec, 'Codec'),
      ],
    );
  }
}

/// Tag, category and resolution new episodes of a series are added with.
class DefaultSummary extends StatelessWidget {
  const DefaultSummary(this.seriesDefault, {super.key, this.style});
  final SeriesDefault seriesDefault;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: Space.md,
    runSpacing: Space.xs,
    children: [
      for (final part in seriesDefault.parts)
        IconText(
          part.icon,
          part.text,
          semanticLabel: part.meaning,
          style: style,
          color: style?.color,
        ),
    ],
  );
}
