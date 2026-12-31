import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/format.dart';
import 'package:qbit_web/models.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/torrent_state.dart';
import 'package:qbit_web/widgets/common.dart';

/// Orders of the library. Each has the direction people expect first: newest,
/// biggest, fastest, soonest done, but names from A to Z.
enum TorrentSort {
  added('Newest first', ''),
  name('Name', 'Name'),
  progress('Progress', 'Progress'),
  size('Size', 'Size'),
  down('Download speed', 'Down'),
  up('Upload speed', 'Up'),
  eta('Time left', 'Time left'),
  ratio('Ratio', 'Ratio');

  const TorrentSort(this.menuLabel, this.column);
  final String menuLabel;

  /// Header in the table; empty when it has no column.
  final String column;

  int _compare(Torrent a, Torrent b) => switch (this) {
    TorrentSort.added => b.addedOn.compareTo(a.addedOn),
    TorrentSort.name => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    TorrentSort.progress => b.progress.compareTo(a.progress),
    TorrentSort.size => b.size.compareTo(a.size),
    TorrentSort.down => b.dlspeed.compareTo(a.dlspeed),
    TorrentSort.up => b.upspeed.compareTo(a.upspeed),
    TorrentSort.eta => a.eta.compareTo(b.eta),
    TorrentSort.ratio => b.ratio.compareTo(a.ratio),
  };

  /// Sorts [items] in place; ties keep a fixed order so rows with equal
  /// values do not swap places on every refresh.
  void apply(List<Torrent> items, {required bool reversed}) => items.sort((
    a,
    b,
  ) {
    final c = reversed ? _compare(b, a) : _compare(a, b);
    if (c != 0) return c;
    final newest = b.addedOn.compareTo(a.addedOn);
    return newest != 0 ? newest : a.hash.compareTo(b.hash);
  });
}

/// Column widths shared by [TorrentTableHeader] and the table form of
/// [TorrentRow], growing with the system text size.
abstract final class TorrentColumns {
  static const double _progress = 156;
  static const double _size = 80;
  static const double _speed = 88;
  static const double _eta = 76;
  static const double _ratio = 56;
  static const double action = 48;

  /// Whether a pane this wide has room for the table.
  static bool fit(BuildContext context, double width) =>
      width >= scaled(context, 900);

  static double scaled(BuildContext context, double width) =>
      width * MediaQuery.textScalerOf(context).scale(14) / 14;

  static double of(BuildContext context, TorrentSort column) => scaled(
    context,
    switch (column) {
      TorrentSort.progress => _progress,
      TorrentSort.size => _size,
      TorrentSort.down || TorrentSort.up => _speed,
      TorrentSort.eta => _eta,
      TorrentSort.ratio => _ratio,
      TorrentSort.added || TorrentSort.name => 0, // flexible
    },
  );
}

/// Clickable column headings above a table of [TorrentRow]s.
class TorrentTableHeader extends StatelessWidget {
  const TorrentTableHeader({
    required this.sort,
    required this.reversed,
    required this.onSort,
    super.key,
  });
  final TorrentSort sort;
  final bool reversed;
  final ValueChanged<TorrentSort> onSort;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    Widget cell(TorrentSort column, {bool end = true}) {
      final active = sort == column;
      final color = active
          ? theme.colorScheme.primary
          : theme.colorScheme.onSurfaceVariant;
      // names go up first, numbers down first
      final up = (column == TorrentSort.name || column == TorrentSort.eta)
          ? !reversed
          : reversed;
      final label = Flexible(
        child: Text(
          column.column,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelMedium?.copyWith(color: color),
        ),
      );
      final arrow = Icon(
        up ? Icons.arrow_upward : Icons.arrow_downward,
        size: 14,
        color: active ? color : Colors.transparent,
      );
      return Semantics(
        button: true,
        label: active
            ? '${column.column}, sorted ${up ? 'ascending' : 'descending'}'
            : 'Sort by ${column.column.toLowerCase()}',
        child: FocusRing(
          radius: Radii.sm,
          builder: (context, node) => InkWell(
            focusNode: node,
            borderRadius: BorderRadius.circular(Radii.sm),
            onTap: () => onSort(column),
            child: ExcludeSemantics(
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  mainAxisAlignment: end
                      ? MainAxisAlignment.end
                      : MainAxisAlignment.start,
                  children: end
                      ? [arrow, const SizedBox(width: 2), label]
                      : [label, const SizedBox(width: 2), arrow],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: _TableLayout(
        badge: const SizedBox(width: TorrentRow.badgeSize),
        name: cell(TorrentSort.name, end: false),
        progress: cell(TorrentSort.progress, end: false),
        size: cell(TorrentSort.size),
        down: cell(TorrentSort.down),
        up: cell(TorrentSort.up),
        eta: cell(TorrentSort.eta),
        ratio: cell(TorrentSort.ratio),
        action: const SizedBox(width: TorrentColumns.action),
      ),
    );
  }
}

/// The one place that knows the column order and gaps.
class _TableLayout extends StatelessWidget {
  const _TableLayout({
    required this.badge,
    required this.name,
    required this.progress,
    required this.size,
    required this.down,
    required this.up,
    required this.eta,
    required this.ratio,
    required this.action,
  });
  final Widget badge;
  final Widget name;
  final Widget progress;
  final Widget size;
  final Widget down;
  final Widget up;
  final Widget eta;
  final Widget ratio;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    Widget fixed(TorrentSort column, Widget child) =>
        SizedBox(width: TorrentColumns.of(context, column), child: child);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.lg),
      child: Row(
        children: [
          badge,
          const SizedBox(width: Space.md),
          Expanded(child: name),
          const SizedBox(width: Space.xl),
          fixed(TorrentSort.progress, progress),
          fixed(TorrentSort.size, size),
          fixed(TorrentSort.down, down),
          fixed(TorrentSort.up, up),
          fixed(TorrentSort.eta, eta),
          fixed(TorrentSort.ratio, ratio),
          const SizedBox(width: Space.md),
          action,
        ],
      ),
    );
  }
}

/// One torrent in the library: a two-storey tile on narrow panes, a table row
/// on wide ones.
class TorrentRow extends StatelessWidget {
  const TorrentRow({
    required this.torrent,
    required this.state,
    required this.paused,
    required this.onTap,
    required this.onToggle,
    super.key,
    this.table = false,
  });

  final Torrent torrent;

  /// The state to show, which may be ahead of [Torrent.state] (see
  /// `TorrentToggles`).
  final String state;
  final bool paused;
  final bool table;
  final VoidCallback onTap;
  final VoidCallback onToggle;

  static const double badgeSize = 40;

  /// Everything the row displays, comparable with `==`.
  static Object fingerprint(Torrent t, String state) => (
    t.name,
    state,
    t.progress,
    t.size,
    t.dlspeed,
    t.upspeed,
    t.eta,
    t.ratio,
    t.category,
    t.tags.join('\n'),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
          ),
        ),
      ),
      child: Semantics(
        button: true,
        child: FocusRing(
          builder: (context, node) => InkWell(
            focusNode: node,
            onTap: onTap,
            child: table ? _tableRow(context, theme) : _tile(context, theme),
          ),
        ),
      ),
    );
  }

  Widget _button(ThemeData theme) => IconButton(
    tooltip: paused ? 'Resume' : 'Pause',
    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
    color: paused
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurfaceVariant,
    icon: Icon(
      paused ? Icons.play_arrow : Icons.pause,
      // read after the tooltip: "Pause" alone does not say what
      semanticLabel: torrent.name,
    ),
    onPressed: onToggle,
  );

  /// Paused means no transfer, whatever the last answer said.
  int get _down => paused ? 0 : torrent.dlspeed;
  int get _up => paused ? 0 : torrent.upspeed;

  bool get _hasEta => !torrent.done && _down > 0;

  Widget _labels(ThemeData theme) => Wrap(
    spacing: Space.md,
    runSpacing: 2,
    children: [
      if (torrent.category.isNotEmpty)
        IconText(
          Icons.folder_outlined,
          torrent.category,
          color: theme.colorScheme.onSurfaceVariant,
          semanticLabel: 'Category',
        ),
      for (final tag in torrent.tags)
        IconText(
          Icons.label_outline,
          tag,
          color: theme.colorScheme.onSurfaceVariant,
          semanticLabel: 'Tag',
        ),
    ],
  );

  Widget _tile(BuildContext context, ThemeData theme) {
    final t = torrent;
    final info = TorrentStateInfo.of(state);
    final muted = theme.colorScheme.onSurfaceVariant;
    final colors = context.appColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Space.lg,
        Space.md,
        Space.xs,
        Space.md,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StateBadge(state),
          const SizedBox(width: Space.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TitleText(
                  t.name,
                  maxLines: 2,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 6),
                if (!t.done) ...[
                  AnimatedProgressBar.torrent(state: state, value: t.progress),
                  const SizedBox(height: 6),
                ],
                Wrap(
                  spacing: Space.md,
                  runSpacing: 2,
                  children: [
                    IconText(
                      null,
                      t.done
                          ? info.label
                          : '${info.label} · ${fmtPercent(t.progress)}',
                      color: info.group.tone(context).color,
                      // the percentage at its end must never be cut off
                      maxLines: null,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (_down > 0)
                      IconText(
                        Icons.arrow_downward,
                        fmtSpeed(_down),
                        color: colors.downloading.color,
                        semanticLabel: 'Download speed',
                      ),
                    if (_up > 0)
                      IconText(
                        Icons.arrow_upward,
                        fmtSpeed(_up),
                        color: colors.complete.color,
                        semanticLabel: 'Upload speed',
                      ),
                    if (_hasEta)
                      IconText(
                        Icons.schedule,
                        fmtEta(t.eta),
                        color: muted,
                        semanticLabel: 'Time left',
                      ),
                    IconText(null, fmtSize(t.size), color: muted),
                    if (t.done)
                      IconText(
                        null,
                        'Ratio ${t.ratio.toStringAsFixed(2)}',
                        color: muted,
                      ),
                  ],
                ),
                if (t.category.isNotEmpty || t.tags.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  _labels(theme),
                ],
              ],
            ),
          ),
          const SizedBox(width: Space.xs),
          _button(theme),
        ],
      ),
    );
  }

  Widget _tableRow(BuildContext context, ThemeData theme) {
    final t = torrent;
    final info = TorrentStateInfo.of(state);
    final colors = context.appColors;
    final muted = theme.colorScheme.onSurfaceVariant;
    final number = theme.textTheme.bodyMedium?.tabular;

    Widget cell(String text, {Color? color, String? label}) => Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.end,
      semanticsLabel: label == null ? null : '$label $text',
      style: number?.copyWith(color: color ?? muted),
    );
    // a dash keeps the column readable without shouting zeros
    const none = '–';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: _TableLayout(
        badge: StateBadge(state),
        name: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Tooltip(
              message: t.name,
              excludeFromSemantics: true,
              child: TitleText(
                t.name,
                maxLines: 2,
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (t.category.isNotEmpty || t.tags.isNotEmpty) ...[
              const SizedBox(height: 2),
              _labels(theme),
            ],
          ],
        ),
        progress: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Text(
                    info.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: info.group.tone(context).color,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: Space.sm),
                Text(
                  fmtPercent(t.progress),
                  style: theme.textTheme.bodySmall?.tabular.copyWith(
                    color: muted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: Space.xs),
            AnimatedProgressBar.torrent(
              state: state,
              value: t.progress,
              height: 4,
            ),
          ],
        ),
        size: cell(fmtSize(t.size)),
        down: _down > 0
            ? cell(
                fmtSpeed(_down),
                color: colors.downloading.color,
                label: 'Download speed',
              )
            : ExcludeSemantics(child: cell(none)),
        up: _up > 0
            ? cell(
                fmtSpeed(_up),
                color: colors.complete.color,
                label: 'Upload speed',
              )
            : ExcludeSemantics(child: cell(none)),
        eta: _hasEta
            ? cell(fmtEta(t.eta), label: 'Time left')
            : ExcludeSemantics(child: cell(none)),
        ratio: cell(t.ratio.toStringAsFixed(2), label: 'Ratio'),
        action: _button(theme),
      ),
    );
  }
}
