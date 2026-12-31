import 'dart:async';

import 'package:intl/intl.dart' show Bidi;
import 'package:material_ui/material_ui.dart';

import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/theme.dart';

export 'package:qbit_web/widgets/data_pane.dart';
export 'package:qbit_web/widgets/feedback.dart';
export 'package:qbit_web/widgets/layout.dart';
export 'package:qbit_web/widgets/status.dart';

/// Toast. [error] adds an error icon and colour, so [text] needs no prefix.
void showSnack(BuildContext context, String text, {bool error = false}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final scheme = Theme.of(context).colorScheme;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: error
            ? Row(
                children: [
                  Icon(
                    Icons.error_outline,
                    color: scheme.onError,
                    semanticLabel: 'Error',
                  ),
                  const SizedBox(width: Space.md),
                  Expanded(
                    child: Text(text, style: TextStyle(color: scheme.onError)),
                  ),
                ],
              )
            : Text(text),
        backgroundColor: error ? scheme.error : null,
        duration: Duration(seconds: error ? 6 : 4),
      ),
    );
}

/// Run an API call, surfacing failures as a snackbar. Returns null on error.
Future<T?> guard<T>(BuildContext context, Future<T> Function() fn) async {
  try {
    return await fn();
  } on ApiException catch (e) {
    if (e.unauthorized && context.mounted) {
      unawaited(AppScope.read(context).connect());
    }
    if (e.settingsLocked && context.mounted) {
      AppScope.read(context).lockSettings();
    }
    if (e.forbidden && context.mounted) {
      // the admin changed what this login may open: update the navigation
      unawaited(AppScope.read(context).refreshStatus());
    }
    if (context.mounted) showSnack(context, e.message, error: true);
    return null;
  } on Exception catch (e) {
    if (context.mounted) showSnack(context, '$e', error: true);
    return null;
  }
}

/// Simple text prompt dialog; returns null when cancelled or empty.
Future<String?> promptText(
  BuildContext context, {
  required String title,
  String? hint,
  String initial = '',
  String confirm = 'OK',
  bool multiline = false,
}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: InputDecoration(hintText: hint),
        maxLines: multiline ? 6 : 1,
        minLines: multiline ? 3 : 1,
        onSubmitted: multiline ? null : (v) => Navigator.pop(ctx, v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, controller.text.trim()),
          child: Text(confirm),
        ),
      ],
    ),
  ).then((v) => (v == null || v.isEmpty) ? null : v);
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  String? body,
  String yes = 'OK',
  String no = 'Cancel',
  bool destructive = false,
}) async {
  final res = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: body == null ? null : Text(body),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(no),
        ),
        FilledButton(
          style: destructive ? dangerButtonStyle(ctx) : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(yes),
        ),
      ],
    ),
  );
  return res == true;
}

/// Poster image via the backend proxy. A neutral tile holds its place until the
/// artwork fades in over it, and stays when there is none.
class Poster extends StatelessWidget {
  const Poster({required this.url, super.key, this.radius = Radii.md});
  final String url;
  final double radius;

  /// Posters come from the server at most this wide (its `CACHE_MAX_WIDTH`).
  static const _servedWidth = 500;

  /// Width to decode at for a box [width] logical pixels wide, or null for the
  /// image's own size. Steps of 100 keep a window resize from reloading all
  /// the artwork at every pixel.
  static int? decodeWidth(double width, double pixelRatio) {
    if (!width.isFinite || width <= 0) return null;
    final wanted = (width * pixelRatio / 100).ceil() * 100;
    return wanted < _servedWidth ? wanted : null;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final placeholder = ColoredBox(
      color: scheme.surfaceContainerHigh,
      child: Center(
        child: Icon(
          Icons.movie_outlined,
          size: 40,
          color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
        ),
      ),
    );
    final fade = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : Motion.medium;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: url.isEmpty
          ? placeholder
          : LayoutBuilder(
              builder: (context, box) => Image(
                // Flutter's docs say decode sizes do nothing on the web, but
                // the current engine honours them. A full-size poster takes
                // 1.4 MB, so without this ~70 of them fill the image cache and
                // scrolling back decodes everything again.
                image: ResizeImage.resizeIfNeeded(
                  decodeWidth(
                    box.maxWidth,
                    MediaQuery.devicePixelRatioOf(context),
                  ),
                  null,
                  NetworkImage(AppScope.read(context).api.coverUrl(url)),
                ),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                excludeFromSemantics: true, // the title is always next to it
                errorBuilder: (_, _, _) => placeholder,
                frameBuilder: (_, image, frame, sync) => sync
                    ? image
                    : Stack(
                        fit: StackFit.expand,
                        children: [
                          placeholder,
                          AnimatedOpacity(
                            opacity: frame == null ? 0 : 1,
                            duration: fade,
                            curve: Curves.easeOut,
                            child: image,
                          ),
                        ],
                      ),
              ),
            ),
    );
  }
}

/// What a page is for, as a button: floating on a phone held upright, in the
/// app bar where a floating one would lie on the content (wide or short
/// windows, enlarged text). Give the same one to both places, it shows up in
/// the right one:
///
/// ```dart
/// final action = PageAction(icon: Icons.sync, label: 'Scan all', …);
/// return Scaffold(
///   appBar: AppBar(actions: [if (!PageAction.floats(context)) action]),
///   floatingActionButton: PageAction.floats(context) ? action : null,
/// );
/// ```
class PageAction extends StatelessWidget {
  const PageAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    super.key,
    this.busy = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  /// Turning circle instead of the icon.
  final bool busy;

  static bool floats(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return size.width < Breakpoints.compact &&
        size.height >= 560 &&
        MediaQuery.textScalerOf(context).scale(10) <= 13;
  }

  @override
  Widget build(BuildContext context) {
    final glyph = busy
        ? const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(icon);
    if (floats(context)) {
      final onColor = Theme.of(context).colorScheme.onPrimary;
      return FloatingActionButton.extended(
        heroTag: label,
        onPressed: onPressed,
        icon: ProgressIndicatorTheme(
          data: ProgressIndicatorThemeData(color: onColor),
          child: glyph,
        ),
        label: Text(label),
      );
    }
    final roomy =
        MediaQuery.sizeOf(context).width >=
        MediaQuery.textScalerOf(context).scale(Breakpoints.compact);
    return roomy
        ? FilledButton.icon(
            onPressed: onPressed,
            icon: glyph,
            label: Text(label),
          )
        : IconButton.filled(
            tooltip: label,
            onPressed: onPressed,
            // an app bar gives its icon buttons the colour of its title
            style: IconButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.onPrimary,
              disabledForegroundColor: Theme.of(
                context,
              ).colorScheme.onSurfaceVariant,
            ),
            icon: glyph,
          );
  }
}

/// Small pill for markers on top of a poster (freeleech, snatched, …). The dark
/// scrim is the same in both themes because the artwork behind it is.
///
/// ```dart
/// const Mark('', icon: Icons.star, tooltip: 'Favorite')
/// Mark('42%', icon: Icons.downloading, tooltip: 'Downloading')
/// ```
class Mark extends StatelessWidget {
  const Mark(this.text, {super.key, this.icon, this.tooltip, this.color});
  final String text;
  final IconData? icon;
  final String? tooltip;

  /// Background; must be dark enough for white text.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color ?? Colors.black.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(Radii.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) Icon(icon, size: 16, color: Colors.white),
          if (icon != null && text.isNotEmpty) const SizedBox(width: Space.xs),
          if (text.isNotEmpty)
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.labelMedium?.copyWith(color: Colors.white),
              ),
            ),
        ],
      ),
    );
    if (tooltip == null) return chip;
    // a label rather than the tooltip's own semantics: merging widgets keep
    // every label, but only one tooltip
    return Tooltip(
      message: tooltip,
      excludeFromSemantics: true,
      child: Semantics(
        label: tooltip,
        child: ExcludeSemantics(child: chip),
      ),
    );
  }
}

/// A torrent or series name, which may be Hebrew. Laid out in the direction of
/// its first letter, so "עונה 5 720p" does not come out scrambled, but always
/// left-aligned to keep lists tidy.
///
/// ```dart
/// ListTile(title: TitleText(torrent.name, maxLines: 2))
/// ```
class TitleText extends StatelessWidget {
  const TitleText(this.text, {super.key, this.style, this.maxLines});
  final String text;
  final TextStyle? style;

  /// Ellipsized beyond this; null wraps freely.
  final int? maxLines;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: style,
    maxLines: maxLines,
    overflow: maxLines == null ? null : TextOverflow.ellipsis,
    textAlign: TextAlign.left,
    textDirection: Bidi.startsWithRtl(text)
        ? TextDirection.rtl
        : TextDirection.ltr,
  );
}

/// Prev / “page / pages” / next, for search results.
class Pager extends StatelessWidget {
  const Pager({
    required this.page,
    required this.pages,
    required this.onPage,
    super.key,
  });
  final int page;
  final int pages;
  final ValueChanged<int> onPage;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(
        tooltip: 'Previous page',
        icon: const Icon(Icons.chevron_left),
        onPressed: page > 1 ? () => onPage(page - 1) : null,
      ),
      Text(
        '$page / $pages',
        semanticsLabel: 'Page $page of $pages',
        style: Theme.of(context).textTheme.bodyMedium?.tabular,
      ),
      IconButton(
        tooltip: 'Next page',
        icon: const Icon(Icons.chevron_right),
        onPressed: page < pages ? () => onPage(page + 1) : null,
      ),
    ],
  );
}

/// Section header inside lists: `SectionTitle('Disks', icon: Icons.storage)`.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.icon, this.trailing});
  final String text;
  final IconData? icon;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
    child: Row(
      children: [
        if (icon != null) ...[
          Icon(
            icon,
            size: 20,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: Space.sm),
        ],
        Expanded(
          child: Semantics(
            container: true,
            header: true,
            child: Text(text, style: Theme.of(context).textTheme.titleMedium),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}
