import 'package:material_ui/material_ui.dart';

/// Outlines a row or heading while the keyboard focus is on it, on top of the
/// faint fill `InkWell` and `ListTile` paint themselves. Give them [builder]'s
/// focus node. Never shows for a mouse or touch.
///
/// ```dart
/// FocusRing(
///   builder: (context, node) => InkWell(focusNode: node, onTap: …),
/// )
/// ```
class FocusRing extends StatefulWidget {
  const FocusRing({required this.builder, super.key, this.radius = 0});
  final Widget Function(BuildContext context, FocusNode node) builder;
  final double radius;

  @override
  State<FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<FocusRing> {
  final FocusNode _node = FocusNode();
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    _node.addListener(_update);
    FocusManager.instance.addHighlightModeListener(_onMode);
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_onMode);
    _node.dispose();
    super.dispose();
  }

  void _onMode(FocusHighlightMode _) => _update();

  void _update() {
    // not `hasFocus`: a button inside the row marks itself
    final shown =
        _node.hasPrimaryFocus &&
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    if (mounted && shown != _shown) setState(() => _shown = shown);
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(widget.radius),
      border: _shown
          ? Border.all(color: Theme.of(context).colorScheme.primary, width: 2)
          : null,
    ),
    child: widget.builder(context, _node),
  );
}
