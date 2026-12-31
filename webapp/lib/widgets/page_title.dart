import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Names the browser tab while [child] is the visible page. Unlike `Title` it
/// takes the name back when a pushed route above it is popped.
class PageTitle extends StatefulWidget {
  const PageTitle({required this.title, required this.child, super.key});
  final String title;
  final Widget child;

  @override
  State<PageTitle> createState() => _PageTitleState();
}

class _PageTitleState extends State<PageTitle> {
  void _announce() {
    // off for hidden tabs and covered routes; flips back when they return
    if (!TickerMode.valuesOf(context).enabled) return;
    unawaited(
      SystemChrome.setApplicationSwitcherDescription(
        ApplicationSwitcherDescription(
          label: '${widget.title} · Torrent butler',
          primaryColor: Theme.of(context).colorScheme.surface.toARGB32(),
        ),
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _announce();
  }

  @override
  void didUpdateWidget(PageTitle old) {
    super.didUpdateWidget(old);
    if (old.title != widget.title) _announce();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
