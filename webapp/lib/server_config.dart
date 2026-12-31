import 'package:flutter/foundation.dart';
import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/models.dart';

/// The server's configuration, shared by Settings and the editors it opens.
/// Reading and saving go through here, so all of them show the same answer.
class ServerConfigStore extends ChangeNotifier {
  ServerConfigStore(this._api);
  final ApiClient _api;
  bool _disposed = false;
  int _seq = 0; // stale-response guard

  /// The newest answer, however old; null before the first one.
  ServerConfig? get value => _value;
  ServerConfig? _value;

  /// Why the last [load] failed; null when it did not.
  ApiException? get error => _error;
  ApiException? _error;

  /// The server is from before `/api/config`.
  bool get unsupported => _error?.status == 404;

  /// Saved values wait for a restart of the bot, by the latest answer that
  /// says so (`/api/config` or `/api/status`).
  bool restartPending = false;

  /// See [ServerConfig.lockedOpen].
  bool get lockedOpen => _value?.lockedOpen ?? false;

  /// Whether [field] is one of those waiting. Not every server says which; and
  /// [restartPending] may know of the restart before the fields are read again.
  bool restartDue(ConfigField field) =>
      restartPending && field.restartPending == true;

  /// Reads the configuration. A failure ends up in [error] and is returned.
  /// [retry] when the user asks after one: with nothing to show, that counts as
  /// loading again.
  Future<ApiException?> load({bool retry = false}) async {
    final token = ++_seq;
    if (retry && _value == null) {
      _error = null;
      notifyListeners();
    }
    try {
      final data = await _api.get('/api/config');
      if (token == _seq) _take(ServerConfig.fromJson(data));
    } on ApiException catch (e) {
      if (token != _seq || _disposed) return null;
      if (e.status == 404) _value = null; // the server was downgraded
      _error = e;
      notifyListeners();
      return e;
    }
    return null;
  }

  /// Saves [values] by key; null takes one back to .env or the default. All or
  /// nothing: throws the [ApiException], with its `errors`, when refused.
  /// Returns the tokens to go on with, if the change replaced them.
  Future<Json> save(Map<String, Object?> values) async {
    final data = await _api.patch('/api/config', {'values': values});
    _seq++; // whatever is still being read is older than this
    _take(ServerConfig.fromJson(data));
    return jsonMap(data['session']);
  }

  /// Has the server try out the saved values of [group].
  Future<ConfigTestResult> test(String group) async =>
      ConfigTestResult.fromJson(
        await _api.post('/api/config/test', {'group': group}),
      );

  void _take(ServerConfig config) {
    if (_disposed) return;
    _value = config;
    _error = null;
    restartPending = config.restartPending;
    notifyListeners();
  }

  /// Forgets everything: another login, maybe another server, comes next.
  void clear() {
    _seq++;
    _value = null;
    _error = null;
    restartPending = false;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// What can be done to a value besides typing a new one.
enum ConfigAction {
  /// Back to the value from .env, or the default.
  reset,

  /// Save a secret as empty.
  clear,
}

/// The unsaved changes to a group of configuration values: what was typed, why
/// it can't be saved, and what to send.
class ConfigForm {
  final Map<String, Object> _edits = {};
  final Map<String, String> _refused = {};

  /// Grows when the change to [f] was saved or dropped, which is the cue for its
  /// control to show the saved value again.
  int epoch(ConfigField f) => _epoch + (_undone[f.key] ?? 0);
  int _epoch = 0;
  final Map<String, int> _undone = {};

  int get count => _edits.length;
  bool get dirty => _edits.isNotEmpty;

  /// The unsaved change to [f]: a [ConfigAction], a bool, a list of strings, a
  /// choice's value, or the text as typed. Null when there is none.
  Object? edit(ConfigField f) => _edits[f.key];

  /// Takes over [raw] as the unsaved value of [f], or none if it says the same
  /// as the saved one.
  void set(ConfigField f, Object raw) {
    _refused.remove(f.key);
    if (_unchanged(f, raw)) {
      _edits.remove(f.key);
    } else {
      _edits[f.key] = raw;
    }
  }

  void undo(ConfigField f) {
    _undone.update(f.key, (n) => n + 1, ifAbsent: () => 1);
    _refused.remove(f.key);
    _edits.remove(f.key);
  }

  void discard() {
    _edits.clear();
    _refused.clear();
    _epoch++;
  }

  /// The server's verdict on values it didn't take, by key.
  void refuse(Map<String, String> errors) => _refused
    ..clear()
    ..addAll(errors);

  /// [snapshot]'s changes are saved; those made since stay.
  void saved(Map<String, Object> snapshot) {
    _edits.removeWhere((key, raw) => snapshot[key] == raw);
    _refused.clear();
    _epoch++;
  }

  /// The changes as they are now, for [saved].
  Map<String, Object> snapshot() => Map.of(_edits);

  /// Why the value of [f] can't be saved, or wasn't; null when it can.
  String? error(ConfigField f) => invalid(f) ?? _refused[f.key];

  /// Complaints of the server about none of [fields].
  List<String> strayErrors(List<ConfigField> fields) => [
    for (final MapEntry(:key, :value) in _refused.entries)
      if (!fields.any((f) => f.key == key)) '$key: $value',
  ];

  /// Problem with the unsaved value of [f] that needs no server to see.
  String? invalid(ConfigField f) {
    final raw = _edits[f.key];
    if (!f.isNumber || raw is! String) return null;
    final number = _number(f, raw);
    final min = f.min;
    final max = f.max;
    if (number == null) {
      return f.type == ConfigType.integer
          ? 'Must be a whole number.'
          : 'Must be a number.';
    }
    final low = min != null && number < min;
    final high = max != null && number > max;
    if (!low && !high) return null;
    if (min != null && max != null) return 'Must be between $min and $max.';
    return low ? 'Must be at least $min.' : 'Must be at most $max.';
  }

  /// What to send for the changes to [fields], by key.
  Map<String, Object?> values(List<ConfigField> fields) => {
    for (final f in fields)
      if (_edits[f.key] case final raw?)
        f.key: switch (raw) {
          ConfigAction.reset => null,
          ConfigAction.clear => '',
          final String text when f.isNumber => _number(f, text),
          // passwords go as they are, spaces may be part of them
          final String text when f.type == ConfigType.text => text.trim(),
          _ => raw,
        },
  };

  static final RegExp _integer = RegExp(r'^-?\d{1,15}$');
  static final RegExp _decimal = RegExp(r'^-?\d{0,15}\.?\d+$');

  static num? _number(ConfigField f, String raw) {
    final text = raw.trim();
    if (f.type == ConfigType.integer) {
      return _integer.hasMatch(text) ? int.parse(text) : null;
    }
    return _decimal.hasMatch(text) ? num.tryParse(text) : null;
  }

  static bool _unchanged(ConfigField f, Object raw) => switch (raw) {
    ConfigAction.reset => f.source != ConfigSource.saved,
    ConfigAction.clear => !f.isSet,
    final String text when f.type == ConfigType.secret => text.isEmpty,
    final String text when f.isNumber =>
      text.trim() == f.text || (f.value is num && _number(f, text) == f.value),
    final String text when f.type == ConfigType.text => text.trim() == f.text,
    final List<String> items => listEquals(items, f.items),
    final bool on when f.type == ConfigType.toggle => on == (f.value == true),
    _ => raw == f.value,
  };
}

/// What to know before saving a change that can lock someone out.
class ConfigWarning {
  const ConfigWarning(this.title, this.body, {this.severe = false});
  final String title;
  final String body;

  /// It gives something away, rather than only being awkward to undo.
  final bool severe;
}

/// The warning for sending [values] of the group [id], null when they are
/// harmless. [fields] of that group say what resetting a password leads to.
ConfigWarning? configWarning(
  String id,
  Map<String, Object?> values, [
  List<ConfigField> fields = const [],
]) {
  if (values.isEmpty) return null;
  if (id == 'access') return _accessWarning(values, fields);
  if (id == 'web') {
    return const ConfigWarning(
      'Change where this app is served?',
      'It applies once the bot is restarted. This page then only answers at '
          'the new address. If that turns out to be wrong, it can only be '
          'corrected on the server itself.',
    );
  }
  if (values.containsKey('BOT_TOKEN')) {
    return const ConfigWarning(
      'Change the bot token?',
      'The bot uses the new token once it is restarted. With a wrong one it '
          "won't start, and it can only be corrected on the server itself.",
    );
  }
  return null;
}

ConfigWarning _accessWarning(
  Map<String, Object?> values,
  List<ConfigField> fields,
) {
  // whether there is a password once [key] is reset; null when not known
  bool? after(String key) =>
      fields.where((f) => f.key == key).firstOrNull?.resetIsSet;
  var severe = false;
  final parts = <String>[];
  if (values.containsKey('ADMIN_PASSWORD')) {
    switch (values['ADMIN_PASSWORD']) {
      case '':
        severe = true;
        parts.add(
          'Clearing the admin password removes the login for everyone: '
          'whoever can open this page can then control everything.',
        );
      case null:
        switch (after('ADMIN_PASSWORD')) {
          case true:
            parts.add(
              'The admin password goes back to the one in .env. Everyone '
              'logged in with the current one is logged out, and you may have '
              'to log in again yourself.',
            );
          case false:
            severe = true;
            parts.add(
              'Resetting leaves the admin password not set, which removes the '
              'login for everyone: whoever can open this page can then '
              'control everything.',
            );
          case null:
            severe = true;
            parts.add(
              'The admin password goes back to the one in .env. If there is '
              'none, the login is removed for everyone, and whoever can open '
              'this page can control everything.',
            );
        }
      default:
        parts.add(
          'Everyone logged in with the current admin password is logged '
          'out, and you may have to log in again yourself. Make sure you '
          'know the new one.',
        );
    }
  }
  // cleared, or reset to nothing
  bool removes(String key) =>
      values[key] == '' || (values[key] == null && after(key) == false);
  if (values.containsKey('USER_PASSWORD')) {
    parts.add(
      removes('USER_PASSWORD')
          ? 'The restricted user login stops working.'
          : 'Everyone using the restricted login has to log in again.',
    );
  }
  if (values.containsKey('SETTINGS_PASSWORD')) {
    parts.add(
      removes('SETTINGS_PASSWORD')
          ? 'Every admin can then change settings without a second password.'
          : 'The settings lock again until the new password is entered.',
    );
  }
  if (parts.isEmpty) parts.add('This changes who can log in to this app.');
  return ConfigWarning(
    severe ? 'Remove the protection?' : 'Change passwords?',
    parts.join('\n\n'),
    severe: severe,
  );
}
