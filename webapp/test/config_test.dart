// The server configuration in Settings: the list of groups, and the editor
// each of them opens.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/models.dart';
import 'package:qbit_web/server_config.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/widgets/settings_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_server.dart';
import 'harness.dart';

const _patch = 'PATCH /api/config';
const _tall = Size(390, 1800);

ConfigField _field(
  String type, {
  Object? value,
  Map<String, dynamic> more = const {},
}) => ConfigField.fromJson({
  'key': 'K',
  'label': 'Label',
  'type': type,
  'value': value,
  'source': 'env',
  ...more,
});

/// The row of the value called [label], to look for things inside it.
Finder _row(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byWidgetPredicate(
    (w) => w.runtimeType.toString() == 'ConfigFieldRow',
  ),
);

Finder _in(String label, Finder what) =>
    find.descendant(of: _row(label), matching: what);

Finder _input(String label) => _in(label, find.byType(TextField));

String _typed(WidgetTester tester, String label) =>
    tester.widget<TextField>(_input(label)).controller!.text;

/// Whether the button with [label] can be pressed.
bool _enabled(WidgetTester tester, String label) => tester
    .widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      ),
    )
    .enabled;

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

void main() {
  late FakeServer server;

  setUp(() async {
    server = FakeServer();
    await server.start();
  });
  tearDown(() => server.stop());

  /// Logs in and opens the editor of the group titled [title].
  Future<AppState> open(
    WidgetTester tester,
    String title, {
    Size size = _tall,
    double textScale = 1,
  }) async {
    final state = await boot(tester, server, size: size, textScale: textScale);
    await login(tester, state, server);
    await openPage(tester, 'Settings');
    await settle(tester);
    await openConfig(tester, title);
    return state;
  }

  /// Goes back to Settings, to the top of the list of groups.
  Future<void> back(WidgetTester tester) async {
    await tester.pageBack();
    await settle(tester);
    await reveal(tester, find.text('Server configuration'), delta: -200);
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text('Save'));
    await settle(tester);
  }

  Future<void> answer(WidgetTester tester, String button) async {
    await animate(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(button),
      ),
    );
    await settle(tester);
  }

  Map<String, dynamic> sent() =>
      server.bodies[_patch]!['values'] as Map<String, dynamic>;

  /// Waits out a delayed answer of the server.
  Future<void> arrive(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 2)),
    );
    await settle(tester);
  }

  /// Boots against a server without any password, on the Settings page.
  Future<AppState> openUnprotected(
    WidgetTester tester, {
    Size size = _tall,
    double textScale = 1,
  }) async {
    server
      ..lockedOpen = true
      ..configSession = true
      ..configEnv.remove('ADMIN_PASSWORD');
    final state = await boot(tester, server, size: size, textScale: textScale);
    await settle(tester);
    expect(state.connected, isTrue); // no login to go through
    await openPage(tester, 'Settings');
    await settle(tester);
    return state;
  }

  group('form', () {
    test('numbers are checked before they are sent', () {
      final port = _field('int', value: 80, more: {'min': 1, 'max': 65535});
      final form = ConfigForm();
      String? check(ConfigField f, String raw) =>
          (form..set(f, raw)).invalid(f);
      expect(check(port, '8080'), isNull);
      expect(form.values([port]), {'K': 8080});
      for (final bad in ['', 'abc', '1.5', '0x1F', '1e3']) {
        expect(check(port, bad), 'Must be a whole number.', reason: bad);
      }
      expect(check(port, '0'), 'Must be between 1 and 65535.');
      expect(check(port, '70000'), 'Must be between 1 and 65535.');

      final hours = _field('float', value: 168.0, more: {'min': 0});
      expect(hours.text, '168');
      expect(check(hours, '1.5'), isNull);
      expect(form.values([hours]), {'K': 1.5});
      expect(check(hours, '-1'), 'Must be at least 0.');
      expect(check(hours, 'NaN'), 'Must be a number.');
    });

    test('typing the saved value again is no change', () {
      final form = ConfigForm();
      final text = _field('text', value: 'a');
      form.set(text, 'ab');
      expect(form.dirty, isTrue);
      form.set(text, 'a ');
      expect(form.dirty, isFalse);
      final number = _field('float', value: 168.0);
      form.set(number, '168.0');
      expect(form.dirty, isFalse);
      final list = _field('list', value: ['1', '2']);
      form.set(list, ['1', '2']);
      expect(form.dirty, isFalse);
      form.set(_field('secret', more: {'is_set': true}), '');
      expect(form.dirty, isFalse);
    });

    test('passwords are sent exactly as typed, other text trimmed', () {
      final form = ConfigForm();
      final secret = _field('secret');
      form.set(secret, ' pass word ');
      expect(form.values([secret]), {'K': ' pass word '});
      final text = _field('text', value: 'a');
      form.set(text, ' host ');
      expect(form.values([text]), {'K': 'host'});
    });

    test('what changed while saving stays unsaved', () {
      final form = ConfigForm();
      final a = _field('text', value: 'a');
      final b = _field('text', value: 'b', more: {'key': 'B'});
      form.set(a, 'a1');
      final sent = form.snapshot();
      form
        ..set(b, 'b1')
        ..saved(sent);
      expect(form.values([a, b]), {'B': 'b1'});
    });

    test('only changes that can lock someone out get a warning', () {
      expect(configWarning('plex', {'PLEX_URL': 'x'}), isNull);
      expect(configWarning('telegram', {'ALLOWED_USER_IDS': <String>[]}), null);
      expect(configWarning('telegram', {'BOT_TOKEN': 'x'}), isNotNull);
      expect(configWarning('web', {'WEB_PORT': 1}), isNotNull);
      expect(configWarning('access', {'ADMIN_PASSWORD': 'x'})!.severe, isFalse);
      expect(configWarning('access', {'ADMIN_PASSWORD': ''})!.severe, isTrue);
      expect(configWarning('access', {'ADMIN_PASSWORD': null})!.severe, isTrue);
    });
  });

  testWidgets('Settings lists every group with its status', (tester) async {
    final state = await boot(tester, server, size: const Size(390, 2600));
    await login(tester, state, server);
    await openPage(tester, 'Settings');
    await settle(tester);
    expect(find.text('Server configuration'), findsOneWidget);
    for (final group in server.configSchema) {
      final row = find.widgetWithText(ListTile, group['title'] as String);
      expect(row, findsOneWidget, reason: '${group['id']}');
      expect(
        find.descendant(
          of: row,
          matching: find.text(group['description'] as String),
        ),
        findsOneWidget,
      );
    }
    expect(find.text('1 saved here'), findsOneWidget); // the password
    expect(find.text('Needs restart'), findsNothing);
    await finish(tester, state);
  });

  testWidgets('each type gets a control, and says where it comes from', (
    tester,
  ) async {
    server.extraConfigGroups.add({
      'id': 'future',
      'title': 'From the future',
      'description': '',
      'surprise': true,
      'fields': [
        FakeServer.configField('COLOR', 'Color', 'hologram', def: 'blue'),
      ],
    });
    final state = await open(tester, 'qBittorrent');
    expect(_typed(tester, 'Host'), 'localhost');
    expect(
      _in('Host', find.text('From .env · default: localhost')),
      findsOneWidget,
    );
    expect(_typed(tester, 'Port'), '8080');
    expect(
      tester.widget<TextField>(_input('Port')).keyboardType,
      TextInputType.number,
    );
    expect(_in('Port', find.text('Default value')), findsOneWidget);
    expect(_in('Password', find.text('Saved here')), findsOneWidget);
    expect(_in('Password', find.text('Reset')), findsOneWidget);
    expect(_in('Host', find.text('Reset')), findsNothing);

    Future<void> other(String title) async {
      await tester.pageBack();
      await settle(tester);
      await openConfig(tester, title);
    }

    await other('Web app');
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isTrue,
    );
    expect(find.text('Applies after restart'), findsNWidgets(3));
    expect(find.text('Test connection'), findsNothing);

    await other('Poster cache');
    expect(_typed(tester, 'Clear every'), '168');
    expect(_in('Clear every', find.text('h')), findsOneWidget);
    expect(_in('JPEG quality', find.text('Balanced')), findsWidgets);

    await other('Telegram bot');
    expect(find.byTooltip('Remove 111'), findsOneWidget);
    expect(find.byTooltip('Remove 222'), findsOneWidget);

    await other('From the future');
    expect(_typed(tester, 'Color'), 'blue');
    await finish(tester, state);
  });

  testWidgets('Save sends the changed values only', (tester) async {
    final state = await open(tester, 'qBittorrent');
    expect(find.text('No unsaved changes'), findsOneWidget);
    expect(_enabled(tester, 'Save'), isFalse);
    expect(_enabled(tester, 'Discard'), isFalse);

    await tester.enterText(_input('Host'), '192.168.1.5');
    await tester.pump();
    expect(find.text('1 unsaved change'), findsOneWidget);
    await tester.enterText(_input('Username'), 'someone');
    await tester.pump();
    await tester.enterText(_input('Username'), 'admin'); // and back
    await tester.pump();
    expect(find.text('1 unsaved change'), findsOneWidget);

    await tester.enterText(_input('Port'), '9090');
    await tester.pump();
    final statuses = server.count('GET /api/status');
    await save(tester);
    expect(server.count(_patch), 1);
    expect(sent(), {'QBIT_HOST': '192.168.1.5', 'QBIT_PORT': 9090});
    expectVisible(find.textContaining('Saved. You can test'));
    expect(find.text('No unsaved changes'), findsOneWidget);
    expect(_in('Host', find.text('Saved here')), findsOneWidget);
    expect(_typed(tester, 'Host'), '192.168.1.5');
    expect(server.count('GET /api/status'), greaterThan(statuses));

    // the list behind knows too
    await back(tester);
    expect(find.text('3 saved here'), findsOneWidget);
    await finish(tester, state);
  });

  testWidgets('Enter in a field saves, Discard takes the changes back', (
    tester,
  ) async {
    final state = await open(tester, 'qBittorrent');
    await tester.enterText(_input('Host'), 'nas.local');
    await tester.pump();
    await tester.tap(find.text('Discard'));
    await tester.pump();
    expect(_typed(tester, 'Host'), 'localhost');
    expect(server.count(_patch), 0);

    await tester.enterText(_input('Host'), 'nas.local');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(sent(), {'QBIT_HOST': 'nas.local'});
    await finish(tester, state);
  });

  testWidgets('a bad number is never sent', (tester) async {
    final state = await open(tester, 'qBittorrent');
    await tester.enterText(_input('Port'), '99999');
    await tester.pump();
    expect(
      _in('Port', find.text('Must be between 1 and 65535.')),
      findsOneWidget,
    );
    expect(find.text('1 value to fix'), findsOneWidget);
    expect(_enabled(tester, 'Save'), isFalse);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(server.count(_patch), 0);

    await tester.enterText(_input('Port'), '81');
    await tester.pump();
    expect(_enabled(tester, 'Save'), isTrue);
    await _tap(tester, _in('Port', find.text('Undo')));
    expect(_typed(tester, 'Port'), '8080');
    await finish(tester, state);
  });

  testWidgets('values the server refuses are marked and kept', (tester) async {
    final state = await open(tester, 'qBittorrent');
    await tester.enterText(_input('Host'), 'not a host');
    await tester.enterText(_input('Port'), '81');
    await tester.pump();
    await save(tester);
    expect(server.configSaved.keys, ['QBIT_PASSWORD']);
    expectVisible(find.text('Some values are not valid.'));
    expect(
      _in('Host', find.text('Must be a hostname or IP address.')),
      findsOneWidget,
    );
    expect(_typed(tester, 'Host'), 'not a host');
    expect(_typed(tester, 'Port'), '81');
    expect(find.text('1 value to fix'), findsOneWidget);

    await tester.enterText(_input('Host'), 'host');
    await tester.pump();
    expect(find.text('Must be a hostname or IP address.'), findsNothing);
    await save(tester);
    expect(server.configSaved['QBIT_HOST'], 'host');
    await finish(tester, state);
  });

  testWidgets('a secret is replaced or cleared, never shown', (tester) async {
    final state = await open(tester, 'qBittorrent');
    expect(_in('Password', find.text('Set')), findsOneWidget);
    expect(_input('Password'), findsNothing);
    expect(find.textContaining('hunter2'), findsNothing);

    await _tap(tester, _in('Password', find.text('Change')));
    expect(_typed(tester, 'Password'), isEmpty);
    TextField field() => tester.widget<TextField>(_input('Password'));
    expect(field().obscureText, isTrue);
    expect(_enabled(tester, 'Save'), isFalse); // nothing typed yet
    await tester.tap(find.byTooltip('Show Password'));
    await tester.pump();
    expect(field().obscureText, isFalse);
    await tester.enterText(_input('Password'), 'new one');
    await tester.pump();
    await tester.tap(find.byTooltip('Keep the current one'));
    await tester.pump();
    expect(find.text('No unsaved changes'), findsOneWidget);

    await _tap(tester, _in('Password', find.text('Change')));
    await tester.enterText(_input('Password'), 'new one');
    await tester.pump();
    await save(tester);
    expect(sent(), {'QBIT_PASSWORD': 'new one'});
    expect(_input('Password'), findsNothing);
    expect(find.textContaining('new one'), findsNothing);

    await _tap(tester, _in('Password', find.text('Clear')));
    expect(find.text('When you save, this is cleared.'), findsOneWidget);
    await save(tester);
    expect(sent(), {'QBIT_PASSWORD': ''});
    expect(_in('Password', find.text('Not set')), findsOneWidget);
    expect(_in('Password', find.text('Clear')), findsNothing);
    await finish(tester, state);
  });

  testWidgets('Change moves the keyboard to the secret', (tester) async {
    final state = await open(tester, 'qBittorrent');
    await tester.tap(_input('Port')); // has the focus until then
    await tester.pump();
    await _tap(tester, _in('Password', find.text('Change')));
    await tester.pump();
    tester.testTextInput.enterText('new one');
    await tester.pump();
    expect(_typed(tester, 'Password'), 'new one');
    expect(_typed(tester, 'Port'), '8080');
    await finish(tester, state);
  });

  testWidgets('Reset is vague when the server says nothing', (tester) async {
    server
      ..configModern = false
      ..configSaved['QBIT_PORT'] = 9090;
    final state = await open(tester, 'qBittorrent');
    await _tap(tester, _in('Port', find.text('Reset')));
    expect(
      find.text(
        'When you save, this goes back to the value in .env, or the default '
        '(8080) if there is none.',
      ),
      findsOneWidget,
    );
    expect(find.byTooltip(RegExp('^Reset to')), findsNothing);
    await _tap(tester, _in('Port', find.text('Undo')));
    expect(_typed(tester, 'Port'), '9090');
    expect(
      find.byTooltip(
        'Back to the value in .env, or the default (8080) if there is none',
      ),
      findsOneWidget,
    );

    await _tap(tester, _in('Port', find.text('Reset')));
    await save(tester);
    expect(sent(), {'QBIT_PORT': null});
    expect(_typed(tester, 'Port'), '8080');
    expect(_in('Port', find.text('Default value')), findsOneWidget);
    await finish(tester, state);
  });

  testWidgets('a list takes and drops entries', (tester) async {
    final state = await open(tester, 'Telegram bot');
    await tester.tap(find.byTooltip('Remove 111'));
    await tester.pump();
    final next = _input('Allowed user IDs');
    await tester.enterText(next, '333');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.byTooltip('Remove 333'), findsOneWidget);
    // typed but not added: not lost either
    await tester.enterText(next, '444');
    await tester.pump();
    await save(tester);
    expect(sent(), {
      'ALLOWED_USER_IDS': ['222', '333', '444'],
    });
    expect(find.byTooltip('Remove 444'), findsOneWidget);
    expect(_typed(tester, 'Allowed user IDs'), isEmpty);
    await finish(tester, state);
  });

  testWidgets('a switch and a choice wait for Save too', (tester) async {
    final state = await open(tester, 'Poster cache');
    await _tap(tester, _in('JPEG quality', find.text('Balanced')).first);
    await animate(tester);
    await tester.tap(find.text('Best looking').last);
    await animate(tester);
    expect(server.count(_patch), 0);
    await save(tester);
    expect(sent(), {'CACHE_JPEG_QUALITY': 95});

    await tester.pageBack();
    await settle(tester);
    await tester.pump(const Duration(seconds: 6)); // snackbar out of the way
    await tester.pump(const Duration(seconds: 1));
    await openConfig(tester, 'NAS connection');
    await _tap(tester, find.byType(SwitchListTile));
    await tester.enterText(_input('NAS address'), '192.168.1.7');
    await tester.pump();
    await save(tester);
    expect(sent(), {'QNAP_SSL': true, 'QNAP_HOST': '192.168.1.7'});
    await finish(tester, state);
  });

  testWidgets('the connection test runs on saved values and shows its result', (
    tester,
  ) async {
    final state = await open(tester, 'qBittorrent');
    await tester.enterText(_input('Host'), 'nas');
    await tester.pump();
    expect(_enabled(tester, 'Test connection'), isFalse);
    expect(
      find.textContaining('Save or discard your changes first'),
      findsOneWidget,
    );
    await tester.tap(find.text('Discard'));
    await tester.pump();

    await _tap(tester, find.text('Test connection'));
    expect(find.text('Test connection'), findsNothing); // spinning
    await settle(tester);
    expect(server.bodies['POST /api/config/test'], {'group': 'qbittorrent'});
    expectVisible(find.text('Connected to qbittorrent.'));

    server.configTestOk = false;
    await _tap(tester, find.text('Test connection'));
    await settle(tester);
    expect(find.text('Connected to qbittorrent.'), findsNothing);
    expectVisible(find.text("Can't reach qbittorrent."));
    expect(find.byType(SnackBar), findsNothing);

    server.failing.add('POST /api/config/test');
    await _tap(tester, find.text('Test connection'));
    await settle(tester);
    expectVisible(find.text('Something is down.'));
    await finish(tester, state);
  });

  testWidgets('a pending restart is announced until the bot has restarted', (
    tester,
  ) async {
    const banner = 'Restart the bot to apply saved changes';
    final state = await open(tester, 'Web app');
    expect(find.text(banner), findsNothing);
    await tester.enterText(_input('Port'), '9000');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await animate(tester);
    expect(find.text('Change where this app is served?'), findsOneWidget);
    expect(server.count(_patch), 0);
    await answer(tester, 'Cancel');
    expect(server.count(_patch), 0);
    expect(_typed(tester, 'Port'), '9000');

    await tester.tap(find.text('Save'));
    await answer(tester, 'Save');
    expect(sent(), {'WEB_PORT': 9000});
    expect(find.text(banner), findsOneWidget);

    await back(tester);
    expect(find.text(banner), findsOneWidget);
    expect(find.text('Needs restart'), findsOneWidget);

    server.restartPending = false;
    await tester.pump(const Duration(seconds: 30)); // the status poll
    await settle(tester);
    expect(find.text(banner), findsNothing);
    expect(find.text('Needs restart'), findsNothing);
    await finish(tester, state);
  });

  testWidgets('the bot token asks first, the user IDs do not', (tester) async {
    server.statusHasRestart = false;
    final state = await open(tester, 'Telegram bot');
    await tester.tap(find.byTooltip('Remove 111'));
    await tester.pump();
    await save(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(server.count(_patch), 1);

    await _tap(tester, _in('Bot token', find.text('Change')));
    await tester.enterText(_input('Bot token'), '2:def');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await animate(tester);
    expect(find.text('Change the bot token?'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await animate(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(server.count(_patch), 1);
    await tester.tap(find.text('Save'));
    await answer(tester, 'Save');
    expect(sent(), {'BOT_TOKEN': '2:def'});
    // known from the answer alone, the status doesn't mention it
    expect(state.config.restartPending, isTrue);
    await finish(tester, state);
  });

  testWidgets('a changed admin password leads back to the login, once', (
    tester,
  ) async {
    final state = await open(tester, 'Passwords');
    await _tap(tester, _in('Admin password', find.text('Change')));
    await tester.enterText(_input('Admin password'), 'better');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await animate(tester);
    expect(find.text('Change passwords?'), findsOneWidget);
    server.calls.clear();
    await answer(tester, 'Save');
    await settle(tester);
    expect(state.connected, isFalse);
    expect(find.text('Connect').hitTestable(), findsOneWidget);
    expect(find.text('Session expired — log in again'), findsOneWidget);
    expect(server.calls, [_patch, 'GET /api/auth', 'GET /api/status']);
    await finish(tester, state);
  });

  testWidgets('tokens handed out with the answer keep the session going', (
    tester,
  ) async {
    server.configSession = true;
    final state = await open(tester, 'Passwords');
    await _tap(tester, _in('Admin password', find.text('Clear')));
    await tester.tap(find.text('Save'));
    await animate(tester);
    expect(find.text('Remove the protection?'), findsOneWidget);
    expect(find.textContaining('removes the login for everyone'), findsOne);
    await answer(tester, 'Save');
    expect(sent(), {'ADMIN_PASSWORD': ''});
    // an empty token in `session`: none is needed anymore
    expect(state.connected, isTrue);
    expect(state.authRequired, isFalse);
    expect(state.api.token, isEmpty);
    expect(_in('Admin password', find.text('Not set')), findsOneWidget);
    expect(find.byType(AdminPasswordBanner), findsOneWidget);
    await finish(tester, state);
  });

  testWidgets('leaving with unsaved changes asks first', (tester) async {
    final state = await open(tester, 'qBittorrent');
    // without changes it just goes back
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byType(BackButton), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, 'qBittorrent'));
    await settle(tester);

    await tester.enterText(_input('Host'), 'nas');
    await tester.pump();
    for (final back in [
      () => tester.binding.handlePopRoute(), // the browser's Back
      () => tester.tap(find.byType(BackButton)),
    ]) {
      await back();
      await animate(tester);
      expect(find.text('Discard changes?'), findsOneWidget);
      await answer(tester, 'Keep editing');
      expect(_typed(tester, 'Host'), 'nas');
    }
    await tester.binding.handlePopRoute();
    await answer(tester, 'Discard');
    expect(find.byType(BackButton), findsNothing);
    expectVisible(find.widgetWithText(ListTile, 'NAS connection'));
    expect(server.count(_patch), 0);
    await finish(tester, state);
  });

  testWidgets('so does the rail next to it', (tester) async {
    final state = await open(
      tester,
      'qBittorrent',
      size: const Size(1200, 900),
    );
    expect(find.byType(NavigationRail), findsOneWidget);
    await tester.enterText(_input('Host'), 'nas');
    await tester.pump();
    await openPage(tester, 'Library');
    await answer(tester, 'Keep editing');
    expect(_typed(tester, 'Host'), 'nas');
    await tester.tap(find.text('Log out').hitTestable());
    await answer(tester, 'Keep editing');
    expect(state.connected, isTrue);
    await openPage(tester, 'Library');
    await answer(tester, 'Discard');
    expectVisible(find.text('Fauda.S05E10.1080p.WEB.H264-NTb'));
    expect(state.leaveGuard, isNull);
    await finish(tester, state);
  });

  testWidgets('a user login gets nowhere near it', (tester) async {
    final state = await boot(tester, server);
    await tester.enterText(find.byType(TextField).last, 'user');
    await tester.tap(find.text('Connect'));
    await settle(tester);
    await tester.tap(find.text('More'));
    await animate(tester);
    expect(find.text('Settings'), findsNothing);
    expect(server.count('GET /api/config'), 0);
    await finish(tester, state);
  });

  testWidgets('settings that lock meanwhile ask for the password, then go on', (
    tester,
  ) async {
    final state = await open(tester, 'qBittorrent');
    await tester.enterText(_input('Host'), 'nas');
    await tester.pump();
    await _tap(tester, _in('Password', find.text('Change')));
    await tester.enterText(_input('Password'), 'pw');
    await tester.pump();
    server.settingsLocked = true;
    await save(tester);
    expectVisible(find.text('Settings are locked'));
    expect(find.textContaining('Your unsaved changes are kept'), findsOne);

    await tester.enterText(find.byType(TextField).hitTestable(), 'lock');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(_typed(tester, 'Host'), 'nas');
    expect(_typed(tester, 'Password'), 'pw');
    await save(tester);
    expect(server.configSaved['QBIT_HOST'], 'nas');
    expect(server.configSaved['QBIT_PASSWORD'], 'pw');
    await finish(tester, state);
  });

  testWidgets('an older server is told apart from a broken one', (
    tester,
  ) async {
    server.configSupported = false;
    final state = await boot(tester, server, size: const Size(390, 2600));
    await login(tester, state, server);
    await openPage(tester, 'Settings');
    await settle(tester);
    expectVisible(find.text('Update the server to edit configuration here'));
    expect(find.text('Retry'), findsNothing);
    // the cookie can still be changed the old way
    await reveal(tester, find.text('Update cookie'));
    await _tap(tester, find.text('Update cookie'));
    await animate(tester);
    expect(find.text('HeBits cookie'), findsOneWidget);
    await answer(tester, 'Cancel');
    await reveal(tester, find.text('Server configuration'), delta: -200);

    server
      ..configSupported = true
      ..failing.add('GET /api/config');
    await tester.tap(find.byTooltip('Reload'));
    await settle(tester);
    expectVisible(find.text('Something is down.'));
    server.failing.clear();
    await _tap(tester, find.text('Retry'));
    await settle(tester);
    expectVisible(find.text('NAS connection'));

    // and older answers stay when a refresh fails
    server.failing.add('GET /api/config');
    await tester.tap(find.widgetWithText(ListTile, 'NAS connection'));
    await settle(tester);
    expectVisible(find.textContaining('showing older data'));
    expect(_typed(tester, 'NAS address'), '');
    await finish(tester, state);
  });

  testWidgets('the cookie has one editor', (tester) async {
    final state = await boot(tester, server, size: const Size(390, 2600));
    await login(tester, state, server);
    await openPage(tester, 'Settings');
    await settle(tester);
    await reveal(tester, find.text('Update cookie'));
    await _tap(tester, find.text('Update cookie'));
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
    await _tap(tester, _in('Session cookie', find.text('Change')));
    await tester.enterText(_input('Session cookie'), 'uid=3');
    await tester.pump();
    await save(tester);
    expect(sent(), {'HEBITS_COOKIE': 'uid=3'});
    await finish(tester, state);
  });

  group('what a reset leads to', () {
    ConfigField reset(
      String type,
      Map<String, dynamic> more, [
      String key = 'K',
    ]) => _field(type, more: {'key': key, ...more});

    test('is named from reset_source, reset_value and reset_is_set', () {
      final env = {'reset_source': 'env'};
      final def = {'reset_source': 'default'};
      expect(
        reset('text', {...env, 'reset_value': '192.168.1.5'}).resetText,
        'the .env value: 192.168.1.5',
      );
      expect(
        reset('int', {...def, 'reset_value': 8080}).resetText,
        'the default: 8080',
      );
      expect(
        reset('bool', {...def, 'reset_value': false}).resetText,
        'the default: off',
      );
      expect(reset('text', {...def, 'reset_value': ''}).resetText, 'not set');
      expect(
        reset('list', {...env, 'reset_value': <String>[]}).resetText,
        'the .env value: empty',
      );
      expect(
        reset('secret', {
          ...env,
          'reset_is_set': true,
        }, 'QBIT_PASSWORD').resetText,
        'the password in .env',
      );
      expect(
        reset('secret', {
          ...env,
          'reset_is_set': true,
        }, 'PLEX_TOKEN').resetText,
        'the value in .env',
      );
      expect(
        reset('secret', {...def, 'reset_is_set': false}).resetText,
        'not set',
      );
    });

    test('is not guessed at without them', () {
      expect(reset('text', {}).resetText, isNull);
      expect(reset('secret', {}).resetText, isNull);
      expect(reset('text', {'reset_source': 'env'}).resetText, isNull);
      expect(reset('secret', {'reset_source': 'env'}).resetText, isNull);
      expect(reset('text', {}).restartPending, isNull);
    });

    test('decides how strongly a password reset is warned about', () {
      ConfigWarning warn(Map<String, dynamic> more) => configWarning(
        'access',
        {'ADMIN_PASSWORD': null},
        [reset('secret', more, 'ADMIN_PASSWORD')],
      )!;
      final kept = warn({'reset_source': 'env', 'reset_is_set': true});
      expect(kept.severe, isFalse);
      expect(kept.body, contains('goes back to the one in .env'));
      final gone = warn({'reset_source': 'default', 'reset_is_set': false});
      expect(gone.severe, isTrue);
      expect(gone.body, contains('removes the login for everyone'));
      expect(warn({}).severe, isTrue);
    });
  });

  testWidgets('Reset names what it goes back to', (tester) async {
    server.configSaved.addAll({'QBIT_HOST': 'nas', 'QBIT_PORT': 9090});
    server.configEnv['QBIT_HOST'] = '192.168.1.5';
    final state = await open(tester, 'qBittorrent');
    expect(
      find.byTooltip('Reset to the .env value: 192.168.1.5'),
      findsOneWidget,
    );
    expect(find.byTooltip('Reset to the default: 8080'), findsOneWidget);
    expect(find.byTooltip('Reset to not set'), findsOneWidget); // password
    await _tap(tester, _in('Host', find.text('Reset')));
    expect(
      find.text(
        'When you save, this goes back to the .env value: 192.168.1.5.',
      ),
      findsOneWidget,
    );
    await _tap(tester, _in('Password', find.text('Reset')));
    expect(
      find.text('When you save, this goes back to not set.'),
      findsOneWidget,
    );
    await finish(tester, state);
  });

  testWidgets('a password saved over .env resets to that', (tester) async {
    server.configEnv['QBIT_PASSWORD'] = 'from env';
    final state = await open(tester, 'qBittorrent');
    expect(find.byTooltip('Reset to the password in .env'), findsOneWidget);
    expect(find.textContaining('from env'), findsNothing);
    await finish(tester, state);
  });

  testWidgets('the values waiting for a restart are marked', (tester) async {
    final state = await open(tester, 'Web app');
    expect(find.text('Restart to apply'), findsNothing);
    await tester.enterText(_input('Port'), '9000');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await answer(tester, 'Save');
    expect(_in('Port', find.text('Restart to apply')), findsOneWidget);
    expect(find.text('Restart to apply'), findsOneWidget);
    expect(find.text('Applies after restart'), findsNWidgets(2)); // the others

    await back(tester);
    expect(find.text('Restart to apply'), findsOneWidget);
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, 'Web app'),
        matching: find.text('Restart to apply'),
      ),
      findsOneWidget,
    );

    // the status says the bot has restarted, the fields are as last read
    server.restartPending = false;
    await tester.pump(const Duration(seconds: 30));
    await settle(tester);
    expect(find.text('Restart to apply'), findsNothing);
    await finish(tester, state);
  });

  testWidgets('without per-field word only the whole is marked', (
    tester,
  ) async {
    server
      ..configModern = false
      ..restartPending = true;
    final state = await boot(tester, server, size: const Size(390, 2600));
    await login(tester, state, server);
    await openPage(tester, 'Settings');
    await settle(tester);
    expect(find.text('Needs restart'), findsOneWidget);
    expect(find.text('Restart to apply'), findsNothing);
    expect(find.byType(AdminPasswordBanner), findsNothing);
    await openConfig(tester, 'Web app');
    expect(find.text('Restart to apply'), findsNothing);
    expect(find.text('Applies after restart'), findsNWidgets(3));
    expect(find.byType(AdminPasswordBanner), findsNothing);
    expect(tester.widget<TextField>(_input('Port')).enabled, isNot(false));
    await finish(tester, state);
  });

  testWidgets('leaving while a password is saved keeps the session', (
    tester,
  ) async {
    server.configSession = true;
    final state = await open(tester, 'Passwords');
    final before = server.token;
    await _tap(tester, _in('Admin password', find.text('Change')));
    await tester.enterText(_input('Admin password'), 'better');
    await tester.pump();
    server.delays[_patch] = const Duration(seconds: 2);
    await tester.tap(find.text('Save'));
    await answer(tester, 'Save');
    await tester.pageBack();
    await animate(tester);
    await answer(tester, 'Discard');
    expect(find.byType(BackButton), findsNothing);
    expect(state.api.token, before); // still under way

    await arrive(tester);
    expect(server.token, isNot(before));
    expect(state.api.token, server.token);
    expect(state.connected, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('token'), server.token);
    expect(tester.takeException(), isNull);
    await finish(tester, state);
  });

  testWidgets('logging out while a password is saved stays logged out', (
    tester,
  ) async {
    server.configSession = true;
    final state = await open(tester, 'Passwords', size: const Size(1200, 900));
    await _tap(tester, _in('Admin password', find.text('Change')));
    await tester.enterText(_input('Admin password'), 'better');
    await tester.pump();
    server.delays[_patch] = const Duration(seconds: 2);
    await tester.tap(find.text('Save'));
    await answer(tester, 'Save');
    await tester.tap(find.text('Log out').hitTestable());
    await answer(tester, 'Discard');
    expect(state.connected, isFalse);
    await arrive(tester);
    expect(state.connected, isFalse);
    expect(state.api.token, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('token'), isNull);
    await finish(tester, state);
  });

  test('the refusal for want of a password is its own kind of 403', () {
    final refused = ApiException(403, FakeServer.needPassword);
    expect(refused.needsAdminPassword, isTrue);
    expect(refused.settingsLocked, isFalse);
    expect(refused.forbidden, isFalse);
  });

  testWidgets('without any password only the passwords can be changed', (
    tester,
  ) async {
    final state = await openUnprotected(tester);
    expect(find.text(AdminPasswordBanner.message), findsOneWidget);

    await openConfig(tester, 'qBittorrent');
    expect(find.text(AdminPasswordBanner.message), findsOneWidget);
    expect(
      find.text('Read-only until an admin password is set'),
      findsOneWidget,
    );
    expect(tester.widget<TextField>(_input('Host')).enabled, isFalse);
    expect(tester.widget<TextField>(_input('Port')).enabled, isFalse);
    expect(_enabled(tester, 'Change'), isFalse);
    expect(_enabled(tester, 'Clear'), isFalse);
    expect(_enabled(tester, 'Reset'), isFalse);
    expect(_enabled(tester, 'Save'), isFalse);
    expect(_enabled(tester, 'Test connection'), isFalse);
    expect(
      find.text('Set an admin password first to run the test.'),
      findsOneWidget,
    );

    // the banner leads to the passwords, which can be changed
    await _tap(tester, find.text('Set admin password'));
    await settle(tester);
    expect(find.text(AdminPasswordBanner.message), findsOneWidget);
    expect(find.text('Set admin password'), findsNothing); // already there
    await _tap(tester, _in('Admin password', find.text('Enter')));
    await tester.enterText(_input('Admin password'), 'better');
    await tester.pump();
    final reads = server.count('GET /api/config');
    await tester.tap(find.text('Save'));
    await answer(tester, 'Save');
    expect(sent(), {'ADMIN_PASSWORD': 'better'});
    expect(server.count('GET /api/config'), greaterThan(reads));
    expect(find.text(AdminPasswordBanner.message), findsNothing);
    expect(state.connected, isTrue);
    expect(state.api.token, server.token);

    // and the page underneath opens up
    await tester.pageBack();
    await settle(tester);
    expect(find.text(AdminPasswordBanner.message), findsNothing);
    expect(tester.widget<TextField>(_input('Host')).enabled, isNot(false));
    expect(_enabled(tester, 'Test connection'), isTrue);
    // its guard is back in place
    await tester.enterText(_input('Host'), 'nas');
    await tester.pump();
    expect(state.leaveGuard, isNotNull);
    await finish(tester, state);
  });

  testWidgets('every kind of control is read-only without a password', (
    tester,
  ) async {
    final state = await openUnprotected(tester);
    await openConfig(tester, 'Telegram bot');
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
    for (final tip in ['Remove 111', 'Add']) {
      final button = find.ancestor(
        of: find.byTooltip(tip),
        matching: find.byType(IconButton),
      );
      expect(tester.widget<IconButton>(button).onPressed, isNull, reason: tip);
    }
    await tester.pageBack();
    await settle(tester);
    await openConfig(tester, 'Poster cache');
    expect(
      tester
          .widget<DropdownButton<int>>(find.byType(DropdownButton<int>))
          .onChanged,
      isNull,
    );
    await tester.pageBack();
    await settle(tester);
    await openConfig(tester, 'Web app');
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
      isNull,
    );
    expect(server.count(_patch), 0);
    await finish(tester, state);
  });

  testWidgets('a refusal for want of a password is shown, nothing more', (
    tester,
  ) async {
    final state = await open(tester, 'qBittorrent');
    for (final attempt in ['Save', 'Test connection']) {
      server.lockedOpen = false;
      await tester.tap(find.byTooltip('Reload'));
      await settle(tester);
      if (attempt == 'Save') {
        await tester.enterText(_input('Host'), 'nas');
        await tester.pump();
      }
      server.lockedOpen = true; // meanwhile
      final statuses = server.count('GET /api/status');
      await _tap(tester, find.text(attempt));
      await settle(tester);
      expectVisible(find.text(FakeServer.needPassword));
      expect(find.text('Settings are locked'), findsNothing);
      expect(server.count('GET /api/status'), statuses);
      expect(state.connected, isTrue);
      expect(state.settingsUnlocked, isTrue);
      // the page has caught up
      expect(find.text(AdminPasswordBanner.message), findsOneWidget);
      if (attempt == 'Save') {
        expect(_typed(tester, 'Host'), 'nas');
        await tester.tap(find.text('Discard'));
        await tester.pump();
      }
      await tester.pump(const Duration(seconds: 7)); // the snackbar leaves
      await tester.pump(const Duration(seconds: 1));
    }
    await finish(tester, state);
  });

  /// Opens the NAS page's settings with a NAS password set, and types a new
  /// agent token.
  Future<AppState> newToken(
    WidgetTester tester, {
    Size size = _tall,
    double textScale = 1,
  }) async {
    final state = await open(
      tester,
      'NAS page and alerts',
      size: size,
      textScale: textScale,
    );
    await _tap(tester, _in('Agent token', find.text('Enter')));
    await tester.enterText(_input('Agent token'), 'token-2');
    await tester.pump();
    return state;
  }

  Finder inDialog(Finder what) =>
      find.descendant(of: find.byType(AlertDialog), matching: what);

  testWidgets('a new agent token asks for the NAS password', (tester) async {
    server.configSaved['QNAP_PASSWORD'] = 'naspw';
    final state = await newToken(tester);
    await save(tester);
    TextField field() =>
        tester.widget<TextField>(inDialog(find.byType(TextField)));
    expect(find.text('NAS password needed'), findsOneWidget);
    expect(field().obscureText, isTrue);
    expect(field().controller!.text, isEmpty);
    expect(field().autofillHints, isNull);
    expect(_enabled(tester, 'Cancel'), isTrue);
    // an empty one would wipe the saved password
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(server.count(_patch), 1);

    await answer(tester, 'Cancel');
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(_typed(tester, 'Agent token'), 'token-2');
    expect(find.text('1 unsaved change'), findsOneWidget);
    expect(_enabled(tester, 'Save'), isTrue);
    expect(server.count(_patch), 1);

    await save(tester);
    expect(field().controller!.text, isEmpty); // not remembered
    await tester.tap(inDialog(find.byTooltip('Show password')));
    await tester.pump();
    expect(field().obscureText, isFalse);
    await tester.enterText(inDialog(find.byType(TextField)), 'naspw');
    await tester.pump();
    await answer(tester, 'Save');
    expect(sent(), {'AGENT_TOKEN': 'token-2', 'QNAP_PASSWORD': 'naspw'});
    expect(server.count(_patch), 3);
    expect(server.configSaved['AGENT_TOKEN'], 'token-2');
    expectVisible(find.text('Saved.'));
    expect(find.text('No unsaved changes'), findsOneWidget);
    await finish(tester, state);
  });

  testWidgets('other complaints about the token stay on the field', (
    tester,
  ) async {
    server.configSaved['QNAP_PASSWORD'] = 'naspw';
    final state = await newToken(tester);
    await tester.enterText(_input('Agent token'), 'two words');
    await tester.pump();
    server.configSaved.remove('QNAP_PASSWORD');
    await tester.tap(find.byTooltip('Reload'));
    await settle(tester);
    await save(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      _in('Agent token', find.text('Must not contain spaces.')),
      findsOneWidget,
    );
    await finish(tester, state);
  });

  testWidgets('a slow cookie check shows, and is not sent twice', (
    tester,
  ) async {
    final state = await open(tester, 'HeBits');
    await _tap(tester, _in('Session cookie', find.text('Change')));
    await tester.enterText(_input('Session cookie'), 'uid=3');
    await tester.pump();
    server.delays[_patch] = const Duration(seconds: 2);
    await tester.tap(find.text('Save'));
    await settle(tester);
    final button = find.byType(FilledButton);
    expect(
      find.descendant(of: button, matching: find.byType(BusySpinner)),
      findsOneWidget,
    );
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    expect(_enabled(tester, 'Discard'), isFalse);
    expect(_enabled(tester, 'Test connection'), isFalse);
    await tester.tap(button);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    // the server may take half a minute to hear from HeBits
    await tester.pump(const Duration(seconds: 35));
    expect(
      find.descendant(of: button, matching: find.byType(BusySpinner)),
      findsOneWidget,
    );
    await arrive(tester);
    expect(server.count(_patch), 1);
    expectVisible(find.text('Saved.'));
    expect(find.textContaining('test the connection'), findsNothing);
    await finish(tester, state);
  });

  testWidgets('a cookie HeBits turns down is marked on the field', (
    tester,
  ) async {
    final state = await open(tester, 'HeBits');
    await _tap(tester, _in('Session cookie', find.text('Change')));
    await tester.enterText(_input('Session cookie'), 'stale');
    await tester.pump();
    await save(tester);
    expect(
      _in('Session cookie', find.text(FakeServer.badCookie)),
      findsOneWidget,
    );
    expect(_typed(tester, 'Session cookie'), 'stale');
    expect(server.configSaved, isNot(contains('HEBITS_COOKIE')));
    await finish(tester, state);
  });

  testWidgets('a typed secret is hidden while locked, and after', (
    tester,
  ) async {
    final state = await open(tester, 'qBittorrent');
    await _tap(tester, _in('Password', find.text('Change')));
    await tester.enterText(_input('Password'), 'typed secret');
    await tester.tap(find.byTooltip('Show Password'));
    await tester.pump();
    expect(tester.widget<TextField>(_input('Password')).obscureText, isFalse);

    server.settingsLocked = true;
    await save(tester);
    expectVisible(find.text('Settings are locked'));
    expect(find.text('typed secret', skipOffstage: false), findsNothing);
    expect(
      tester
          .widgetList<EditableText>(
            find.byType(EditableText, skipOffstage: false),
          )
          .where((t) => t.controller.text == 'typed secret'),
      isEmpty,
    );

    await tester.enterText(find.byType(TextField).hitTestable(), 'lock');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(_typed(tester, 'Password'), 'typed secret');
    expect(tester.widget<TextField>(_input('Password')).obscureText, isTrue);
    expect(find.byTooltip('Show Password'), findsOneWidget);
    await finish(tester, state);
  });

  test('every 403 is told apart by its text', () {
    for (final text in [
      FakeServer.needPassword,
      FakeServer.needAddress,
      "Other websites can't use this server until an admin password is set.",
    ]) {
      final refused = ApiException(403, text);
      expect(refused.unprotected, isTrue, reason: text);
      expect(refused.settingsLocked, isFalse, reason: text);
      expect(refused.forbidden, isFalse, reason: text);
    }
    expect(
      ApiException(403, FakeServer.needAddress).needsAdminPassword,
      isFalse,
    );
    final locked = ApiException(
      403,
      'Settings are locked — enter the settings password',
    );
    expect(locked.settingsLocked, isTrue);
    expect(locked.unprotected, isFalse);
    final page = ApiException(
      403,
      "This page isn't enabled for the user login",
    );
    expect(page.forbidden, isTrue);
    expect(page.unprotected, isFalse);
  });

  testWidgets('being asked for the IP address is shown, nothing more', (
    tester,
  ) async {
    final state = await open(tester, 'qBittorrent');
    await tester.enterText(_input('Host'), 'nas');
    await tester.pump();
    server.refusals[_patch] = (403, {'detail': FakeServer.needAddress});
    final statuses = server.count('GET /api/status');
    final reads = server.count('GET /api/config');
    await save(tester);
    expectVisible(find.text(FakeServer.needAddress));
    expect(find.text('Settings are locked'), findsNothing);
    expect(find.byType(AdminPasswordBanner), findsNothing);
    expect(server.count('GET /api/status'), statuses);
    expect(server.count('GET /api/config'), reads);
    expect(state.connected, isTrue);
    expect(_typed(tester, 'Host'), 'nas');
    await finish(tester, state);
  });

  testWidgets('the login screen says to use the IP address', (tester) async {
    server.refusals['GET /api/auth'] = (
      403,
      {'detail': FakeServer.needAddress},
    );
    final state = await boot(tester, server);
    await settle(tester);
    expectVisible(find.text(FakeServer.needAddress));
    await finish(tester, state);
  });

  testWidgets('too many wrong passwords is said as such', (tester) async {
    const slowDown = (429, {'detail': FakeServer.tooManyTries});
    server.refusals['POST /api/login'] = slowDown;
    final state = await boot(tester, server);
    await tester.enterText(find.byType(TextField).last, server.password);
    await tester.tap(find.text('Connect'));
    await settle(tester);
    expectVisible(find.text(FakeServer.tooManyTries));
    expect(find.textContaining('Wrong password'), findsNothing);

    server.refusals.clear();
    server.settingsLocked = true;
    await tester.tap(find.text('Connect'));
    await settle(tester);
    await openPage(tester, 'Settings');
    await settle(tester);
    server.refusals['POST /api/settings/unlock'] = slowDown;
    await tester.enterText(find.byType(TextField).hitTestable(), 'lock');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expectVisible(find.text(FakeServer.tooManyTries));
    expect(find.textContaining('Wrong settings password'), findsNothing);
    expect(state.settingsUnlocked, isFalse);
    await finish(tester, state);
  });

  testWidgets('a settings file the server cannot read keeps the edits', (
    tester,
  ) async {
    const detail =
        "Couldn't save the settings. Can't read data/config.json: bad JSON";
    final state = await open(tester, 'qBittorrent');
    await tester.enterText(_input('Host'), 'nas');
    await tester.pump();
    server.refusals[_patch] = (409, {'detail': detail});
    await save(tester);
    expectVisible(find.text(detail));
    expect(_typed(tester, 'Host'), 'nas');
    expect(find.text('1 unsaved change'), findsOneWidget);
    expect(_enabled(tester, 'Save'), isTrue);
    expect(state.connected, isTrue);
    await finish(tester, state);
  });

  testWidgets('a cookie that could not be saved is offered again', (
    tester,
  ) async {
    const detail = "Couldn't save the settings. Can't read data/config.json";
    server
      ..configSupported = false
      ..refusals['PUT /api/cookie'] = (409, {'detail': detail});
    final state = await boot(tester, server, size: const Size(390, 2600));
    await login(tester, state, server);
    await openPage(tester, 'Settings');
    await settle(tester);
    String typed() => tester
        .widget<TextField>(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextField),
          ),
        )
        .controller!
        .text;
    await reveal(tester, find.text('Update cookie'));
    await _tap(tester, find.text('Update cookie'));
    await animate(tester);
    await tester.enterText(find.byType(TextField).hitTestable(), 'uid=9');
    await answer(tester, 'Check and save');
    expectVisible(find.text(detail));

    await _tap(tester, find.text('Update cookie'));
    await animate(tester);
    expect(typed(), 'uid=9');
    await answer(tester, 'Cancel');
    await finish(tester, state);
  });

  testWidgets('going back to the NAS password in .env is refused in place', (
    tester,
  ) async {
    server.configSaved.addAll({'QNAP_PASSWORD': 'mine', 'AGENT_TOKEN': 't'});
    server.configEnv['QNAP_PASSWORD'] = 'from env';
    final state = await open(tester, 'NAS connection');
    await _tap(tester, _in('Password', find.text('Reset')));
    await save(tester);
    expect(sent(), {'QNAP_PASSWORD': null});
    expect(
      _in('Password', find.text(FakeServer.badNasReset)),
      findsOneWidget,
    );
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('1 value to fix'), findsOneWidget);
    await finish(tester, state);
  });

  testWidgets('a listen address the server turns down is marked', (
    tester,
  ) async {
    final state = await open(tester, 'Web app');
    await tester.enterText(_input('Listen address'), 'nas.local');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await answer(tester, 'Save'); // the warning about where the app is served
    expect(
      _in('Listen address', find.text(FakeServer.badHost)),
      findsOneWidget,
    );
    expect(_typed(tester, 'Listen address'), 'nas.local');
    await finish(tester, state);
  });

  testWidgets('what the agent has in its own .env is said', (tester) async {
    server.agentSet = {'QNAP_HOST', 'QNAP_PASSWORD'};
    final state = await open(tester, 'NAS connection');
    const there = "Set in the agent's .env";
    expect(_in('NAS address', find.text(there)), findsOneWidget);
    expect(_in('Password', find.text(there)), findsOneWidget);
    expect(_in('Password', find.text('Not set here')), findsOneWidget);
    expect(
      _in('Verify HTTPS certificate', find.text('Default value')),
      findsOneWidget,
    );

    // a value of the server's own wins, and says what a reset leads back to
    await tester.enterText(_input('NAS address'), '10.0.0.2');
    await tester.pump();
    await save(tester);
    expect(_in('NAS address', find.text('Saved here')), findsOneWidget);
    expect(_in('NAS address', find.text(there)), findsNothing);
    expect(
      find.byTooltip("Reset to the value in the agent's .env"),
      findsOneWidget,
    );
    await finish(tester, state);
  });

  testWidgets('no word from an agent leaves the wording as it was', (
    tester,
  ) async {
    final state = await open(tester, 'NAS connection');
    expect(find.text("Set in the agent's .env"), findsNothing);
    expect(_in('Password', find.text('Not set')), findsOneWidget);
    expect(_in('NAS address', find.text('Not set')), findsOneWidget);
    expect(
      _in('Verify HTTPS certificate', find.text('Default value')),
      findsOneWidget,
    );
    await finish(tester, state);
  });

  testWidgets('dropping the settings password shows no lock on the way', (
    tester,
  ) async {
    server
      ..settingsLocked = true
      ..configSession = true
      ..configSaved['SETTINGS_PASSWORD'] = 'lock';
    final state = await boot(tester, server, size: _tall);
    await login(tester, state, server);
    await openPage(tester, 'Settings');
    await settle(tester);
    await tester.enterText(find.byType(TextField).hitTestable(), 'lock');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    await openConfig(tester, 'Passwords');
    await _tap(tester, _in('Settings password', find.text('Clear')));
    server.delays['GET /api/auth'] = const Duration(seconds: 2);
    await tester.tap(find.text('Save'));
    await answer(tester, 'Save');
    expect(find.text('Settings are locked'), findsNothing);
    expect(state.settingsUnlocked, isTrue);
    await arrive(tester);
    expect(state.settingsLocked, isFalse);
    expect(find.text('Settings are locked'), findsNothing);
    await finish(tester, state);
  });

  for (final (size, scale) in const [
    (Size(390, 844), 1.0),
    (Size(390, 844), 2.0),
    (Size(844, 390), 2.0),
  ]) {
    final at = '${size.width.toInt()}x${size.height.toInt()} at x$scale';
    testWidgets('the unprotected state lays out at $at', (tester) async {
      server.configSaved['QBIT_PORT'] = 9090;
      final state = await openUnprotected(
        tester,
        size: size,
        textScale: scale,
      );
      final list = find.descendant(
        of: find.byType(ListView).hitTestable(),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.byType(AdminPasswordBanner),
        200,
        scrollable: list.first,
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      for (final group in server.configSchema) {
        await openConfig(tester, group['title'] as String, 6);
        expect(find.byType(AdminPasswordBanner), findsOneWidget);
        expect(tester.takeException(), isNull, reason: '${group['id']}');
        await tester.pageBack();
        await settle(tester, 4);
      }
      await finish(tester, state);
    });

    testWidgets('the NAS password dialog lays out at $at', (tester) async {
      server.configSaved['QNAP_PASSWORD'] = 'naspw';
      final state = await newToken(tester, size: size, textScale: scale);
      await save(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
      await answer(tester, 'Cancel');
      await finish(tester, state);
    });
  }

  for (final (size, scale) in const [
    (Size(390, 844), 1.0),
    (Size(390, 844), 2.0),
    (Size(844, 390), 1.0),
    (Size(844, 390), 2.0),
    (Size(1200, 800), 1.0),
    (Size(1200, 800), 2.0),
  ]) {
    final at = '${size.width.toInt()}x${size.height.toInt()} at x$scale';
    testWidgets('every editor lays out at $at', (tester) async {
      server
        ..restartPending = true
        ..configSaved['QBIT_PORT'] = 9090;
      final state = await boot(tester, server, size: size, textScale: scale);
      await login(tester, state, server);
      await openPage(tester, 'Settings');
      await settle(tester);
      for (final group in server.configSchema) {
        await openConfig(tester, group['title'] as String, 6);
        // one secret open, the others at rest
        final change = find.text('Change');
        if (change.evaluate().isNotEmpty) await _tap(tester, change.first);
        if (group['id'] == 'qbittorrent') {
          await tester.ensureVisible(_input('Port'));
          await tester.enterText(_input('Port'), '99999');
          await tester.pump();
          expect(tester.takeException(), isNull);
          await _tap(tester, find.text('Discard'));
          await _tap(tester, _in('Port', find.text('Reset')));
          expect(tester.takeException(), isNull);
          await _tap(tester, find.text('Discard'));
          await _tap(tester, find.text('Test connection'));
          await settle(tester, 4);
        }
        expect(tester.takeException(), isNull, reason: '${group['id']}');
        await tester.pageBack();
        await settle(tester, 4);
      }
      await finish(tester, state);
    });
  }
}
