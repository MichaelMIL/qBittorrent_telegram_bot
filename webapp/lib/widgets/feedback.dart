import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/widgets/layout.dart';

/// Sweeps a soft highlight over [child], which should be made of
/// [SkeletonBox]es. Static under reduced motion. Announced as "Loading".
///
/// [SkeletonList] and [SkeletonGrid] include it; wrap it only around a custom
/// arrangement, once, at the top.
class Shimmer extends StatefulWidget {
  const Shimmer({required this.child, super.key});
  final Widget child;

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller
        ..stop()
        ..value = 0;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = [
      scheme.surfaceContainerHigh,
      scheme.surfaceContainerHighest,
      scheme.surfaceContainerHigh,
    ];
    return Semantics(
      label: 'Loading',
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: _controller,
            child: widget.child,
            builder: (_, child) {
              // the band starts and ends fully off-screen: no jump on repeat
              final x = _controller.value * 4 - 2;
              return ShaderMask(
                blendMode: BlendMode.srcIn,
                shaderCallback: (bounds) => LinearGradient(
                  begin: Alignment(x - 1, 0),
                  end: Alignment(x + 1, 0),
                  colors: colors,
                ).createShader(bounds),
                child: child,
              );
            },
          ),
        ),
      ),
    );
  }
}

/// One grey placeholder block. Colour comes from the enclosing [Shimmer].
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({
    super.key,
    this.width,
    this.height = 12,
    this.radius = Radii.sm,
  });
  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(radius),
    ),
  );
}

/// Placeholder shaped like a `ListTile` with a leading badge.
class SkeletonRow extends StatelessWidget {
  const SkeletonRow({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(horizontal: Space.lg, vertical: Space.md),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SkeletonBox(width: 40, height: 40, radius: Radii.md),
        SizedBox(width: Space.lg),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SkeletonBox(height: 14),
              SizedBox(height: Space.sm),
              SkeletonBox(height: 6),
              SizedBox(height: Space.sm),
              SkeletonBox(width: 160, height: 10),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Placeholder shaped like a poster tile; fills its grid cell.
class SkeletonCard extends StatelessWidget {
  const SkeletonCard({super.key});

  @override
  Widget build(BuildContext context) => const Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: SkeletonBox(
          width: double.infinity,
          height: double.infinity,
          radius: Radii.md,
        ),
      ),
      SizedBox(height: Space.sm),
      SkeletonBox(width: 130, height: 14),
      SizedBox(height: Space.sm),
      SkeletonBox(width: 80, height: 10),
      SizedBox(height: Space.md),
    ],
  );
}

/// Full-pane loading state for a list, in place of a centred spinner.
///
/// ```dart
/// body: items == null ? const SkeletonList() : …
/// ```
class SkeletonList extends StatelessWidget {
  const SkeletonList({super.key, this.count = 10, this.maxWidth = 900});
  final int count;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Shimmer(
    child: ContentWidth(
      maxWidth: maxWidth,
      builder: (_, padding) => ListView.builder(
        primary: false,
        physics: const NeverScrollableScrollPhysics(),
        padding: padding,
        itemCount: count,
        itemBuilder: (_, _) => const SkeletonRow(),
      ),
    ),
  );
}

/// Full-pane loading state for a poster grid (same metrics as `GroupGrid`).
///
/// ```dart
/// body: page == null ? const SkeletonGrid() : GroupGrid(…)
/// ```
class SkeletonGrid extends StatelessWidget {
  const SkeletonGrid({super.key, this.count = 24});
  final int count;

  @override
  Widget build(BuildContext context) => Shimmer(
    child: GridView.builder(
      primary: false,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(Space.md),
      gridDelegate: posterGridDelegate,
      itemCount: count,
      itemBuilder: (_, _) => const SkeletonCard(),
    ),
  );
}

/// "Nothing here" for a whole pane, optionally with one action.
///
/// ```dart
/// EmptyState(
///   icon: Icons.star_border,
///   title: 'No favorites yet',
///   message: 'Open a series and add it to your favorites.',
///   actionLabel: 'Browse',
///   onAction: () => …,
/// )
/// ```
class EmptyState extends StatelessWidget {
  const EmptyState({
    required this.icon,
    required this.title,
    super.key,
    this.message,
    this.actionLabel,
    this.onAction,
  }) : assert(
         onAction == null || actionLabel != null,
         'an action needs a label',
       );
  final IconData icon;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => _PaneMessage(
    icon: icon,
    tone: context.appColors.neutral,
    title: title,
    message: message,
    actionLabel: actionLabel,
    onAction: onAction,
  );
}

/// A failed load with nothing to show. When older data IS on screen, keep it
/// there and use [StaleBanner] instead.
///
/// ```dart
/// ErrorState(message: _error!, onRetry: _load)
/// ```
class ErrorState extends StatelessWidget {
  const ErrorState({
    required this.message,
    super.key,
    this.title = "Couldn't load this",
    this.icon = Icons.cloud_off,
    this.onRetry,
    this.retryLabel = 'Retry',
  });
  final String message;
  final String title;
  final IconData icon;

  /// Null hides the button (e.g. the thing is gone for good).
  final VoidCallback? onRetry;
  final String retryLabel;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: _PaneMessage(
      icon: icon,
      tone: context.appColors.bad,
      title: title,
      message: message,
      actionLabel: retryLabel,
      onAction: onRetry,
    ),
  );
}

/// Old single-text message. New code: [EmptyState] or [ErrorState]; delete
/// this once no screen uses it.
class EmptyView extends StatelessWidget {
  const EmptyView({
    required this.icon,
    required this.text,
    super.key,
    this.onRetry,
    this.retryLabel = 'Retry',
  });
  final IconData icon;
  final String text;
  final VoidCallback? onRetry;
  final String retryLabel;

  @override
  Widget build(BuildContext context) => _PaneMessage(
    icon: icon,
    tone: context.appColors.neutral,
    message: text,
    actionLabel: retryLabel,
    onAction: onRetry,
  );
}

class _PaneMessage extends StatelessWidget {
  const _PaneMessage({
    required this.icon,
    required this.tone,
    this.title,
    this.message,
    this.actionLabel,
    this.onAction,
  });
  final IconData icon;
  final Tone tone;
  final String? title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      // scrolls on a landscape phone or with very large text
      child: SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.all(Space.xxl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(Space.lg),
                decoration: BoxDecoration(
                  color: tone.container,
                  borderRadius: BorderRadius.circular(Radii.lg),
                ),
                child: Icon(icon, size: 32, color: tone.onContainer),
              ),
              const SizedBox(height: Space.lg),
              if (title != null)
                Text(
                  title!,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium,
                ),
              if (title != null && message != null)
                const SizedBox(height: Space.xs),
              if (message != null)
                Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              if (onAction != null) ...[
                const SizedBox(height: Space.lg),
                FilledButton.tonal(
                  onPressed: onAction,
                  child: Text(actionLabel!),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Slim strip for a failed background refresh while older data stays visible.
/// Put it above the scroll view (or in a `SliverToBoxAdapter`).
///
/// ```dart
/// Column(children: [
///   if (_error != null) StaleBanner(onRetry: _load),
///   Expanded(child: list),
/// ])
/// ```
class StaleBanner extends StatelessWidget {
  const StaleBanner({
    super.key,
    this.message = "Couldn't refresh — showing older data",
    this.onRetry,
  });
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final tone = context.appColors.warn;
    return Semantics(
      container: true,
      liveRegion: true,
      child: ColoredBox(
        color: tone.container,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.lg),
          child: Row(
            children: [
              Icon(Icons.sync_problem, size: 18, color: tone.onContainer),
              const SizedBox(width: Space.sm),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: Space.sm),
                  child: Text(
                    message,
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: tone.onContainer),
                  ),
                ),
              ),
              if (onRetry != null)
                IconButton(
                  tooltip: 'Retry',
                  color: tone.onContainer,
                  icon: const Icon(Icons.refresh, size: 20),
                  onPressed: onRetry,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
