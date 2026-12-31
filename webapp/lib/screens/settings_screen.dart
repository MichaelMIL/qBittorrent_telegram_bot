import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/format.dart';
import 'package:qbit_web/models.dart';
import 'package:qbit_web/screens/config_screen.dart';
import 'package:qbit_web/server_config.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/widgets/common.dart';
import 'package:qbit_web/widgets/password_form.dart';
import 'package:qbit_web/widgets/settings_kit.dart';

/// What a maintenance action reports back.
typedef _Outcome = ({String text, bool ok});

/// One tap on a control; compared by identity.
class _Change {
  _Change(this.shown);

  /// What the control shows meanwhile.
  final Object shown;
}

/// Server status, the way to the server's configuration, tunables (applied
/// immediately, persisted by the backend), category to Plex library map, user
/// access, maintenance actions.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  AppSettings? _settings;
  Map<String, List<int>> _choices = {};
  ApiException? _error;
  List<String>? _categories;
  List<PlexSection>? _sections;
  String? _mapError;

  /// Label of the maintenance action that is running (one at a time).
  String? _running;

  /// A cookie the server didn't take, to offer again.
  String _cookie = '';

  /// The newest change of each control still on its way to the server, shown
  /// as if already made.
  final Map<String, _Change> _pending = {};

  /// Reading and saving the settings happen one after the other. Every answer
  /// has all the settings, so of two at once the later could bring back what
  /// the other had just changed.
  Future<void> _queue = Future.value();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _enqueue(Future<void> Function() step) {
    final done = _queue.then((_) async {
      if (mounted) await step();
    });
    _queue = done.catchError((Object _) {}); // the next step still runs
    return done;
  }

  Future<void> _load() {
    unawaited(AppScope.read(context).refreshStatus());
    unawaited(_loadConfig());
    return _enqueue(_fetch);
  }

  Future<void> _loadConfig({bool retry = false}) async {
    final state = AppScope.read(context);
    final error = await state.config.load(retry: retry);
    if (error != null && mounted) state.onLoadError(error);
  }

  Future<void> _openConfig(String group) =>
      Navigator.of(context).push(ConfigScreen.route(group));

  Future<void> _fetch() async {
    final state = AppScope.read(context);
    try {
      final data = await state.api.get('/api/settings');
      if (!mounted) return;
      setState(() {
        _settings = AppSettings.fromJson(jsonMap(data['settings']));
        _choices = {
          for (final e in jsonMap(data['choices']).entries)
            e.key: [
              if (e.value case final List<dynamic> values)
                for (final v in values)
                  if (v is int) v,
            ],
        };
        _error = null;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      state.onLoadError(e);
      setState(() => _error = e);
    }
  }

  Future<void> _loadPlexMapData() async {
    final api = AppScope.read(context).api;
    setState(() => _mapError = null);
    try {
      final r = await Future.wait([
        api.get('/api/categories'),
        api.get('/api/plex/sections'),
      ]);
      if (!mounted) return;
      setState(() {
        _categories = stringList(r[0]['categories']);
        _sections = [
          for (final s in jsonList(r[1]['sections'])) PlexSection.fromJson(s),
        ];
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _mapError = e.message);
    }
  }

  /// Saves one setting. [slot] names the control, which shows [shown] until
  /// the server has answered, and its old value again if that failed.
  Future<void> _set(
    String key,
    Object? value, {
    required String slot,
    required Object shown,
  }) async {
    final change = _Change(shown);
    setState(() => _pending[slot] = change);
    await _enqueue(() async {
      // tapped again while this one was waiting its turn
      if (_pending[slot] != change) return;
      final state = AppScope.read(context);
      final data = state.settingsUnlocked
          ? await guard(
              context,
              () => state.api.patch('/api/settings', {
                'key': key,
                'value': value,
              }),
            )
          : null; // the change before this one found the settings locked
      if (!mounted) return;
      final saved = data == null ? null : jsonMap(data['settings']);
      if (saved != null) {
        // the user-access switches show the status, not the settings
        final pages = saved['user_pages'];
        state.applySettings(
          saved,
          userPages: key == 'user_pages' && pages is Json ? pages : null,
        );
      }
      setState(() {
        if (saved != null) _settings = AppSettings.fromJson(saved);
        if (_pending[slot] == change) _pending.remove(slot);
      });
    });
  }

  T _shown<T extends Object>(String slot, T saved) =>
      switch (_pending[slot]?.shown) {
        final T value => value,
        _ => saved,
      };

  Future<void> _run(
    String label,
    Future<_Outcome> Function(ApiClient api) action,
  ) async {
    final state = AppScope.read(context);
    setState(() => _running = label);
    final outcome = await guard(context, () => action(state.api));
    if (!mounted) return;
    setState(() => _running = null);
    if (outcome != null) {
      showSnack(context, outcome.text, error: !outcome.ok);
    }
    unawaited(state.refreshStatus());
  }

  Future<_Outcome> _refreshSnapshot(ApiClient api) async {
    final r = await api.post('/api/refresh');
    return (
      text:
          'Refreshed: ${r['torrents']} torrents, ${r['completed']} completed.',
      ok: true,
    );
  }

  Future<_Outcome> _checkFavorites(ApiClient api) async {
    final r = await api.post('/api/favorites/check');
    final found = jsonList(r['notifications']).length;
    return (
      text: switch (found) {
        0 => 'No new episodes for your favorites.',
        1 => '1 new notification, see Activity.',
        _ => '$found new notifications, see Activity.',
      },
      ok: true,
    );
  }

  Future<_Outcome> _checkCookie(ApiClient api) async {
    final r = await api.get('/api/cookie');
    if (r['configured'] != true) {
      return (text: 'No HeBits cookie yet. Set one below.', ok: false);
    }
    return r['valid'] == true
        ? (text: 'Cookie works, logged in as “${r['user']}”.', ok: true)
        : (
            text:
                'The saved cookie no longer works. Log in to HeBits in a '
                'browser and update it.',
            ok: false,
          );
  }

  /// For servers whose configuration can't be edited here; otherwise the
  /// cookie has its place there.
  Future<void> _updateCookie() async {
    final cookie = await promptText(
      context,
      title: 'HeBits cookie',
      hint:
          'Paste the whole Cookie request header: browser DevTools, Network, '
          'any hebits.net request',
      initial: _cookie,
      multiline: true,
      confirm: 'Check and save',
    );
    if (cookie == null || !mounted) return;
    _cookie = cookie;
    await _run('Update cookie', (api) async {
      final r = await api.put('/api/cookie', {'cookie': cookie});
      _cookie = '';
      return (text: 'Cookie saved, logged in as “${r['user']}”.', ok: true);
    });
  }

  Future<_Outcome> _clearCache(ApiClient api) async {
    final r = await api.post('/api/cache/clear');
    final cleared = jsonMap(r['cleared']);
    // the browser keeps its own copy of the posters: drop that too
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    final bytes = cleared['bytes'];
    return (
      text:
          'Cache cleared: ${cleared['covers']} posters, '
          '${fmtSize(bytes is num ? bytes : 0)}.',
      ok: true,
    );
  }

  /// (permission key, title, subtitle) for the user-access switches.
  static const _userPageRows = [
    ('browse', 'Browse', 'Newest series and movies on HeBits'),
    ('search', 'Search', 'Search HeBits and open detail pages'),
    ('add', 'Add torrents', 'Add releases, magnet links and .torrent files'),
    ('library', 'Library', 'See and manage everything in qBittorrent'),
    ('favorites', 'Favorites', 'Starred series, auto-add and defaults'),
    ('activity', 'Activity', 'The notification feed'),
    ('plex', 'Plex', 'Start library scans'),
    ('nas', 'NAS', 'Disk health and storage usage'),
  ];

  static String _cacheSubtitle(Status status) {
    final every = status.cacheClearEveryHours;
    final period = every >= 24 && every % 24 == 0
        ? '${(every / 24).round()} d'
        : '${every.toStringAsFixed(0)} h';
    return [
      if (status.cacheMaxBytes > 0) 'limit ${fmtSize(status.cacheMaxBytes)}',
      if (every > 0)
        'cleared every $period'
      else
        'never cleared automatically (CACHE_CLEAR_HOURS=0)',
      if (status.cacheClearedAt != null)
        'last cleared ${fmtAgo(status.cacheClearedAt!)}',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (!state.settingsUnlocked) return const SettingsLockedView();
    final settings = _settings;
    final error = _error;

    return Scaffold(
      appBar: ContentAppBar(
        maxWidth: 760,
        title: const Text('Settings'),
        actions: [
          if (state.settingsLocked)
            IconButton(
              tooltip: 'Lock settings',
              icon: const Icon(Icons.lock_outline),
              onPressed: state.lockSettings,
            ),
          IconButton(
            tooltip: 'Reload',
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
          const SizedBox(width: Space.xs),
        ],
      ),
      body: settings == null
          ? (error == null
                ? const SkeletonList(maxWidth: 760)
                : ErrorState(
                    title: error.title,
                    message: error.message,
                    onRetry: () {
                      setState(() => _error = null);
                      unawaited(_load());
                    },
                  ))
          : Column(
              children: [
                if (error != null) StaleBanner(onRetry: _load),
                Expanded(
                  child: ContentWidth(
                    maxWidth: 760,
                    padding: const EdgeInsets.fromLTRB(
                      Space.lg,
                      0,
                      Space.lg,
                      Space.xxl,
                    ),
                    builder: (context, padding) => ListView(
                      padding: padding,
                      children: _sectionsFor(state, settings),
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  List<Widget> _sectionsFor(AppState state, AppSettings s) {
    final status = state.status;
    final config = state.config.value;
    return [
      if (status != null) ...[
        const SectionTitle('Status'),
        _StatusCard(status),
      ],

      SectionTitle(
        'Server configuration',
        // with large text it would squeeze the title; the banner says it too
        trailing:
            state.config.restartPending &&
                MediaQuery.textScalerOf(context).scale(1) <= 1.3
            ? ToneChip(
                'Needs restart',
                tone: context.appColors.warn,
                icon: Icons.restart_alt,
              )
            : null,
      ),
      if (state.config.lockedOpen) ...[
        AdminPasswordBanner(
          onSetPassword: config?.group('access') != null
              ? () => _openConfig('access')
              : null,
        ),
        const SizedBox(height: Space.sm),
      ],
      if (state.config.restartPending) ...[
        const RestartBanner(),
        const SizedBox(height: Space.sm),
      ],
      _ConfigIndex(
        config: state.config,
        onOpen: _openConfig,
        onRetry: () => _loadConfig(retry: true),
      ),

      const SectionTitle('Automation'),
      SettingsGroup(
        children: [
          _picker(
            icon: Icons.new_releases_outlined,
            title: 'Look for new episodes',
            subtitle: 'How often your favorites are checked',
            key: 'fav_check_hours',
            value: s.favCheckHours,
            format: (v) => 'every $v h',
          ),
          _picker(
            icon: Icons.notifications_none,
            title: 'Watch running downloads',
            subtitle: 'How soon you hear that a download has finished',
            key: 'watch_poll_seconds',
            value: s.watchPollSeconds,
            format: (v) => 'every $v s',
          ),
          _picker(
            icon: Icons.hourglass_empty,
            title: 'Stuck-download alert',
            subtitle: 'Warn when a watched download stands still this long',
            key: 'stall_alert_hours',
            value: s.stallAlertHours,
            format: (v) => v == 0 ? 'off' : 'after $v h',
          ),
          _picker(
            icon: Icons.sync,
            title: 'qBittorrent snapshot',
            subtitle:
                'How often the list behind the “downloaded” marks is saved',
            key: 'qbit_refresh_hours',
            value: s.qbitRefreshHours,
            format: (v) => 'every $v h',
          ),
        ],
      ),

      const SectionTitle('Plex'),
      SettingsGroup(
        children: [
          SwitchListTile(
            secondary: const Icon(Icons.movie_filter_outlined),
            title: const Text('Auto-scan Plex after downloads'),
            subtitle: Text(
              _shown('auto_plex_scan', s.autoPlexScan)
                  ? 'The matching library is scanned when a download finishes'
                  : 'Finished downloads offer a “Scan Plex” button instead',
            ),
            value: _shown('auto_plex_scan', s.autoPlexScan),
            onChanged: (v) => _set(
              'auto_plex_scan',
              v,
              slot: 'auto_plex_scan',
              shown: v,
            ),
          ),
          _plexMap(s),
        ],
      ),

      const SectionTitle('HeBits'),
      SettingsGroup(
        children: [
          _action(
            'Check cookie',
            icon: Icons.verified_user_outlined,
            subtitle: 'See whether the saved login still works',
            run: _checkCookie,
          ),
          if (config?.group('hebits') != null)
            ListTile(
              leading: const Icon(Icons.cookie_outlined),
              title: const Text('Update cookie'),
              subtitle: const Text('Under Server configuration, HeBits'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _openConfig('hebits'),
            )
          else
            ListTile(
              leading: const Icon(Icons.cookie_outlined),
              title: const Text('Update cookie'),
              subtitle: const Text(
                'Paste the Cookie header from your logged-in browser',
              ),
              trailing: _running == 'Update cookie'
                  ? const BusySpinner()
                  : const Icon(Icons.chevron_right),
              onTap: _running == null ? _updateCookie : null,
            ),
        ],
      ),

      const SectionTitle('User access'),
      SettingsGroup(
        children: [
          if (status != null && !status.userLogin)
            if (config?.group('access') != null)
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: const Text('No user login configured'),
                subtitle: const Text(
                  'Set a user password to give someone a restricted login; '
                  'the switches below then decide what they see.',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openConfig('access'),
              )
            else
              const ListTile(
                leading: Icon(Icons.info_outline),
                title: Text('No user login configured'),
                subtitle: Text(
                  'Set USER_PASSWORD next to ADMIN_PASSWORD in the '
                  "server's .env to give someone a restricted login; "
                  'the switches below then decide what they see.',
                ),
              ),
          for (final (page, title, subtitle) in _userPageRows)
            SwitchListTile(
              title: Text(title),
              subtitle: Text(subtitle),
              value: _shown('page:$page', status?.userPages[page] ?? false),
              onChanged: (v) => _set(
                'user_pages',
                {page: v},
                slot: 'page:$page',
                shown: v,
              ),
            ),
        ],
      ),

      const SectionTitle('Maintenance'),
      SettingsGroup(
        children: [
          _action(
            'Refresh qBittorrent list',
            icon: Icons.sync,
            subtitle: 'Read the torrent snapshot again now',
            run: _refreshSnapshot,
          ),
          _action(
            'Check favorites now',
            icon: Icons.new_releases_outlined,
            subtitle: 'Look for new episodes without waiting',
            run: _checkFavorites,
          ),
          if (status != null)
            ControlRow(
              icon: Icons.image_outlined,
              title:
                  'Poster cache: ${status.cacheCovers} posters, '
                  '${fmtSize(status.cacheBytes)}',
              subtitle: _cacheSubtitle(status),
              control: OutlinedButton(
                onPressed: _running == null
                    ? () => _run('Clear cache', _clearCache)
                    : null,
                child: _running == 'Clear cache'
                    ? const BusySpinner()
                    : const Text('Clear cache'),
              ),
            ),
        ],
      ),

      const SectionTitle('Connection'),
      SettingsGroup(
        children: [
          ControlRow(
            icon: Icons.dns_outlined,
            title: state.api.baseUrl,
            subtitle: [
              if (state.authRequired)
                'Logged in as ${state.role}'
              else
                'No password (ADMIN_PASSWORD is empty)',
              if (state.settingsLocked) 'settings protected',
            ].join(' · '),
            control: OutlinedButton(
              onPressed: state.logout,
              child: Text(state.authRequired ? 'Log out' : 'Change server'),
            ),
          ),
        ],
      ),
    ];
  }

  Widget _action(
    String label, {
    required IconData icon,
    required String subtitle,
    required Future<_Outcome> Function(ApiClient api) run,
  }) => ListTile(
    leading: Icon(icon),
    title: Text(label),
    subtitle: Text(subtitle),
    trailing: _running == label
        ? const BusySpinner()
        : const Icon(Icons.play_arrow_outlined),
    onTap: _running == null ? () => _run(label, run) : null,
  );

  Widget _picker({
    required IconData icon,
    required String title,
    required String subtitle,
    required String key,
    required int value,
    required String Function(int) format,
  }) {
    final shown = _shown(key, value);
    // a value set elsewhere (the bot, by hand) may not be among the choices
    final choices = {...?_choices[key], shown}.toList()..sort();
    return ControlRow(
      icon: icon,
      title: title,
      subtitle: subtitle,
      control: AppDropdown<int>(
        label: title,
        value: shown,
        items: {for (final c in choices) c: format(c)},
        onChanged: (v) => _set(key, v, slot: key, shown: v),
      ),
    );
  }

  Widget _plexMap(AppSettings s) {
    final categories = _categories;
    final sections = _sections;
    final error = _mapError;
    return ExpansionTile(
      shape: const Border(),
      leading: const Icon(Icons.account_tree_outlined),
      title: const Text('Libraries by category'),
      subtitle: Text(
        s.plexMap.isEmpty
            ? 'Every category scans all libraries'
            : '${s.plexMap.length} mapped, the others scan all libraries',
      ),
      onExpansionChanged: (open) {
        if (open && _categories == null) unawaited(_loadPlexMapData());
      },
      children: [
        if (error != null)
          Padding(
            padding: const EdgeInsets.all(Space.lg),
            child: Column(
              children: [
                FormError(error),
                const SizedBox(height: Space.sm),
                TextButton(
                  onPressed: _loadPlexMapData,
                  child: const Text('Retry'),
                ),
              ],
            ),
          )
        else if (categories == null || sections == null)
          const Padding(
            padding: EdgeInsets.all(Space.lg),
            child: LinearProgressIndicator(semanticsLabel: 'Loading'),
          )
        else if (categories.isEmpty)
          const ListTile(
            title: Text('No categories defined in qBittorrent yet.'),
          )
        else
          for (final category in categories)
            ControlRow(
              icon: Icons.folder_outlined,
              title: category,
              control: AppDropdown<String>(
                label: 'Plex library for $category',
                value: _shown(
                  'map:$category',
                  sections.any((x) => x.key == s.plexMap[category])
                      ? s.plexMap[category]!
                      : '',
                ),
                items: {
                  '': 'All libraries',
                  for (final section in sections) section.key: section.title,
                },
                onChanged: (v) => _set(
                  'plex_map',
                  {category: v.isEmpty ? null : v},
                  slot: 'map:$category',
                  shown: v,
                ),
              ),
            ),
      ],
    );
  }
}

/// The groups of the server's configuration, each opening its editor.
class _ConfigIndex extends StatelessWidget {
  const _ConfigIndex({
    required this.config,
    required this.onOpen,
    required this.onRetry,
  });
  final ServerConfigStore config;
  final ValueChanged<String> onOpen;
  final VoidCallback onRetry;

  static const _icons = <String, IconData>{
    'qbittorrent': Icons.download_outlined,
    'hebits': Icons.cookie_outlined,
    'plex': Icons.movie_filter_outlined,
    'telegram': Icons.send_outlined,
    'web': Icons.language,
    'access': Icons.key_outlined,
    'cache': Icons.image_outlined,
    'nas': Icons.storage_outlined,
    'nas_agent': Icons.lan_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final value = config.value;
    final error = config.error;
    if (config.unsupported) {
      return const SettingsGroup(
        children: [
          ListTile(
            leading: Icon(Icons.system_update_alt),
            title: Text(ConfigUnsupported.title),
            subtitle: Text(ConfigUnsupported.message),
          ),
        ],
      );
    }
    if (value == null) {
      return SettingsGroup(
        children: error == null
            ? const [
                Shimmer(
                  child: Column(
                    children: [SkeletonRow(), SkeletonRow(), SkeletonRow()],
                  ),
                ),
              ]
            : [
                Padding(
                  padding: const EdgeInsets.all(Space.lg),
                  child: Column(
                    children: [
                      FormError(error.message),
                      const SizedBox(height: Space.sm),
                      TextButton(
                        onPressed: onRetry,
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              ],
      );
    }
    return SettingsGroup(
      children: [
        if (error != null) StaleBanner(onRetry: onRetry),
        for (final group in value.groups)
          ListTile(
            leading: Icon(_icons[group.id] ?? Icons.tune),
            title: Text(group.title),
            subtitle:
                group.description.isEmpty &&
                    group.saved == 0 &&
                    !group.fields.any(config.restartDue)
                ? null
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (group.description.isNotEmpty)
                        Text(
                          group.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      if (group.saved > 0 ||
                          group.fields.any(config.restartDue))
                        Padding(
                          padding: const EdgeInsets.only(top: Space.xs),
                          child: Wrap(
                            spacing: Space.sm,
                            runSpacing: Space.xs,
                            children: [
                              if (group.saved > 0)
                                ToneChip(
                                  '${group.saved} saved here',
                                  tone: context.appColors.queued,
                                  icon: Icons.check,
                                ),
                              if (group.fields.any(config.restartDue))
                                ToneChip(
                                  'Restart to apply',
                                  tone: context.appColors.warn,
                                  icon: Icons.restart_alt,
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => onOpen(group.id),
          ),
      ],
    );
  }
}

/// The server at a glance: what it talks to and what it keeps track of.
class _StatusCard extends StatelessWidget {
  const _StatusCard(this.status);
  final Status status;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final updated = status.snapshotUpdated;
    final services = [
      _Fact(Icons.download_outlined, 'qBittorrent', text: status.qbit),
      _Fact(
        Icons.movie_filter_outlined,
        'Plex',
        text:
            '${status.plexUrl.replaceFirst(RegExp('^https?://'), '')} · '
            '${status.plexAuth == 'token' ? 'with token' : 'LAN, no token'}',
      ),
      _Fact(
        Icons.cookie_outlined,
        'HeBits',
        chip: status.cookieConfigured
            ? ToneChip('Cookie saved', tone: colors.ok, icon: Icons.check)
            : ToneChip(
                'No cookie',
                tone: colors.warn,
                icon: Icons.warning_amber,
              ),
      ),
      _Fact(
        Icons.send_outlined,
        'Telegram',
        chip: status.telegram
            ? ToneChip('Bot is on', tone: colors.ok, icon: Icons.check)
            : ToneChip('Web only', tone: colors.neutral),
      ),
    ];
    final counts = [
      _Fact(
        Icons.sync,
        'Snapshot',
        text: status.snapshotTorrents == null
            ? 'none yet'
            : '${status.snapshotTorrents} torrents'
                  '${updated == null ? '' : ', ${fmtAgo(updated)}'}',
      ),
      _Fact(Icons.star_border, 'Favorites', text: '${status.favorites}'),
      _Fact(
        Icons.bookmark_border,
        'Series defaults',
        text: '${status.defaults}',
      ),
      _Fact(
        Icons.notifications_none,
        'Watched',
        text: '${status.watches} running, ${status.history} added so far',
      ),
    ];
    Widget column(List<Widget> facts) =>
        Column(spacing: Space.md, children: facts);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(Space.lg),
        child: LayoutBuilder(
          builder: (context, box) =>
              box.maxWidth < MediaQuery.textScalerOf(context).scale(600)
              ? column([...services, ...counts])
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: column(services)),
                    const SizedBox(width: Space.xl),
                    Expanded(child: column(counts)),
                  ],
                ),
        ),
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.icon, this.label, {this.text, this.chip});
  final IconData icon;
  final String label;
  final String? text;
  final Widget? chip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final name = Text(
      label,
      style: theme.textTheme.bodyMedium?.copyWith(color: muted),
    );
    final value =
        chip ??
        Text(
          text ?? '',
          style: theme.textTheme.bodyMedium?.tabular.copyWith(
            fontWeight: FontWeight.w500,
          ),
        );
    // big text in a narrow card: value below its name
    final stacked = MediaQuery.textScalerOf(context).scale(1) > 1.5;
    return MergeSemantics(
      child: Row(
        children: [
          Icon(icon, size: 20, color: muted),
          const SizedBox(width: Space.md),
          if (stacked)
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [name, value],
              ),
            )
          else ...[
            Expanded(flex: 2, child: name),
            const SizedBox(width: Space.md),
            Expanded(
              flex: 3,
              child: Align(alignment: Alignment.centerLeft, child: value),
            ),
          ],
        ],
      ),
    );
  }
}
