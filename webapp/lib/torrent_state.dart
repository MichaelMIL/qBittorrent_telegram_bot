import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/theme/colors.dart';

/// What a qBittorrent state means to the user; decides the colour.
enum TorrentGroup {
  downloading,

  /// Finished, whether it seeds, idles or is paused.
  complete,

  /// Paused before it finished.
  paused,

  /// Waiting or doing disk work: queued, checking, allocating, moving.
  queued,
  stalled,
  error,

  /// A state this app has never heard of (neutral colour).
  unknown;

  /// `t.group.tone(context).color`
  Tone tone(BuildContext context) {
    final colors = context.appColors;
    return switch (this) {
      TorrentGroup.downloading => colors.downloading,
      TorrentGroup.complete => colors.complete,
      TorrentGroup.paused => colors.paused,
      TorrentGroup.queued => colors.queued,
      TorrentGroup.stalled => colors.stalled,
      TorrentGroup.error => colors.error,
      TorrentGroup.unknown => colors.neutral,
    };
  }
}

/// Group, label and glyph of one qBittorrent state string.
@immutable
class TorrentStateInfo {
  const TorrentStateInfo(this.group, this.label, this.icon);

  /// Never fails: a state missing from [torrentStates] keeps its raw name as
  /// the label, so a new qBittorrent version stays readable.
  factory TorrentStateInfo.of(String state) =>
      torrentStates[state] ??
      TorrentStateInfo(
        TorrentGroup.unknown,
        state.isEmpty ? 'Unknown' : state,
        Icons.help_outline,
      );

  final TorrentGroup group;
  final String label;
  final IconData icon;
}

const _paused = TorrentStateInfo(TorrentGroup.paused, 'Paused', Icons.pause);

/// Where a finished torrent comes to rest in qBittorrent 5 once it has reached
/// its share limit, so it must not look like an interrupted download.
const _completePaused = TorrentStateInfo(
  TorrentGroup.complete,
  'Complete · paused',
  Icons.check,
);

/// Every state in the qBittorrent Web API. `pausedX` (v4) and `stoppedX` (v5)
/// are the same thing, so they share one label.
const torrentStates = <String, TorrentStateInfo>{
  'downloading': TorrentStateInfo(
    TorrentGroup.downloading,
    'Downloading',
    Icons.arrow_downward,
  ),
  'forcedDL': TorrentStateInfo(
    TorrentGroup.downloading,
    'Downloading (forced)',
    Icons.arrow_downward,
  ),
  'metaDL': TorrentStateInfo(
    TorrentGroup.downloading,
    'Fetching metadata',
    Icons.manage_search,
  ),
  'forcedMetaDL': TorrentStateInfo(
    TorrentGroup.downloading,
    'Fetching metadata (forced)',
    Icons.manage_search,
  ),
  'uploading': TorrentStateInfo(
    TorrentGroup.complete,
    'Seeding',
    Icons.arrow_upward,
  ),
  'forcedUP': TorrentStateInfo(
    TorrentGroup.complete,
    'Seeding (forced)',
    Icons.arrow_upward,
  ),
  'stalledUP': TorrentStateInfo(
    TorrentGroup.complete,
    'Complete',
    Icons.check,
  ),
  'stalledDL': TorrentStateInfo(
    TorrentGroup.stalled,
    'Stalled',
    Icons.hourglass_empty,
  ),
  'pausedDL': _paused,
  'stoppedDL': _paused,
  'pausedUP': _completePaused,
  'stoppedUP': _completePaused,
  'queuedDL': TorrentStateInfo(TorrentGroup.queued, 'Queued', Icons.schedule),
  'queuedUP': TorrentStateInfo(
    TorrentGroup.queued,
    'Queued (seeding)',
    Icons.schedule,
  ),
  'checkingDL': TorrentStateInfo(
    TorrentGroup.queued,
    'Checking',
    Icons.fact_check_outlined,
  ),
  'checkingUP': TorrentStateInfo(
    TorrentGroup.queued,
    'Checking',
    Icons.fact_check_outlined,
  ),
  'checkingResumeData': TorrentStateInfo(
    TorrentGroup.queued,
    'Checking resume data',
    Icons.fact_check_outlined,
  ),
  'allocating': TorrentStateInfo(
    TorrentGroup.queued,
    'Allocating',
    Icons.pending_outlined,
  ),
  'moving': TorrentStateInfo(
    TorrentGroup.queued,
    'Moving files',
    Icons.drive_file_move_outlined,
  ),
  'error': TorrentStateInfo(
    TorrentGroup.error,
    'Error',
    Icons.error_outline,
  ),
  'missingFiles': TorrentStateInfo(
    TorrentGroup.error,
    'Missing files',
    Icons.folder_off_outlined,
  ),
  'unknown': TorrentStateInfo(
    TorrentGroup.unknown,
    'Unknown',
    Icons.help_outline,
  ),
};
