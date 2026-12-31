import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/models.dart';
import 'package:qbit_web/server_config.dart';
import 'package:qbit_web/torrent_toggles.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Connection + session state shared by every screen, plus a light poll of
/// /api/status for the unread-notifications badge.
class AppState extends ChangeNotifier {
  AppState() : api = ApiClient(baseUrl: _defaultBaseUrl());

  final ApiClient api;

  /// Pause/resume requests the library and detail screens show optimistically.
  late final TorrentToggles toggles = TorrentToggles(api);

  /// Everything that can be configured on the server (admins only). Its
  /// changes are this object's changes too.
  late final ServerConfigStore config = ServerConfigStore(api)
    ..addListener(notifyListeners);

  /// Asked before the user leaves the page open above the tabs by way of the
  /// navigation; false keeps it open. Set by a page with unsaved changes.
  Future<bool> Function()? leaveGuard;
  bool ready = false; // prefs loaded, first /api/auth attempt done
  bool authRequired = false;
  bool settingsLocked = false; // server has SETTINGS_PASSWORD set
  bool connected = false; // server reachable and (if needed) logged in
  String? connectError;
  Status? status;
  Json _statusJson = const {};
  String _statusText = ''; // last answer, to skip no-op rebuilds
  int _logouts = 0; // tokens that arrive after one are no longer wanted
  int _statusSeq = 0; // stale-response guard, also bumped by local changes
  Timer? _poll;
  AppLifecycleListener? _lifecycle;
  bool _foreground = true;

  int _favoritesRevision = 0;

  /// Grows every time a series is starred or unstarred anywhere in the app, so
  /// the Favorites screen knows its list is out of date.
  int get favoritesRevision => _favoritesRevision;

  /// Call after starring/unstarring a series; see [favoritesRevision].
  void bumpFavorites() {
    _favoritesRevision++;
    notifyListeners();
  }

  /// Same origin as the page — the backend serves the build itself. Under
  /// `flutter run` (a dev server on another port) this is overridden by the
  /// saved server URL from the connect screen.
  static String _defaultBaseUrl() {
    final base = Uri.base;
    if (base.scheme.startsWith('http')) return base.origin;
    return 'http://localhost:8765';
  }

  Future<void> init() async {
    _lifecycle = AppLifecycleListener(
      onHide: () => _foreground = false,
      onShow: () {
        _foreground = true;
        unawaited(refreshStatus());
      },
    );
    final prefs = await SharedPreferences.getInstance();
    api.baseUrl = prefs.getString('baseUrl') ?? api.baseUrl;
    api.token = prefs.getString('token') ?? '';
    await connect();
    ready = true;
    notifyListeners();
  }

  Future<bool> connect({String? baseUrl}) async {
    if (baseUrl != null) {
      api.baseUrl = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('baseUrl', api.baseUrl);
    }
    connectError = null;
    try {
      final auth = await api.get('/api/auth');
      authRequired = auth['required'] == true;
      settingsLocked = auth['settings_locked'] == true;
      if (!settingsLocked) api.settingsToken = '';
      if (!authRequired) api.token = '';
      // /api/status also validates the token
      _setStatus(await api.get('/api/status'));
      connected = true;
    } on ApiException catch (e) {
      connected = false;
      if (e.unauthorized) {
        connectError = api.token.isEmpty
            ? null
            : 'Session expired — log in again';
        api.token = '';
        config.clear();
      } else {
        connectError = e.message;
      }
    }
    _schedulePoll();
    notifyListeners();
    return connected;
  }

  Future<void> login(String password) async {
    final res = await api.post('/api/login', {'password': password});
    api.token = '${res['token'] ?? ''}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('token', api.token);
    await connect();
  }

  /// Whether the Settings tab may be shown right now.
  bool get settingsUnlocked => !settingsLocked || api.settingsToken.isNotEmpty;

  /// Role of this session ('admin' when the server has no login at all).
  String get role => status?.role ?? 'admin';
  bool get isAdmin => role == 'admin';

  /// Whether this session may open [page] ('browse', 'search', 'add',
  /// 'library', 'favorites', 'activity', 'plex', 'settings'). Admins may open
  /// everything; users only what the admin enabled.
  bool can(String page) {
    if (isAdmin) return true;
    if (page == 'settings') return false;
    return status?.userPages[page] ?? false;
  }

  Future<void> unlockSettings(String password) async {
    final res = await api.post('/api/settings/unlock', {'password': password});
    api.settingsToken = '${res['token'] ?? ''}';
    notifyListeners();
  }

  /// Saves configuration [values] (see [ServerConfigStore.save]) and takes over
  /// the tokens that come back. That happens here because the page that asked
  /// may be gone by then. False when the user has logged out meanwhile.
  Future<bool> saveConfig(Map<String, Object?> values) async {
    final logouts = _logouts;
    final session = await config.save(values);
    if (logouts != _logouts) return false;
    await adoptSession(session);
    return true;
  }

  /// Carries on with the tokens the server hands out when a password change has
  /// made the current ones worthless. [session] as in the answer to
  /// `PATCH /api/config`; an empty token means none is needed anymore.
  Future<void> adoptSession(Json session) async {
    if (session['settings_token'] case final String token) {
      api.settingsToken = token;
      if (token.isEmpty) settingsLocked = false;
    }
    if (session['token'] case final String token) {
      api.token = token;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('token', token);
    }
  }

  void lockSettings() {
    settingsLocked = true;
    api.settingsToken = '';
    notifyListeners();
  }

  Future<void> logout() async {
    _logouts++;
    api.token = '';
    api.settingsToken = '';
    connected = false;
    config.clear();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('token');
    notifyListeners();
  }

  /// Returns whether anything changed.
  bool _setStatus(Json json) {
    _statusSeq++; // whatever is still under way is older than this
    // the configuration's answers say this too; the latest word counts
    final pending = json['restart_pending'];
    final news = pending is bool && pending != config.restartPending;
    if (news) config.restartPending = pending;
    final encoded = jsonEncode(json);
    if (status != null && encoded == _statusText) return news;
    _statusText = encoded;
    _statusJson = json;
    status = Status.fromJson(json);
    return true;
  }

  Future<void> refreshStatus() async {
    if (!connected) return;
    final token = ++_statusSeq;
    try {
      final json = await api.get('/api/status');
      if (token != _statusSeq || !connected) return;
      if (_setStatus(json)) notifyListeners();
    } on ApiException catch (e) {
      if (token != _statusSeq) return;
      if (e.unauthorized) {
        connected = false;
        api.token = '';
        config.clear();
        connectError = 'Session expired — log in again';
        notifyListeners();
      }
    }
  }

  /// Takes over [settings], as answered by the request that saved them, into
  /// the status other screens go by. [userPages] when that is what was saved.
  void applySettings(Json settings, {Json? userPages}) {
    if (status == null) return;
    final json = {
      ..._statusJson,
      'settings': settings,
      'user_pages': ?userPages,
    };
    if (_setStatus(json)) notifyListeners();
  }

  /// What a failed background load says about the session: every screen's
  /// `_load` reports its error here (user actions go through `guard`).
  void onLoadError(ApiException e) {
    if (e.unauthorized) unawaited(connect());
    if (e.settingsLocked) lockSettings();
    // the admin changed what this login may open: update the navigation
    if (e.forbidden) unawaited(refreshStatus());
  }

  void _schedulePoll() {
    _poll?.cancel();
    if (connected) {
      _poll = Timer.periodic(
        const Duration(seconds: 30),
        (_) {
          // a hidden browser tab has nobody to show the badge to
          if (_foreground) unawaited(refreshStatus());
        },
      );
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _lifecycle?.dispose();
    toggles.dispose();
    config.dispose();
    api.close();
    super.dispose();
  }
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({required AppState state, required super.child, super.key})
    : super(notifier: state);

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  /// Read without subscribing (for callbacks).
  static AppState read(BuildContext context) =>
      (context.getElementForInheritedWidgetOfExactType<AppScope>()!.widget
              as AppScope)
          .notifier!;
}
