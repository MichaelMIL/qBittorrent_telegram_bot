// Formatting helpers mirroring qbit_bot/utils.py so both UIs read the same.

import 'package:qbit_web/torrent_state.dart';

String fmtSize(num n) {
  var v = n.toDouble();
  for (final unit in const ['B', 'KiB', 'MiB', 'GiB', 'TiB']) {
    if (v < 1024) {
      return '${v.toStringAsFixed(v < 10 && unit != 'B' ? 2 : 1)} $unit';
    }
    v /= 1024;
  }
  return '${v.toStringAsFixed(1)} PiB';
}

String fmtSpeed(num bytesPerSec) => '${fmtSize(bytesPerSec)}/s';

String fmtEta(int seconds) {
  if (seconds >= 8640000 || seconds < 0) return '∞';
  final m = seconds ~/ 60;
  final h = m ~/ 60;
  final d = h ~/ 24;
  if (d > 0) return '${d}d ${h % 24}h';
  if (h > 0) return '${h}h ${m % 60}m';
  return '${m}m';
}

String fmtPercent(double fraction) =>
    '${(fraction * 100).toStringAsFixed(fraction >= 1 ? 0 : 1)}%';

String fmtAgo(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 120) return '${d.inMinutes} min ago';
  if (d.inHours < 48) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

String fmtDateTime(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  final now = DateTime.now();
  final sameDay =
      t.year == now.year && t.month == now.month && t.day == now.day;
  final time = '${two(t.hour)}:${two(t.minute)}';
  if (sameDay) return time;
  final year = t.year == now.year ? '' : '/${t.year}';
  return '${two(t.day)}/${two(t.month)}$year $time';
}

/// Human label of a qBittorrent state; see torrent_state.dart for its icon and
/// colour group.
String stateName(String state) => TorrentStateInfo.of(state).label;
