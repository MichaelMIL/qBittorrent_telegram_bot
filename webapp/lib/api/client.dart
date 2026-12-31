import 'dart:convert';

import 'package:http/http.dart' as http;

/// A decoded JSON object as returned by every qbit_web endpoint.
typedef Json = Map<String, dynamic>;

/// Error from the backend (or the network), with the server's `detail` text.
class ApiException implements Exception {
  ApiException(this.status, this.message, {this.errors = const {}});
  final int status;
  final String message;

  /// What is wrong with each refused value, by its key (a 422 from
  /// `PATCH /api/config`); empty for every other error.
  final Map<String, String> errors;

  bool get unauthorized => status == 401;

  /// Settings are locked: the settings token is missing or stale. The server
  /// answers 403 for three things (locked settings, a page the user login may
  /// not open, admin-only endpoints) and only the text tells them apart.
  bool get settingsLocked =>
      status == 403 && message.toLowerCase().contains('settings are locked');

  /// Without any password the server turns down more: other changes than to
  /// the passwords ([needsAdminPassword]), a host name instead of an address,
  /// other websites. Again only the text says so.
  bool get unprotected {
    final text = message.toLowerCase();
    return status == 403 &&
        (needsAdminPassword ||
            text.contains('open the app by its ip address') ||
            text.contains('until an admin password is set'));
  }

  /// See `locked_open` of `GET /api/config`.
  bool get needsAdminPassword =>
      status == 403 &&
      message.toLowerCase().contains('set an admin password first');

  /// This login may not use the endpoint (page disabled, or admin only).
  bool get forbidden => status == 403 && !settingsLocked && !unprotected;

  /// Short headline for a full-pane error; [message] has the details.
  String get title => switch (status) {
    0 => "Can't reach the server",
    403 => settingsLocked ? 'Settings are locked' : 'Not available',
    404 => 'Not found',
    502 when message.startsWith('qBittorrent') =>
      'qBittorrent reported a problem',
    503 when message.contains('login failed') => 'qBittorrent login failed',
    503 when message.contains('qBittorrent') => 'qBittorrent is not reachable',
    _ => "Couldn't load this",
  };

  @override
  String toString() => message;
}

/// Thin JSON client for the qbit_web API.
class ApiClient {
  ApiClient({required this.baseUrl, this.token = ''});

  String baseUrl;
  String token;

  /// Second factor for the Settings tab (from POST /api/settings/unlock);
  /// kept in memory only, so a reload locks settings again.
  String settingsToken = '';
  final http.Client _http = http.Client();

  Uri _uri(String path, [Map<String, String?>? query]) {
    final q = <String, String>{};
    query?.forEach((k, v) {
      if (v != null) q[k] = v;
    });
    return Uri.parse(
      '$baseUrl$path',
    ).replace(queryParameters: q.isEmpty ? null : q);
  }

  Map<String, String> get _headers => {
    'Accept': 'application/json',
    if (token.isNotEmpty) 'Authorization': 'Bearer $token',
    if (settingsToken.isNotEmpty) 'X-Settings-Token': settingsToken,
  };

  Future<Json> get(String path, [Map<String, String?>? query]) =>
      _send(() => _http.get(_uri(path, query), headers: _headers));

  Future<Json> post(String path, [Object? body]) => _send(
    () => _http.post(
      _uri(path),
      headers: {..._headers, 'Content-Type': 'application/json'},
      body: jsonEncode(body ?? {}),
    ),
  );

  Future<Json> put(String path, Object body) => _send(
    () => _http.put(
      _uri(path),
      headers: {..._headers, 'Content-Type': 'application/json'},
      body: jsonEncode(body),
    ),
  );

  Future<Json> patch(String path, Object body) => _send(
    () => _http.patch(
      _uri(path),
      headers: {..._headers, 'Content-Type': 'application/json'},
      body: jsonEncode(body),
    ),
  );

  Future<Json> delete(String path, [Map<String, String?>? query]) =>
      _send(() => _http.delete(_uri(path, query), headers: _headers));

  /// Multipart upload (used for .torrent files).
  Future<Json> upload(
    String path, {
    required List<int> bytes,
    required String filename,
    Map<String, String> fields = const {},
  }) {
    return _send(() async {
      final req = http.MultipartRequest('POST', _uri(path))
        ..headers.addAll(_headers)
        ..fields.addAll(fields)
        ..files.add(
          http.MultipartFile.fromBytes('file', bytes, filename: filename),
        );
      final streamed = await req.send().timeout(const Duration(seconds: 60));
      return http.Response.fromStream(streamed);
    });
  }

  /// Drop idle connections (stops their keep-alive timers).
  void close() => _http.close();

  /// URL of the poster proxy for an external cover image. `<img>` tags can't
  /// send headers on the web, so the token rides along as a query parameter.
  String coverUrl(String url) => _uri('/api/cover', {
    'url': url,
    if (token.isNotEmpty) 'token': token,
  }).toString();

  Future<Json> _send(Future<http.Response> Function() call) async {
    http.Response res;
    try {
      res = await call().timeout(const Duration(seconds: 90));
    } on ApiException {
      rethrow;
    } on Exception {
      throw ApiException(0, "Can't reach the server ($baseUrl)");
    }
    Object? data;
    if (res.body.isNotEmpty) {
      try {
        data = jsonDecode(utf8.decode(res.bodyBytes));
      } on FormatException {
        data = null;
      }
    }
    final map = data is Map ? Json.from(data) : null;
    if (res.statusCode >= 400) {
      final detail = map?['detail'];
      throw ApiException(
        res.statusCode,
        _detailText(detail) ??
            (res.statusCode >= 500
                ? 'The server ran into a problem (HTTP ${res.statusCode}).'
                : 'The server refused the request (HTTP ${res.statusCode}).'),
        errors: {
          if (map?['errors'] case final Map<dynamic, dynamic> errors)
            for (final e in errors.entries) '${e.key}': '${e.value}',
        },
      );
    }
    // every endpoint answers with an object; anything else is wrapped
    return map ?? {'data': data};
  }

  /// FastAPI's `detail`: a sentence, or a list of validation problems.
  static String? _detailText(Object? detail) {
    if (detail is String && detail.trim().isNotEmpty) return detail;
    if (detail is List) {
      final problems = [
        for (final d in detail)
          if (d is Map && d['msg'] != null) '${d['msg']}',
      ];
      if (problems.isNotEmpty) return problems.join('; ');
    }
    return null;
  }
}
