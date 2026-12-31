import 'dart:async';

import 'package:intl/intl.dart' show Bidi;
import 'package:material_ui/material_ui.dart';

import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/theme.dart';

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
                  Icon(Icons.error_outline, color: scheme.onError),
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
          child: const Text('Cancel'),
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

/// Poster image via the backend proxy, with a neutral placeholder.
class Poster extends StatelessWidget {
  const Poster({required this.url, super.key, this.radius = Radii.md});
  final String url;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final placeholder = Container(
      color: scheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(
        Icons.movie_outlined,
        size: 40,
        color: scheme.onSurfaceVariant,
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: url.isEmpty
          ? placeholder
          : Image.network(
              AppScope.of(context).api.coverUrl(url),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => placeholder,
              loadingBuilder: (ctx, child, progress) =>
                  progress == null ? child : placeholder,
            ),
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
            Text(
              text,
              style: Theme.of(
                context,
              ).textTheme.labelMedium?.copyWith(color: Colors.white),
            ),
        ],
      ),
    );
    return tooltip == null ? chip : Tooltip(message: tooltip, child: chip);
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

/// Prev / “page / pages” / next, used by search and browse.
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
      Text('$page / $pages'),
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
          child: Text(text, style: Theme.of(context).textTheme.titleMedium),
        ),
        ?trailing,
      ],
    ),
  );
}
