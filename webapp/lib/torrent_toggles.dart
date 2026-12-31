import 'package:flutter/foundation.dart';
import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/models.dart';

class _Toggle {
  _Toggle({required this.paused});

  /// What the user asked for (their latest tap wins).
  bool paused;

  /// [TorrentToggles.clock] when the server accepted it; null = in flight.
  int? acceptedAt;

  /// Answers requested after [acceptedAt] that still disagree.
  int misses = 0;
}

/// Optimistic pause/resume, shared by the library and the detail screen: the
/// new state shows the moment the button is tapped, is taken back if the
/// request fails, and gives way to qBittorrent's own answer on the next polls.
class TorrentToggles extends ChangeNotifier {
  TorrentToggles(this._api);

  final ApiClient _api;
  final Map<String, _Toggle> _pending = {};
  bool _disposed = false;

  /// Ticks with every accepted request. Read it before polling and pass it to
  /// [reconcile], so an answer older than the tap cannot undo it.
  int get clock => _clock;
  int _clock = 0;

  bool pausedOf(Torrent t) => _pending[t.hash]?.paused ?? t.paused;

  /// The state string to show for [t]: its own, or a guess at what a pending
  /// tap leads to.
  String stateOf(Torrent t) {
    final paused = pausedOf(t);
    if (paused == t.paused) return t.state;
    if (paused) return t.done ? 'stoppedUP' : 'stoppedDL';
    return t.done ? 'stalledUP' : 'downloading';
  }

  /// Flips [t]. Throws the [ApiException] after taking the change back.
  Future<void> toggle(Torrent t) async {
    final want = !pausedOf(t);
    final running = _pending[t.hash];
    if (running != null && running.acceptedAt == null) {
      // tapped again before the server answered: the loop below follows up
      running.paused = want;
      _notify();
      return;
    }
    final entry = _pending[t.hash] = _Toggle(paused: want);
    _notify();
    try {
      bool sent;
      do {
        sent = entry.paused;
        final verb = sent ? 'pause' : 'resume';
        await _api.post('/api/torrents/${t.hash}/$verb');
      } while (sent != entry.paused);
      entry.acceptedAt = ++_clock;
    } on ApiException {
      _pending.remove(t.hash);
      _notify();
      rethrow;
    }
  }

  /// Compare a fresh answer, requested when [clock] read [asOf], with what is
  /// pending. qBittorrent may need a moment to act, so one disagreeing answer
  /// is forgiven.
  void reconcile(Torrent t, {required int asOf}) {
    final entry = _pending[t.hash];
    final acceptedAt = entry?.acceptedAt;
    if (entry == null || acceptedAt == null || asOf < acceptedAt) return;
    if (entry.paused == t.paused || ++entry.misses >= 2) {
      _pending.remove(t.hash);
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
