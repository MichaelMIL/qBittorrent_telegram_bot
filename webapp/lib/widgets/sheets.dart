import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/theme.dart';

/// A titled list of choices: a bottom sheet on phones, a dialog where there is
/// room for one. It is as tall as its content, up to most of the window.
///
/// [children] is rebuilt by the `StateSetter` it receives, for lists of
/// checkboxes. Close with `Navigator.pop(ctx, value)`.
///
/// ```dart
/// final tag = await showPicker<String>(
///   context,
///   title: 'Tag',
///   children: (ctx, _) => [
///     for (final t in tags)
///       ListTile(title: Text(t), onTap: () => Navigator.pop(ctx, t)),
///   ],
/// );
/// ```
Future<T?> showPicker<T>(
  BuildContext context, {
  required String title,
  required List<Widget> Function(BuildContext ctx, StateSetter setState)
  children,
  String? subtitle,
}) {
  final size = MediaQuery.sizeOf(context);
  final dialog = size.width >= Breakpoints.compact && size.height >= 480;

  Widget content(BuildContext ctx) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: EdgeInsets.fromLTRB(
          dialog ? Space.xl : Space.lg,
          dialog ? Space.lg : 0,
          Space.sm,
          Space.sm,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                        color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Close',
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.pop(ctx),
            ),
          ],
        ),
      ),
      Flexible(
        child: StatefulBuilder(
          builder: (ctx, setState) => ListTileTheme.merge(
            contentPadding: EdgeInsets.symmetric(
              horizontal: dialog ? Space.xl : Space.lg,
            ),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: Space.lg),
              children: children(ctx, setState),
            ),
          ),
        ),
      ),
    ],
  );

  if (dialog) {
    return showDialog<T>(
      context: context,
      builder: (ctx) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 440,
            maxHeight: size.height * 0.8,
          ),
          // ink needs a Material below the clip
          child: Material(type: MaterialType.transparency, child: content(ctx)),
        ),
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    // over the navigation too, like the dialog
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: size.height * 0.85),
      child: content(ctx),
    ),
  );
}
