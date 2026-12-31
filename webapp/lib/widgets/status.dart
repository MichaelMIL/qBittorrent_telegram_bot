import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/torrent_state.dart';

/// Small coloured pill with an optional icon, in any semantic [Tone].
///
/// ```dart
/// ToneChip('3 alerts', tone: context.appColors.warn, icon: Icons.warning_amber)
/// ```
class ToneChip extends StatelessWidget {
  const ToneChip(this.label, {required this.tone, super.key, this.icon});
  final String label;
  final Tone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: tone.container,
      borderRadius: BorderRadius.circular(Radii.sm),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.sm, vertical: 3),
      child: IconText(
        icon,
        label,
        color: tone.onContainer,
        style: Theme.of(context).textTheme.labelMedium,
      ),
    ),
  );
}

/// Pill naming a qBittorrent state, coloured by its group.
///
/// ```dart
/// StateChip(torrent.state)
/// ```
class StateChip extends StatelessWidget {
  const StateChip(this.state, {super.key});

  /// Raw state string from the API, e.g. `stalledDL`.
  final String state;

  @override
  Widget build(BuildContext context) {
    final info = TorrentStateInfo.of(state);
    return ToneChip(
      info.label,
      tone: info.group.tone(context),
      icon: info.icon,
    );
  }
}

/// Tinted square with a glyph, leading a row or card. Decorative: say what it
/// means in text next to it.
///
/// ```dart
/// ToneBadge(Icons.bolt, tone: context.appColors.queued)
/// ```
class ToneBadge extends StatelessWidget {
  const ToneBadge(this.icon, {required this.tone, super.key, this.size = 40});
  final IconData icon;
  final Tone tone;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: tone.container,
      borderRadius: BorderRadius.circular(Radii.md),
    ),
    child: Icon(icon, size: size * 0.55, color: tone.onContainer),
  );
}

/// Tinted square with the state's glyph, for `ListTile.leading`. Decorative:
/// put the state's name ([TorrentStateInfo.label]) in text next to it.
///
/// ```dart
/// ListTile(leading: StateBadge(torrent.state), …)
/// ```
class StateBadge extends StatelessWidget {
  const StateBadge(this.state, {super.key, this.size = 40});
  final String state;
  final double size;

  @override
  Widget build(BuildContext context) {
    final info = TorrentStateInfo.of(state);
    final tone = info.group.tone(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: tone.container,
        borderRadius: BorderRadius.circular(Radii.md),
      ),
      child: Icon(info.icon, size: size * 0.55, color: tone.onContainer),
    );
  }
}

/// NAS-style health word (`good`, `Ready`, `warning`, …) as an ok / warn / bad
/// pill. Unrecognised words count as a warning, an empty one as unknown.
///
/// ```dart
/// HealthChip(disk.health)
/// ```
class HealthChip extends StatelessWidget {
  const HealthChip(this.value, {super.key});
  final String value;

  static const _ok = {'good', 'ok', 'normal', 'healthy', 'ready'};
  static const _bad = {'bad', 'critical', 'error', 'failed', 'faulty'};

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final word = value.toLowerCase();
    final (tone, icon) = word.isEmpty
        ? (colors.neutral, Icons.help_outline)
        : _ok.contains(word)
        ? (colors.ok, Icons.check)
        : _bad.contains(word)
        ? (colors.bad, Icons.error_outline)
        : (colors.warn, Icons.warning_amber);
    return ToneChip(value.isEmpty ? 'unknown' : value, tone: tone, icon: icon);
  }
}

/// An icon followed by text, sized to match. Replaces emoji-prefixed strings.
/// Join several with a `Wrap(spacing: Space.md)`.
///
/// ```dart
/// IconText(Icons.arrow_upward, fmtSpeed(t.upspeed), semanticLabel: 'Upload')
/// ```
class IconText extends StatelessWidget {
  const IconText(
    this.icon,
    this.text, {
    super.key,
    this.style,
    this.color,
    this.semanticLabel,
  });
  final IconData? icon;
  final String text;

  /// Defaults to `bodySmall`; digits are always tabular.
  final TextStyle? style;

  /// Colour of both icon and text; defaults to the style's own.
  final Color? color;

  /// What the icon means, for screen readers. Omit when [text] says it all.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final base = style ?? Theme.of(context).textTheme.bodySmall!;
    final resolved = base.copyWith(color: color).tabular;
    final iconSize = MediaQuery.textScalerOf(
      context,
    ).scale((resolved.fontSize ?? 14) + 2);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(
            icon,
            size: iconSize,
            color: resolved.color,
            semanticLabel: semanticLabel,
          ),
          const SizedBox(width: Space.xs),
        ],
        Flexible(
          child: Text(
            text,
            style: resolved,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

/// Progress bar that glides to each new [value] instead of jumping, and reads
/// as "42 percent" to screen readers. Jumps when the system asks for reduced
/// motion.
///
/// ```dart
/// AnimatedProgressBar.torrent(state: t.state, value: t.progress)
/// AnimatedProgressBar(value: used / 100, color: context.appColors.warn.color)
/// ```
class AnimatedProgressBar extends StatelessWidget {
  const AnimatedProgressBar({
    required this.value,
    super.key,
    this.color,
    this.height = 6,
    this.label,
  }) : _state = null;

  /// Coloured by the group of a qBittorrent state string.
  const AnimatedProgressBar.torrent({
    required this._state,
    required this.value,
    super.key,
    this.height = 6,
    this.label,
  }) : color = null;

  /// 0–1; anything outside is clamped.
  final double value;

  /// Fill colour; defaults to the primary colour.
  final Color? color;
  final double height;

  /// Optional subject for screen readers: "Volume 1, 42 percent".
  final String? label;
  final String? _state;

  @override
  Widget build(BuildContext context) {
    final target = value.isNaN ? 0.0 : value.clamp(0.0, 1.0);
    // 99.7% must not be announced as finished
    final percent = target < 1 ? (target * 100).round().clamp(0, 99) : 100;
    final state = _state;
    final fill = state == null
        ? color
        : TorrentStateInfo.of(state).group.tone(context).color;
    return Semantics(
      label: [?label, '$percent percent'].join(', '),
      child: ExcludeSemantics(
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: target),
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : Motion.progress,
          curve: Curves.easeOutCubic,
          builder: (_, v, _) => LinearProgressIndicator(
            value: v,
            minHeight: height,
            color: fill,
            borderRadius: BorderRadius.circular(Radii.pill),
          ),
        ),
      ),
    );
  }
}
