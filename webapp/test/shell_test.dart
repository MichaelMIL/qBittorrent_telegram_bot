// Navigation, tab life cycle, login, settings: everything around the pages.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/state.dart';

import 'fake_server.dart';
import 'harness.dart';

const _pages = {
  'Browse',
  'Search',
  'Library',
  'Favorites',
  'Activity',
  'Plex',
  'NAS',
  'Settings',
};

/// The requests each page makes, by path prefix.
const _pagePaths = {
  '/api/browse',
  '/api/search',
  '/api/torrents',
  '/api/favorites',
  '/api/events',
  '/api/plex',
  '/api/nas',
  '/api/settings',
};

List<String> _pageCalls(FakeServer server) => [
  for (final call in server.calls)
    if (_pagePaths.any((p) => call.split(' ').last.startsWith(p))) call,
];

/// Name of the highlighted slot in the bottom bar.
String _highlighted(WidgetTester tester) {
  final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
  return (bar.destinations[bar.selectedIndex] as NavigationDestination).label;
}

Future<void> _loginAsUser(WidgetTester tester, AppState state) async {
  await tester.enterText(find.byType(TextField).last, 'user');
  await tester.tap(find.text('Connect'));
  await settle(tester);
  expect(state.connected, isTrue);
}

void main() {
  late FakeServer server;

  setUp(() async {
    server = FakeServer();
    await server.start();
  });
  tearDown(() => server.stop());

  testWidgets('pages load on their first visit and poll only while visible', (
    tester,
  ) async {
    final state = await boot(tester, server);
    await login(tester, state, server);
    await tester.pump(const Duration(seconds: 70));
    await settle(tester);
    expect(
      _pageCalls(server).where((c) => !c.contains('/api/browse')),
      isEmpty,
      reason: 'only the home page was ever opened',
    );

    await openPage(tester, 'Library');
    await settle(tester);
    final first = server.count('GET /api/torrents');
    expect(first, greaterThan(0));
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    expect(server.count('GET /api/torrents'), greaterThan(first));

    await openPage(tester, 'Browse');
    await settle(tester);
    final left = server.count('GET /api/torrents');
    await tester.pump(const Duration(seconds: 30));
    await settle(tester);
    expect(server.count('GET /api/torrents'), left);

    await openPage(tester, 'Library');
    await settle(tester);
    expect(server.count('GET /api/torrents'), left + 1); // catches up
    await finish(tester, state);
  });

  testWidgets('a hidden browser tab stops polling, coming back catches up', (
    tester,
  ) async {
    final state = await boot(tester, server);
    await login(tester, state, server);
    await openPage(tester, 'Library');
    await settle(tester);

    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    server.calls.clear();
    await tester.pump(const Duration(seconds: 65));
    await settle(tester);
    expect(server.calls, isEmpty);

    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(server.count('GET /api/torrents'), 1);
    expect(server.count('GET /api/status'), 1);
    await finish(tester, state);
  });

  testWidgets('a restricted login never asks for what it may not see', (
    tester,
  ) async {
    final state = await boot(tester, server);
    await _loginAsUser(tester, state);
    await openPage(tester, 'Search');
    await tester.pump(const Duration(seconds: 70));
    await settle(tester);
    expect(
      _pageCalls(server).where(
        (c) => !c.contains('/api/browse') && !c.contains('/api/search'),
      ),
      isEmpty,
    );
    await finish(tester, state);
  });

  testWidgets('a page switched off by the admin leaves the navigation', (
    tester,
  ) async {
    server.userPages['library'] = true;
    final state = await boot(tester, server);
    await _loginAsUser(tester, state);
    await openPage(tester, 'Library');
    await settle(tester);

    server.userPages['library'] = false;
    await tester.pump(const Duration(seconds: 5)); // the next poll gets a 403
    await settle(tester, 20);
    expect(find.text('Library'), findsNothing);
    expect(_highlighted(tester), 'Browse');
    expect(state.connected, isTrue);
    await finish(tester, state);
  });

  testWidgets('the phone bar highlights the right slot for every page', (
    tester,
  ) async {
    final state = await boot(tester, server);
    await login(tester, state, server);
    const slots = {'Browse', 'Library', 'Favorites', 'Activity'};
    for (final page in _pages) {
      await openPage(tester, page);
      await settle(tester, 4);
      expect(_highlighted(tester), slots.contains(page) ? page : 'More');
      expect(tester.takeException(), isNull, reason: page);
    }
    // the list behind "More" marks the open page too
    await tester.tap(find.text('More'));
    await animate(tester);
    expect(
      tester
          .widget<ListTile>(find.widgetWithText(ListTile, 'Settings'))
          .selected,
      isTrue,
    );
    await tester.tap(find.byTooltip('Close'));
    await animate(tester);
    await finish(tester, state);
  });

  testWidgets('Back returns to the page before', (tester) async {
    final state = await boot(tester, server);
    await login(tester, state, server);
    await openPage(tester, 'Library');
    await settle(tester, 4);
    await openPage(tester, 'NAS');
    await settle(tester, 4);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(_highlighted(tester), 'Library');
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(_highlighted(tester), 'Browse');
    await finish(tester, state);
  });

  testWidgets('logging out from a pushed page shows the login form', (
    tester,
  ) async {
    final state = await boot(tester, server);
    await login(tester, state, server);
    await openPage(tester, 'Library');
    await settle(tester);
    await tester.tap(find.text('Fauda.S05E10.1080p.WEB.H264-NTb'));
    await settle(tester);
    await tester.runAsync(state.logout);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Connect').hitTestable(), findsOneWidget);
    await finish(tester, state);
  });

  test('a 403 only means locked settings when the server says so', () {
    final locked = ApiException(
      403,
      'Settings are locked — enter the settings password',
    );
    expect(locked.settingsLocked, isTrue);
    expect(locked.forbidden, isFalse);
    for (final text in [
      "This page isn't enabled for the user login",
      'Admins only',
    ]) {
      final e = ApiException(403, text);
      expect(e.settingsLocked, isFalse, reason: text);
      expect(e.forbidden, isTrue, reason: text);
    }
    expect(ApiException(401, 'Settings are locked').settingsLocked, isFalse);
  });

  testWidgets('a stale settings token locks Settings again', (tester) async {
    server.settingsLocked = true;
    final state = await boot(tester, server, size: const Size(390, 2200));
    await login(tester, state, server);
    state.api.settingsToken = 'stale';
    await openPage(tester, 'Settings');
    await settle(tester);
    await reveal(tester, find.text('Auto-scan Plex after downloads'));
    await tester.tap(find.text('Auto-scan Plex after downloads'));
    await settle(tester);
    expectVisible(find.text('Settings are locked'));
    await finish(tester, state);
  });

  testWidgets(
    'a user-access switch shows what was saved without a new status',
    (
      tester,
    ) async {
      final state = await boot(tester, server, size: const Size(1280, 2600));
      await login(tester, state, server);
      await openPage(tester, 'Settings');
      await settle(tester);
      server.failing.add('GET /api/status');
      final library = find.widgetWithText(SwitchListTile, 'Library');
      expect(tester.widget<SwitchListTile>(library).value, isFalse);
      await tester.tap(library);
      await settle(tester);
      expect(server.userPages['library'], isTrue);
      expect(tester.widget<SwitchListTile>(library).value, isTrue);
      expect(state.status!.userPages['library'], isTrue);
      await finish(tester, state);
    },
  );

  testWidgets('a switch tapped twice never shows a value in between', (
    tester,
  ) async {
    final state = await boot(tester, server, size: const Size(1280, 2600));
    await login(tester, state, server);
    await openPage(tester, 'Settings');
    await settle(tester);
    server.delays['PATCH /api/settings'] = const Duration(milliseconds: 150);
    server.calls.clear();
    final scan = find.widgetWithText(
      SwitchListTile,
      'Auto-scan Plex after downloads',
    );
    bool shown() => tester.widget<SwitchListTile>(scan).value;
    expect(shown(), isFalse);
    // on, off, on, off: the second and third are out of date when their turn
    // comes, so they are never sent
    for (final want in [true, false, true, false]) {
      await tester.tap(scan);
      await tester.pump();
      expect(shown(), want);
    }
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump();
      expect(shown(), isFalse);
    }
    expect(server.settings['auto_plex_scan'], isFalse);
    expect(server.count('PATCH /api/settings'), 2);

    // the Plex page reads the switch from the status: no need to wait for it
    await tester.tap(scan);
    await settle(tester);
    expect(state.status!.settings.autoPlexScan, isTrue);
    await finish(tester, state);
  });

  testWidgets('of two overlapping status answers the newer one counts', (
    tester,
  ) async {
    final state = await boot(tester, server);
    await login(tester, state, server);
    server.delays['GET /api/status'] = const Duration(milliseconds: 200);
    server.userPages['plex'] = true;
    await tester.runAsync(() async {
      final old = state.refreshStatus();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      state.applySettings(
        server.settings,
        userPages: {...server.userPages, 'plex': false},
      );
      await old;
    });
    expect(state.status!.userPages['plex'], isFalse);
    await finish(tester, state);
  });

  testWidgets('the password can be shown, and Enter logs in', (tester) async {
    final state = await boot(tester, server);
    TextField field() => tester.widget<TextField>(find.byType(TextField).last);
    expect(field().obscureText, isTrue);
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(field().obscureText, isFalse);
    await tester.enterText(find.byType(TextField).last, server.password);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(state.connected, isTrue);
    await finish(tester, state);
  });

  for (final (size, scale) in const [
    (Size(390, 844), 1.0),
    (Size(390, 844), 2.0),
    (Size(844, 390), 1.0),
    (Size(844, 390), 2.0),
    (Size(700, 900), 1.0),
    (Size(700, 900), 2.0),
    (Size(1200, 800), 1.0),
    (Size(1200, 800), 2.0),
  ]) {
    final label = '${size.width.toInt()}x${size.height.toInt()} at x$scale';
    testWidgets('login, navigation and settings lay out at $label', (
      tester,
    ) async {
      server.browseEmpty = true; // the poster grid has its own tests
      final state = await boot(tester, server, size: size, textScale: scale);
      await tester.enterText(find.byType(TextField).last, 'nope');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expectVisible(find.text('Wrong password'));
      expect(tester.takeException(), isNull);

      await tester.enterText(find.byType(TextField).last, server.password);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(state.connected, isTrue);
      await openPage(tester, 'Settings');
      await settle(tester);
      expect(tester.takeException(), isNull);

      final list = find.descendant(
        of: find.byType(ListView).hitTestable(),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text('Libraries by category'),
        200,
        scrollable: list.first,
      );
      await tester.pump();
      await tester.tap(find.text('Libraries by category'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.text('Clear cache'),
        200,
        scrollable: list.first,
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      await finish(tester, state);
    });
  }
}
