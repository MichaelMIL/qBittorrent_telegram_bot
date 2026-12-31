import 'dart:async';

import 'package:flutter/widgets.dart';

/// Runs [poll] when the screen first becomes visible and then every
/// [pollInterval], but only while somebody can see it: not on a hidden tab or
/// under a pushed route (both switch [TickerMode] off), nor in a hidden browser
/// tab. Coming back polls at once.
mixin VisiblePolling<T extends StatefulWidget> on State<T> {
  Timer? _timer;
  AppLifecycleListener? _lifecycle;
  bool _shown = false;
  bool _foreground = true;
  bool _inFlight = false;

  Duration get pollInterval;

  /// Fetch and show fresh data; handles its own errors.
  Future<void> poll();

  @override
  void initState() {
    super.initState();
    _foreground = switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.hidden ||
      AppLifecycleState.paused ||
      AppLifecycleState.detached => false,
      _ => true, // an unfocused but visible window still counts
    };
    _lifecycle = AppLifecycleListener(
      onHide: () {
        _foreground = false;
        _update();
      },
      onShow: () {
        _foreground = true;
        _update();
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shown = TickerMode.valuesOf(context).enabled;
    _update();
  }

  @override
  void dispose() {
    stopPolling();
    _lifecycle?.dispose();
    super.dispose();
  }

  void stopPolling() {
    _timer?.cancel();
    _timer = null;
  }

  /// Starts over with a poll right now and a full [pollInterval] after it.
  /// For when that interval, or what [poll] asks for, has just changed.
  void restartPolling() {
    stopPolling();
    if (mounted) _update();
  }

  void _update() {
    if (!_shown || !_foreground) return stopPolling();
    if (_timer != null) return;
    _timer = Timer.periodic(pollInterval, (_) => unawaited(_tick()));
    unawaited(_tick());
  }

  Future<void> _tick() async {
    // never pile up requests on a slow server
    if (_inFlight || !mounted) return;
    _inFlight = true;
    try {
      await poll();
    } finally {
      _inFlight = false;
    }
  }
}
