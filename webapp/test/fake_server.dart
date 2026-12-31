// An in-process stand-in for qbit_web's API so widget tests can exercise
// every screen with realistic data and no qBittorrent / HeBits / Plex.
import 'dart:convert';
import 'dart:io';

class FakeServer {
  FakeServer({this.password = 'secret'});
  final String password;
  late HttpServer _server;
  final List<String> calls = [];
  final Map<String, dynamic> settings = {
    'qbit_refresh_hours': 3,
    'fav_check_hours': 3,
    'watch_poll_seconds': 30,
    'stall_alert_hours': 6,
    'auto_plex_scan': false,
    'plex_map': {'tv': '2'},
  };
  bool favAuto = false;
  bool settingsLocked = false; // SETTINGS_PASSWORD set on the server
  int nasRefreshRequests = 0; // POST /api/nas/refresh count
  DateTime nasReportedAt = DateTime.now().toUtc();
  String? userPassword = 'user'; // null = no USER_PASSWORD on the server
  String get userToken => 'user-tok';
  final Map<String, bool> userPages = {
    'browse': true,
    'search': true,
    'add': true,
    'library': false,
    'favorites': false,
    'activity': false,
    'plex': false,
    'nas': false,
  };
  int cacheClears = 0;
  String get settingsToken => 'settings-$password';

  // ---- GET /api/browse knobs -------------------------------------------
  /// One entry per browse request, as 'cat/page' (the plain [calls] list has
  /// no query string, and browse is all about which page was asked for).
  final List<String> browseCalls = [];

  /// The `genre` query parameter of each browse request ('' when absent).
  final List<String> browseGenres = [];
  int browsePages = 1;

  /// Extra single-release groups per browse page (`<Cat> Fill <page>-<k>`),
  /// to make a page tall enough to scroll.
  int browseFill = 0;

  /// Non-200 makes every browse request fail with [browseDetail].
  int browseStatus = 200;
  String browseDetail = 'HeBits cookie expired — set it again in Settings.';

  /// Answer with zero groups (the "nothing new" empty state).
  bool browseEmpty = false;

  /// Include a group with no releases, which the grid has to skip.
  bool browseGhost = false;

  /// Per-'cat/page' server-side delay, to make response races deterministic.
  final Map<String, Duration> browseDelay = {};

  // ---- /api/torrents knobs ---------------------------------------------
  /// Non-200 makes GET /api/torrents fail with [torrentsDetail].
  int torrentsStatus = 200;
  String torrentsDetail =
      "Can't reach qBittorrent. Is the Web UI enabled and the host reachable?";

  /// Server-side delay of GET /api/torrents by its `tag` ('' = unfiltered).
  final Map<String, Duration> torrentsDelay = {};

  /// Non-200 makes pause and resume fail with [toggleDetail].
  int toggleStatus = 200;
  String toggleDetail = 'qBittorrent error: Conflict';

  /// Server-side delay of pause and resume.
  Duration toggleDelay = Duration.zero;

  /// Whether pause and resume change what later answers say (a real server's
  /// torrents do, a moment later).
  bool toggleApplies = true;

  /// How often [call] ('GET /api/torrents') was made.
  int count(String call) => calls.where((c) => c == call).length;

  /// gids passed to POST /api/favorites.
  final List<String> favAdded = [];

  /// Favorites starred during the test, on top of the built-in one.
  final List<Map<String, dynamic>> starred = [];

  // ---- knobs for any endpoint, by 'METHOD /path' ------------------------
  /// Calls that fail with a 502 and [failDetail].
  final Set<String> failing = {};
  String failDetail = 'Something is down.';

  /// Server-side delay before a call is handled.
  final Map<String, Duration> delays = {};

  /// Canned answers instead of the built-in ones.
  final Map<String, Object> answers = {};

  /// The last JSON body of each call that had one.
  final Map<String, Map<String, dynamic>> bodies = {};

  /// Server-side delay of GET /api/search by its `q`.
  final Map<String, Duration> searchDelay = {};

  /// 'q/cat/page' of each search request.
  final List<String> searches = [];

  // ---- /api/config -------------------------------------------------------
  /// False for a server from before the endpoint (404).
  bool configSupported = true;

  /// What was saved from the app, by key; the rest comes from [configEnv].
  final Map<String, Object?> configSaved = {'QBIT_PASSWORD': 'hunter2'};
  final Map<String, Object?> configEnv = {
    'QBIT_HOST': 'localhost',
    'HEBITS_COOKIE': 'uid=1; pass=2',
    'BOT_TOKEN': '1:abc',
    'ALLOWED_USER_IDS': ['111', '222'],
    'ADMIN_PASSWORD': 'secret',
  };
  bool restartPending = false;

  /// False for a server whose status says nothing about a restart.
  bool statusHasRestart = true;

  /// Answer of the connection test.
  bool configTestOk = true;

  /// Whether changing a password hands out new tokens for this session.
  bool configSession = false;

  /// The bearer token stops working (a changed admin password).
  bool sessionDropped = false;

  /// False for a server whose config says nothing about `locked_open`, what a
  /// reset leads to, or which values wait for a restart.
  bool configModern = true;

  /// No admin or settings password: nobody has to log in, and only the
  /// passwords can be changed.
  bool lockedOpen = false;

  /// The nas_agent keys the agent's own .env has a value for; null when no
  /// agent says.
  Set<String>? agentSet;

  /// Answers with an error, by 'METHOD /path', before anything else is looked
  /// at: the status and the body.
  final Map<String, (int, Map<String, Object>)> refusals = {};

  /// Values saved since the last restart that need one.
  final Set<String> restartKeys = {};

  static const _accessKeys = {
    'ADMIN_PASSWORD',
    'USER_PASSWORD',
    'SETTINGS_PASSWORD',
  };
  static const needPassword =
      'Set an admin password first — without one, anyone on your network '
      'could change these.';
  static const needAddress =
      'Open the app by its IP address, like http://192.168.1.5:8765. Other '
      'names only work once an admin password is set.';
  static const tooManyTries =
      'Too many wrong passwords. Try again in a few seconds.';
  static const badCookie =
      "HeBits doesn't recognize that session, or can't be reached. Copy the "
      'whole Cookie header while logged in.';
  static const badHost =
      'Must be an IP address of this machine, 0.0.0.0 or localhost.';
  static const badNasReset =
      'Enter the NAS password. Going back to the one in .env needs the agent '
      'token from there too.';

  /// Extra groups, for schemas from the future.
  final List<Map<String, dynamic>> extraConfigGroups = [];

  static Map<String, dynamic> configField(
    String key,
    String label,
    String type, {
    Object? def,
    Map<String, dynamic> more = const {},
  }) => {
    'key': key,
    'label': label,
    'help': '',
    'type': type,
    'restart': false,
    if (type != 'secret') 'default': def,
    ...more,
  };

  List<Map<String, dynamic>> get configSchema => [
    {
      'id': 'qbittorrent',
      'title': 'qBittorrent',
      'description': 'Connection to the qBittorrent Web UI.',
      'test': true,
      'fields': [
        configField(
          'QBIT_HOST',
          'Host',
          'text',
          def: 'localhost',
          more: {'help': 'Hostname or IP of the qBittorrent Web UI.'},
        ),
        configField(
          'QBIT_PORT',
          'Port',
          'int',
          def: 8080,
          more: {'min': 1, 'max': 65535},
        ),
        configField('QBIT_USERNAME', 'Username', 'text', def: 'admin'),
        configField('QBIT_PASSWORD', 'Password', 'secret'),
      ],
    },
    {
      'id': 'hebits',
      'title': 'HeBits',
      'description': 'Session used to search and download from HeBits.',
      'test': true,
      'fields': [
        configField(
          'HEBITS_COOKIE',
          'Session cookie',
          'secret',
          more: {'help': 'The whole Cookie request header.'},
        ),
      ],
    },
    {
      'id': 'plex',
      'title': 'Plex',
      'description': 'Server used for library scans.',
      'test': true,
      'fields': [
        configField(
          'PLEX_URL',
          'Address',
          'text',
          def: 'http://localhost:32400',
        ),
        configField('PLEX_TOKEN', 'Token', 'secret'),
      ],
    },
    {
      'id': 'telegram',
      'title': 'Telegram bot',
      'description': 'The bot and who may use it.',
      'test': false,
      'fields': [
        configField(
          'BOT_TOKEN',
          'Bot token',
          'secret',
          more: {
            'restart': true,
          },
        ),
        configField(
          'ALLOWED_USER_IDS',
          'Allowed user IDs',
          'list',
          def: <String>[],
          more: {'placeholder': '123456789'},
        ),
      ],
    },
    {
      'id': 'web',
      'title': 'Web app',
      'description': 'Where this web app is served.',
      'test': false,
      'fields': [
        configField(
          'WEB_ENABLED',
          'Serve the web app',
          'bool',
          def: true,
          more: {'restart': true},
        ),
        configField(
          'WEB_HOST',
          'Listen address',
          'text',
          def: '0.0.0.0',
          more: {'restart': true},
        ),
        configField(
          'WEB_PORT',
          'Port',
          'int',
          def: 8765,
          more: {'min': 1, 'max': 65535, 'restart': true},
        ),
      ],
    },
    {
      'id': 'access',
      'title': 'Passwords',
      'description': 'Logins for this web app.',
      'test': false,
      'fields': [
        configField('ADMIN_PASSWORD', 'Admin password', 'secret'),
        configField('USER_PASSWORD', 'User password', 'secret'),
        configField('SETTINGS_PASSWORD', 'Settings password', 'secret'),
      ],
    },
    {
      'id': 'cache',
      'title': 'Poster cache',
      'description': 'Posters kept on this machine.',
      'test': false,
      'fields': [
        configField(
          'CACHE_CLEAR_HOURS',
          'Clear every',
          'float',
          def: 168.0,
          more: {'min': 0, 'max': 8760, 'unit': 'h'},
        ),
        configField(
          'CACHE_JPEG_QUALITY',
          'JPEG quality',
          'choice',
          def: 82,
          more: {
            'choices': [
              {'value': 60, 'label': 'Small files'},
              {'value': 82, 'label': 'Balanced'},
              {'value': 95, 'label': 'Best looking'},
            ],
          },
        ),
      ],
    },
    {
      'id': 'nas',
      'title': 'NAS page and alerts',
      'description': 'What the NAS page shows and when it alerts.',
      'test': false,
      'fields': [
        configField('AGENT_TOKEN', 'Agent token', 'secret'),
        configField(
          'NAS_USAGE_ALERT_PERCENT',
          'Volume usage alert',
          'int',
          def: 90,
          more: {
            'min': 1,
            'max': 100,
            'unit': '%',
            'help': 'Alert when a volume is this full.',
          },
        ),
      ],
    },
    {
      'id': 'nas_agent',
      'title': 'NAS connection',
      'description': 'How the agent next to the NAS reaches it.',
      'test': false,
      'fields': [
        configField(
          'QNAP_HOST',
          'NAS address',
          'text',
          def: '',
          more: {'placeholder': '192.168.1.30'},
        ),
        configField('QNAP_SSL', 'Verify HTTPS certificate', 'bool', def: false),
        configField('QNAP_PASSWORD', 'Password', 'secret'),
      ],
    },
    ...extraConfigGroups,
  ];

  Map<String, dynamic> get configJson => {
    'restart_pending': restartPending,
    if (configModern) 'locked_open': lockedOpen,
    'groups': [
      for (final group in configSchema)
        {
          ...group,
          'fields': [
            for (final f in group['fields'] as List<Map<String, dynamic>>)
              _withValue(f),
          ],
        },
    ],
  };

  Map<String, dynamic> _withValue(Map<String, dynamic> field) {
    final key = field['key'] as String;
    final saved = configSaved.containsKey(key);
    final env = configEnv.containsKey(key);
    final value = saved
        ? configSaved[key]
        : env
        ? configEnv[key]
        : field['default'];
    return {
      'value': field['type'] == 'secret' ? null : value,
      if (field['type'] == 'secret') 'is_set': '${value ?? ''}'.isNotEmpty,
      'source': saved
          ? 'saved'
          : env
          ? 'env'
          : 'default',
      if (configModern && key.startsWith('QNAP_'))
        'set_on_agent': agentSet?.contains(key),
      if (configModern) ...{
        'reset_source': env ? 'env' : 'default',
        if (field['type'] == 'secret')
          'reset_is_set': '${configEnv[key] ?? ''}'.isNotEmpty
        else
          'reset_value': env ? configEnv[key] : field['default'],
        'restart_pending': restartPending && restartKeys.contains(key),
      },
      ...field,
    };
  }

  /// Like the real one: whoever has the agent token gets the NAS password, so
  /// the token only moves for someone who types that password.
  String? _nasPasswordExposed(Map<String, dynamic> values) {
    Object? before(String key) => configSaved[key] ?? configEnv[key];
    // the value of [key] if [values] were saved
    Object? after(String key) =>
        !values.containsKey(key) ? before(key) : values[key] ?? configEnv[key];
    if ('${after('QNAP_PASSWORD') ?? ''}'.isEmpty ||
        values['QNAP_PASSWORD'] != null) {
      return null;
    }
    final tokenSaved = values.containsKey('AGENT_TOKEN')
        ? values['AGENT_TOKEN'] != null
        : configSaved.containsKey('AGENT_TOKEN');
    if (values.containsKey('QNAP_PASSWORD') && !tokenSaved) return null;
    return [
      'AGENT_TOKEN',
      'QNAP_PASSWORD',
    ].where((k) => '${after(k) ?? ''}' != '${before(k) ?? ''}').firstOrNull;
  }

  /// All or nothing, like the real one.
  Map<String, String> _saveConfig(Map<String, dynamic> values) {
    final fields = {
      for (final g in configSchema)
        for (final f in g['fields'] as List<Map<String, dynamic>>)
          f['key'] as String: f,
    };
    final errors = <String, String>{};
    for (final MapEntry(:key, :value) in values.entries) {
      final f = fields[key];
      if (f == null) {
        errors[key] = 'Unknown setting.';
      } else if (value is num && f['max'] is num) {
        if (value < (f['min'] as num) || value > (f['max'] as num)) {
          errors[key] = 'Must be between ${f['min']} and ${f['max']}.';
        }
      } else if (key == 'HEBITS_COOKIE' && value == 'stale') {
        errors[key] = badCookie;
      } else if (key == 'WEB_HOST' && value == 'nas.local') {
        errors[key] = badHost;
      } else if (key == 'AGENT_TOKEN' && '$value'.contains(' ')) {
        errors[key] = 'Must not contain spaces.';
      } else if (f['type'] == 'text' && value is String) {
        if (value.isEmpty || value.contains(' ')) {
          errors[key] = 'Must be a hostname or IP address.';
        }
      }
    }
    if (_nasPasswordExposed(values) case final key?
        when !errors.containsKey(key)) {
      errors[key] = key == 'AGENT_TOKEN'
          ? 'Enter the NAS password again when changing the agent token.'
          : badNasReset;
    }
    if (errors.isNotEmpty) return errors;
    for (final MapEntry(:key, :value) in values.entries) {
      if (value == null) {
        configSaved.remove(key);
      } else {
        configSaved[key] = value;
      }
      if (fields[key]!['restart'] == true) {
        restartPending = true;
        restartKeys.add(key);
      }
    }
    return const {};
  }

  Map<String, dynamic>? seriesDefault = {
    'name': 'Fauda (2015)',
    'tag': 'michael',
    'category': 'tv',
    'resolution': '1080p',
  };

  String get url => 'http://127.0.0.1:${_server.port}';
  String get token => _passwordChanges == 0
      ? 'tok-$password'
      : 'tok-$password-$_passwordChanges';

  /// Grows with each admin password that comes with new tokens ([configSession]),
  /// which makes the old [token] worthless.
  int _passwordChanges = 0;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_handle);
  }

  Future<void> stop() => _server.close(force: true);

  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path;
    final method = req.method;
    calls.add('$method $path');
    final body = await utf8.decoder.bind(req).join();
    final isJson =
        body.isNotEmpty &&
        req.headers.contentType?.mimeType == 'application/json';
    final json = isJson
        ? jsonDecode(body) as Map<String, dynamic>
        : <String, dynamic>{};
    if (isJson) bodies['$method $path'] = json;

    Future<void> send(Object data, {int status = 200}) async {
      req.response.statusCode = status;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(data));
      await req.response.close();
    }

    if (refusals['$method $path'] case (final status, final answer)?) {
      return send(answer, status: status);
    }

    if (path == '/api/auth') {
      return send({
        'required': !lockedOpen,
        'user_login': userPassword != null,
        'settings_locked': settingsLocked,
        'version': 2,
      });
    }
    if (path == '/api/login') {
      if (json['password'] == password) {
        return send({'token': token, 'role': 'admin'});
      }
      if (userPassword != null && json['password'] == userPassword) {
        return send({'token': userToken, 'role': 'user'});
      }
      return send({'detail': 'Wrong password'}, status: 401);
    }
    final auth = req.headers.value('authorization') ?? '';
    final supplied = auth.startsWith('Bearer ')
        ? auth.substring(7)
        : (req.uri.queryParameters['token'] ?? '');
    final role = lockedOpen || supplied == token
        ? 'admin'
        : supplied == userToken
        ? 'user'
        : null;
    if (role == null || sessionDropped) {
      return send({'detail': 'Not authorized'}, status: 401);
    }
    if (role == 'user') {
      // the real server maps endpoint prefixes to pages; mirror the ones
      // the tests touch
      final adminOnly =
          path.startsWith('/api/settings') ||
          path.startsWith('/api/config') ||
          path.startsWith('/api/cookie') ||
          path.startsWith('/api/cache');
      final needsLibrary = path.startsWith('/api/torrents');
      if (adminOnly || (needsLibrary && userPages['library'] != true)) {
        return send({
          'detail': "This page isn't enabled for the user login",
        }, status: 403);
      }
    }

    final toggled = RegExp(
      r'^/api/torrents/(\w+)/(pause|resume)$',
    ).firstMatch(path);
    if (method == 'POST' && toggled != null) {
      if (toggleDelay > Duration.zero) await Future<void>.delayed(toggleDelay);
      if (toggleStatus != 200) {
        return send({'detail': toggleDetail}, status: toggleStatus);
      }
      final t = torrents.firstWhere((t) => t['hash'] == toggled[1]);
      final done = t['progress'] == 1.0;
      if (toggleApplies) {
        t['state'] = toggled[2] == 'pause'
            ? (done ? 'stoppedUP' : 'stoppedDL')
            : (done ? 'stalledUP' : 'downloading');
      }
      return send({'ok': true});
    }

    final unlocked =
        !settingsLocked ||
        req.headers.value('x-settings-token') == settingsToken;

    final call = '$method $path';
    final wait = delays[call];
    if (wait != null) await Future<void>.delayed(wait);
    if (failing.contains(call)) {
      return send({'detail': failDetail}, status: 502);
    }
    if (answers[call] case final answer?) return send(answer);

    switch ((method, path)) {
      case ('POST', '/api/settings/unlock'):
        if (json['password'] != 'lock') {
          return send({'detail': 'Wrong settings password'}, status: 401);
        }
        return send({'token': settingsToken});
      case ('GET' || 'PATCH', '/api/config') when !configSupported:
        return send({'detail': 'Not Found'}, status: 404);
      case ('GET', '/api/config'):
        return send(configJson);
      case ('PATCH' || 'POST', '/api/config' || '/api/config/test')
          when !unlocked:
        return send({
          'detail': 'Settings are locked — enter the settings password',
        }, status: 403);
      case ('PATCH', '/api/config'):
        final values = json['values'] as Map<String, dynamic>;
        if (lockedOpen && !values.keys.every(_accessKeys.contains)) {
          return send({'detail': needPassword}, status: 403);
        }
        final errors = _saveConfig(values);
        if (errors.isNotEmpty) {
          return send({
            'detail': 'Some values are not valid.',
            'errors': errors,
          }, status: 422);
        }
        if (values.containsKey('ADMIN_PASSWORD')) {
          if (configSession) {
            _passwordChanges++;
          } else {
            sessionDropped = true;
          }
        }
        if (values['ADMIN_PASSWORD'] == '' && !settingsLocked) {
          lockedOpen = true; // nothing left that asks for a password
        }
        if ('${values['ADMIN_PASSWORD'] ?? ''}'.isNotEmpty ||
            '${values['SETTINGS_PASSWORD'] ?? ''}'.isNotEmpty) {
          lockedOpen = false;
        }
        if (values.containsKey('SETTINGS_PASSWORD') && configSession) {
          settingsLocked = '${values['SETTINGS_PASSWORD'] ?? ''}'.isNotEmpty;
        }
        final admin = values.containsKey('ADMIN_PASSWORD');
        final settingsChanged = values.containsKey('SETTINGS_PASSWORD');
        return send({
          ...configJson,
          // "" says that no token is needed anymore
          if (configSession && (admin || settingsChanged))
            'session': {
              if (admin)
                'token': '${values['ADMIN_PASSWORD'] ?? ''}'.isEmpty
                    ? ''
                    : token,
              if (settingsChanged)
                'settings_token': settingsLocked ? settingsToken : '',
            },
        });
      case ('POST', '/api/config/test') when lockedOpen:
        return send({'detail': needPassword}, status: 403);
      case ('POST', '/api/config/test'):
        return send(
          configTestOk
              ? {'ok': true, 'message': 'Connected to ${json['group']}.'}
              : {'ok': false, 'message': "Can't reach ${json['group']}."},
        );
      case ('POST', '/api/cache/clear'):
        if (!unlocked) {
          return send({'detail': 'Settings are locked'}, status: 403);
        }
        cacheClears++;
        return send({
          'cleared': {'covers': 7, 'bytes': 123456},
          'cache': {'covers': 0, 'bytes': 0, 'clear_every_hours': 24},
        });
      case ('GET', '/api/status'):
        return send({
          'snapshot': {
            'torrents': 42,
            'updated': DateTime.now().toUtc().toIso8601String(),
          },
          'favorites': 1,
          'history': 12,
          'watches': 2,
          'defaults': 1,
          'cookie_configured': true,
          'plex_url': 'http://localhost:32400',
          'plex_auth': 'lan',
          'qbit': 'localhost:8080',
          'telegram': true,
          'settings': settings,
          'unread_events': 3,
          if (configSupported && statusHasRestart)
            'restart_pending': restartPending,
          'settings_locked': settingsLocked,
          'role': role,
          'user_login': userPassword != null,
          'user_pages': userPages,
          'cache': {
            'covers': 7,
            'bytes': 123456,
            'max_bytes': 1073741824,
            'clear_every_hours': 168,
            'cleared_at': null,
          },
        });
      case ('GET', '/api/settings'):
        return send({
          'settings': settings,
          'choices': {
            'qbit_refresh_hours': [1, 2, 3, 6, 12, 24],
            'fav_check_hours': [1, 2, 3, 6, 12, 24],
            'watch_poll_seconds': [15, 30, 60, 120],
            'stall_alert_hours': [0, 3, 6, 12, 24],
          },
          'resolutions': ['2160p', '1080p', '720p', '480p'],
          'hebits_cats': <String, String>{},
        });
      case ('PATCH', '/api/settings'):
        if (!unlocked) {
          return send({'detail': 'Settings are locked'}, status: 403);
        }
        if (json['key'] == 'user_pages') {
          for (final e in (json['value'] as Map).entries) {
            userPages['${e.key}'] = e.value == true;
          }
          settings['user_pages'] = userPages;
          return send({'settings': settings});
        }
        settings[json['key'] as String] = json['value'];
        return send({'settings': settings});
      case ('GET', '/api/search'):
        final search = req.uri.queryParameters;
        searches.add('${search['q']}/${search['cat']}/${search['page']}');
        final slow = searchDelay[search['q']];
        if (slow != null) await Future<void>.delayed(slow);
        return send({
          'query': req.uri.queryParameters['q'],
          'cat': 'a',
          'page': 1,
          'pages': 2,
          'groups': [fauda, movie],
        });
      case ('GET', '/api/browse'):
        final cat = req.uri.queryParameters['cat'] ?? '';
        final page = int.tryParse(req.uri.queryParameters['page'] ?? '1') ?? 1;
        browseCalls.add('$cat/$page');
        final genre = req.uri.queryParameters['genre'] ?? '';
        browseGenres.add(genre);
        final delay = browseDelay['$cat/$page'];
        if (delay != null) await Future<void>.delayed(delay);
        if (browseStatus != 200) {
          return send({'detail': browseDetail}, status: browseStatus);
        }
        return send({
          'cat': cat,
          'page': page,
          'pages': browsePages,
          'genre': genre.isEmpty ? null : genre,
          'genres': [
            {'tag': 'דרמה', 'label': 'Drama'},
            {'tag': 'קומדיה', 'label': 'Comedy'},
          ],
          'groups': browseEmpty ? <Object>[] : browseGroups(cat, page),
        });
      case ('GET', '/api/group'):
        return send(fauda);
      case ('GET', '/api/torrents'):
        final tag = req.uri.queryParameters['tag'] ?? '';
        final category = req.uri.queryParameters['category'] ?? '';
        final delay = torrentsDelay[tag];
        if (delay != null) await Future<void>.delayed(delay);
        if (torrentsStatus != 200) {
          return send({'detail': torrentsDetail}, status: torrentsStatus);
        }
        return send({
          'torrents': [
            for (final t in torrents)
              if ((tag.isEmpty || (t['tags']! as List).contains(tag)) &&
                  (category.isEmpty || t['category'] == category))
                t,
          ],
        });
      case ('GET', '/api/torrents/aaa'):
        return send(torrents[0]);
      case ('POST', '/api/torrents/aaa/tags'):
        return send(torrents[0]);
      case ('DELETE', '/api/torrents/aaa'):
        return send({
          'ok': true,
          'name': torrents[0]['name'],
          'files_deleted': false,
        });
      case ('GET', '/api/tags'):
        return send({
          'tags': ['michael', 'kids'],
        });
      case ('GET', '/api/categories'):
        return send({
          'categories': ['movies', 'tv'],
        });
      case ('GET', '/api/favorites'):
        return send({
          'favorites': [
            {
              'gid': '1234',
              'name': 'Fauda (2015)',
              'query': 'Fauda',
              'auto': favAuto,
              'last_ep': [5, 10],
              'default': seriesDefault,
              'default_label': seriesDefault == null
                  ? null
                  : '🏷 michael + 📁 tv + 📐 1080p',
            },
            ...starred,
          ],
        });
      case ('POST', '/api/favorites'):
        favAdded.add('${json['gid']}');
        starred.add({...json, 'auto': false, 'default': null});
        return send({'gid': json['gid'], 'name': json['name'], 'auto': false});
      case ('PATCH', '/api/favorites/1234'):
        favAuto = json['auto'] == true;
        return send({'gid': '1234', 'name': 'Fauda (2015)', 'auto': favAuto});
      case ('POST', '/api/favorites/check'):
        return send({'notifications': <Object>[]});
      case ('GET', '/api/defaults'):
        return send({
          'defaults': {'1234': seriesDefault},
        });
      case ('PUT', '/api/defaults/1234'):
        seriesDefault = json;
        return send({'gid': '1234', 'default': json, 'label': 'saved'});
      case ('DELETE', '/api/defaults/1234'):
        seriesDefault = null;
        return send({'ok': true});
      case ('POST', '/api/add/hebits'):
        return send({
          'ok': true,
          'name': json['title'],
          'hash': 'h',
          'watched': true,
          'offer_default': json['category'] != null && seriesDefault == null,
          'gid': json['gid'],
          'series': json['series'],
        });
      case ('GET', '/api/events'):
        return send({'events': events, 'unread': 3});
      case ('POST', '/api/events/read'):
        for (final e in events) {
          e['read'] = true;
        }
        return send({'ok': true});
      case ('POST', '/api/nas/refresh'):
        nasRefreshRequests++;
        // pretend the agent answered right away
        nasReportedAt = DateTime.now().toUtc().add(const Duration(seconds: 1));
        return send({
          'requested': <String>['qnap'],
        });
      case ('GET', '/api/nas'):
        return send({
          'configured': true,
          'thresholds': {'usage_percent': 90, 'disk_temp_c': 55},
          'refresh': {
            'timeout_seconds': 45,
            'poll_seconds': 2,
            'page_reload_seconds': 60,
            'stale_after_minutes': 15,
          },
          'agents': [
            {
              'name': 'qnap',
              'received_at': nasReportedAt.toIso8601String(),
              'online': true,
              'alerts': ['disk:2:temp', 'vol:DataVol1:usage'],
              'report': {
                'kind': 'qnap',
                'ok': true,
                'error': null,
                'system': {
                  'name': 'Media NAS',
                  'model': 'TS-464',
                  'firmware': '5.2.0',
                  'health': 'good',
                  'uptime_seconds': 864000,
                  'temp_c': 41,
                  'cpu_percent': 7.5,
                  'cpu_temp_c': 48,
                  'memory_total_mb': 7800,
                  'memory_free_mb': 5100,
                },
                'disks': [
                  {
                    'slot': 1,
                    'model': 'WD Red 8TB',
                    'serial': 'X1',
                    'capacity': '7.28 TB',
                    'type': 'hdd',
                    'health': 'good',
                    'temp_c': 38,
                  },
                  {
                    'slot': 2,
                    'model': 'WD Red 8TB',
                    'serial': 'X2',
                    'capacity': '7.28 TB',
                    'type': 'hdd',
                    'health': 'good',
                    'temp_c': 61,
                  },
                ],
                'volumes': [
                  {
                    'label': 'DataVol1',
                    'status': 'Ready',
                    'total_bytes': 14000000000000,
                    'free_bytes': 900000000000,
                    'used_percent': 93.6,
                    'folders': [
                      {'name': 'Media', 'used_bytes': 9000000000000},
                    ],
                  },
                ],
              },
            },
          ],
        });
      case ('GET', '/api/plex/sections'):
        return send({'sections': sections});
      case ('POST', '/api/plex/scan'):
        return send({'scanning': sections});
      case ('GET', '/api/cookie'):
        return send({'configured': true, 'valid': true, 'user': 'michael'});
      case ('POST', '/api/refresh'):
        return send({'torrents': 42, 'completed': 40});
      case ('GET', '/api/cover'):
        req.response.statusCode = 404;
        return req.response.close();
    }
    return send({'detail': 'no fake for $method $path'}, status: 404);
  }

  static Map<String, dynamic> release(
    int id,
    String title,
    String res,
    int seeders, {
    bool free = false,
    bool snatched = false,
    Map<String, dynamic>? local,
    int season = 5,
  }) => {
    'id': id,
    'title': title,
    'resolution': res,
    'codec': 'H.264',
    'container': 'MKV',
    'subs': 'Hebrew',
    'size': 2040109465,
    'seeders': seeders,
    'leechers': 3,
    'snatches': 120,
    'free': free,
    'snatched': snatched,
    'local': local,
    'episode': RegExp(r'S\d\dE\d\d').firstMatch(title)?.group(0) ?? '',
    'season': season,
  };

  Map<String, dynamic> get fauda => {
    'gid': '1234',
    'name_en': 'Fauda',
    'name_he': 'פאודה',
    'year': '2015',
    'cover': 'https://example.com/fauda.jpg',
    'imdb': 'https://www.imdb.com/title/tt4565380/',
    'cat': '📺 TV',
    'favorite': true,
    'auto': favAuto,
    'default': seriesDefault,
    'torrents': [
      release(1, 'Fauda.S05E11.1080p.WEB.H264-NTb', '1080p', 437, free: true),
      release(
        2,
        'Fauda.S05E10.1080p.WEB.H264-NTb',
        '1080p',
        200,
        snatched: true,
        local: {'status': 'done'},
      ),
      release(
        3,
        'Fauda.S05E09.720p.WEB.H264-NTb',
        '720p',
        50,
        local: {'status': 'dl', 'progress': 0.42},
      ),
      release(4, 'Fauda.S04E12.1080p.WEB.H264-NTb', '1080p', 20, season: 4),
    ],
  };

  /// One page of the newest-uploads feed. Same shape as /api/search groups;
  /// the titles encode cat + page so every assertion can be an exact
  /// `find.text` and a stale page can never be mistaken for a fresh one.
  List<Map<String, dynamic>> browseGroups(String cat, int page) {
    final label = cat == 'movies' ? 'Movies' : 'Series';
    return [
      ..._baseBrowseGroups(cat, page),
      for (var k = 0; k < browseFill; k++)
        <String, dynamic>{
          ...movie,
          'gid': 'fill-$cat-$page-$k',
          'name_en': '$label Fill $page-$k',
          'name_he': '',
          'year': '2024',
          'favorite': false,
          'torrents': movie['torrents'],
        },
    ];
  }

  List<Map<String, dynamic>> _baseBrowseGroups(String cat, int page) {
    final label = cat == 'movies' ? 'Movies' : 'Series';
    return [
      // A release-less group: the grid must skip it (Group.title would throw).
      if (browseGhost)
        <String, dynamic>{
          ...movie,
          'gid': 'ghost-$cat-$page',
          'name_en': '$label Ghost $page',
          'name_he': '',
          'torrents': <Object>[],
        },
      // Favorite, freeleech, snatched and downloaded → every tile marker.
      <String, dynamic>{
        ...fauda,
        'gid': 'top-$cat-$page',
        'name_en': '$label Top $page',
      },
      // Not a favorite, one release still downloading.
      <String, dynamic>{
        ...movie,
        'gid': 'pick-$cat-$page',
        'name_en': '$label Pick $page',
        'name_he': '',
        'torrents': [
          release(
            600 + page,
            '$label.Pick.$page.1080p.WEB.H264-NTb',
            '1080p',
            9,
            local: {'status': 'dl', 'progress': 0.42},
            season: -1,
          ),
        ],
      },
    ];
  }

  final Map<String, Object?> movie = {
    'gid': '99',
    'name_en': 'Some Movie',
    'name_he': 'סרט',
    'year': '2025',
    'cover': '',
    'imdb': '',
    'cat': '🎬 Movies',
    'favorite': false,
    'auto': false,
    'default': null,
    'torrents': [
      release(5, 'Some.Movie.2025.2160p.WEB.H265-NTb', '2160p', 15, season: -1),
    ],
  };

  final List<Map<String, Object>> torrents = [
    {
      'hash': 'aaa',
      'name': 'Fauda.S05E10.1080p.WEB.H264-NTb',
      'state': 'downloading',
      'progress': 0.42,
      'size': 2040109465,
      'total_size': 2040109465,
      'downloaded': 856845975,
      'uploaded': 1000,
      'dlspeed': 5242880,
      'upspeed': 1024,
      'ratio': 0.01,
      'eta': 226,
      'num_seeds': 12,
      'num_leechs': 3,
      'tags': ['michael'],
      'category': 'tv',
      'added_on': 1757000000,
      'completion_on': 0,
      'save_path': '/Volumes/Media/TV',
    },
    {
      'hash': 'bbb',
      'name': 'Some.Movie.2025.2160p.WEB.H265-NTb',
      'state': 'stalledUP',
      'progress': 1.0,
      'size': 5040109465,
      'total_size': 5040109465,
      'downloaded': 5040109465,
      'uploaded': 7000000000,
      'dlspeed': 0,
      'upspeed': 0,
      'ratio': 1.39,
      'eta': 8640000,
      'num_seeds': 0,
      'num_leechs': 0,
      'tags': [],
      'category': 'movies',
      'added_on': 1756000000,
      'completion_on': 1756100000,
      'save_path': '/Volumes/Media/Movies',
    },
  ];

  final List<Map<String, Object>> events = [
    {
      'type': 'new_episodes',
      'series': 'The Bear (2022)',
      'gid': '5678',
      'episodes': ['S04E03'],
      'releases': [
        release(
          222,
          'The.Bear.S04E03.2160p.WEB.H265-NTb',
          '2160p',
          12,
          season: 4,
        ),
        release(
          223,
          'The.Bear.S04E03.1080p.WEB.H264-NTb',
          '1080p',
          88,
          free: true,
          season: 4,
        ),
      ],
      'id': 4,
      'ts': '2026-09-05T15:10:00+00:00',
      'read': false,
    },
    {
      'type': 'auto_added',
      'series': 'Fauda (2015)',
      'gid': '1234',
      'default': {
        'name': 'Fauda',
        'tag': 'michael',
        'category': 'tv',
        'resolution': '1080p',
      },
      'releases': [
        release(111, 'Fauda.S05E11.1080p.WEB.H264-NTb', '1080p', 437),
      ],
      'id': 3,
      'ts': '2026-09-05T14:00:00+00:00',
      'read': false,
    },
    {
      'type': 'stalled',
      'name': 'Some.Movie.2025.2160p',
      'hash': 'def',
      'progress': 0.42,
      'hours': 6,
      'id': 2,
      'ts': '2026-09-05T12:00:00+00:00',
      'read': false,
    },
    {
      'type': 'completed',
      'name': 'Fauda.S05E10.1080p.WEB.H264-NTb',
      'hash': 'abc',
      'category': 'tv',
      'auto_scan': false,
      'id': 1,
      'ts': '2026-09-05T10:00:00+00:00',
      'read': true,
    },
  ];

  final List<Map<String, Object>> sections = [
    {'key': '1', 'title': 'Movies', 'type': 'movie', 'refreshing': false},
    {'key': '2', 'title': 'TV Shows', 'type': 'show', 'refreshing': true},
  ];
}
