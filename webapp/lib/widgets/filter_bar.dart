import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/theme.dart';

/// Row of filters under an app bar title: `AppBar(bottom: FilterBar(…))`.
/// Scrolls sideways when a narrow screen or large text needs more room.
class FilterBar extends StatelessWidget implements PreferredSizeWidget {
  const FilterBar({required this.children, super.key});
  final List<Widget> children;

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  Widget build(BuildContext context) => SizedBox(
    height: preferredSize.height,
    child: Align(
      alignment: Alignment.topLeft,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        primary: false,
        padding: const EdgeInsets.symmetric(horizontal: Space.lg),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(spacing: Space.md, children: children),
        ),
      ),
    ),
  );
}
