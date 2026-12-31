import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/widgets/feedback.dart';

/// Body of a screen that loads its content, covering every state the same way:
/// skeleton → content, error with retry, "nothing here", and older content kept
/// on screen while a refresh runs (thin progress line) or after it failed
/// (banner). Every one of them can be pulled to refresh.
///
/// ```dart
/// body: DataPane(
///   loaded: items != null,
///   error: _error,
///   onRefresh: _load,
///   skeleton: const SkeletonList(),
///   empty: items?.isEmpty ?? false ? const EmptyState(…) : null,
///   builder: (context) => ListView(…),
/// )
/// ```
class DataPane extends StatelessWidget {
  const DataPane({
    required this.loaded,
    required this.onRefresh,
    required this.skeleton,
    required this.builder,
    super.key,
    this.error,
    this.empty,
    this.busy = false,
    this.dimmed = false,
    this.staleMessage,
  });

  /// Whether there is anything to show, however old.
  final bool loaded;

  /// Why the last refresh failed; null when it did not.
  final ApiException? error;
  final RefreshCallback onRefresh;
  final Widget skeleton;

  /// Shown instead of the content when there is none.
  final Widget? empty;

  /// The content; its scroll view needs `AlwaysScrollableScrollPhysics`.
  final WidgetBuilder builder;

  /// A refresh the user asked for is running: show the progress line.
  final bool busy;

  /// The content on screen answers an earlier question (another filter).
  final bool dimmed;

  /// Overrides the banner text for older content after a failed refresh.
  final String? staleMessage;

  /// Clearly in the background, while its secondary text stays readable
  /// (4.5:1 in both themes).
  static const _dimmedOpacity = 0.82;

  @override
  Widget build(BuildContext context) {
    final failure = error;
    if (!loaded && failure == null) return skeleton;
    if (failure != null && (!loaded || empty != null)) {
      return _Pullable(
        onRefresh: onRefresh,
        child: ErrorState(
          title: failure.title,
          message: failure.message,
          onRetry: onRefresh,
        ),
      );
    }
    final content = empty != null
        ? _Pullable(onRefresh: onRefresh, child: empty!)
        : RefreshIndicator(onRefresh: onRefresh, child: builder(context));
    return Column(
      children: [
        if (failure != null)
          StaleBanner(
            message: staleMessage ?? "Couldn't refresh — showing older data",
            onRetry: onRefresh,
          ),
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              AnimatedOpacity(
                opacity: dimmed ? _dimmedOpacity : 1,
                duration: Motion.fast,
                child: content,
              ),
              if (busy)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Semantics(
                    container: true,
                    liveRegion: true,
                    child: const LinearProgressIndicator(
                      minHeight: 3,
                      borderRadius: BorderRadius.zero,
                      semanticsLabel: 'Loading',
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Centres a message in a pane that can still be pulled to refresh.
class _Pullable extends StatelessWidget {
  const _Pullable({required this.onRefresh, required this.child});
  final RefreshCallback onRefresh;
  final Widget child;

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: onRefresh,
    child: CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [SliverFillRemaining(hasScrollBody: false, child: child)],
    ),
  );
}
