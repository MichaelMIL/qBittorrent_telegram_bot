// Widget tests for search, favorites, activity, Plex and NAS: request races,
// staying up to date, not polling while hidden, and every state of every
// screen at phone, landscape and desktop sizes and with enlarged text.
import 'dart:ui' show Tristate;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/models.dart';
import 'package:qbit_web/screens/activity_screen.dart';
import 'package:qbit_web/screens/favorites_screen.dart';
import 'package:qbit_web/screens/group_screen.dart';
import 'package:qbit_web/screens/nas_screen.dart';
import 'package:qbit_web/screens/plex_screen.dart';
import 'package:qbit_web/screens/search_screen.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/widgets/common.dart';
import 'package:qbit_web/widgets/release_row.dart';

import 'fake_server.dart';
import 'fonts.dart';
import 'harness.dart';

const phone = Size(390, 844);
const desktop = Size(1200, 800);
const landscape = Size(844, 390);

Finder within(Type screen, Finder finder) =>
    find.descendant(of: find.byType(screen), matching: finder);

/// Log in and open [page].
Future<AppState> open(
  WidgetTester tester,
  FakeServer server,
  String page, {
  Size size = phone,
}) async {
  final state = await boot(tester, server, size: size);
  await login(tester, state, server);
  await openPage(tester, page);
  await settle(tester);
  return state;
}

Future<void> searchFor(WidgetTester tester, String query) async {
  await tester.enterText(
    within(SearchScreen, find.byType(TextField)),
    query,
  );
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await tester.pump();
}

/// Let [time] pass, then let whatever it triggered finish.
Future<void> wait(WidgetTester tester, Duration time) async {
  await tester.pump(time);
  await settle(tester);
}

void main() {
  late FakeServer server;

  setUpAll(loadAppFonts);
  setUp(() async {
    server = FakeServer();
    await server.start();
  });
  tearDown(() => server.stop());

  group('search', () {
    testWidgets('a slow earlier query cannot replace a newer one', (
      tester,
    ) async {
      server.searchDelay['slow'] = const Duration(milliseconds: 500);
      final state = await open(tester, server, 'Search');
      await searchFor(tester, 'slow');
      await searchFor(tester, 'quick');
      await settle(tester, 25);
      expect(server.searches, containsAll(['slow/a/1', 'quick/a/1']));
      expectVisible(find.text('Results for “quick”'));
      expect(find.text('Results for “slow”'), findsNothing);
      await finish(tester, state);
    });

    testWidgets('clearing drops the answer still on its way', (tester) async {
      server.searchDelay['slow'] = const Duration(milliseconds: 300);
      final state = await open(tester, server, 'Search');
      await searchFor(tester, 'slow');
      await tester.tap(find.byTooltip('Clear search'));
      await settle(tester, 20);
      expect(find.text('Results for “slow”'), findsNothing);
      expectVisible(find.text('Find a movie or a series'));
      await finish(tester, state);
    });

    testWidgets('old results stay while the next ones load, and if they fail', (
      tester,
    ) async {
      final state = await open(tester, server, 'Search');
      expect(server.searches, isEmpty);
      await searchFor(tester, 'fauda');
      await settle(tester);
      expectVisible(find.text('Results for “fauda”'));

      server.searchDelay['fauda'] = const Duration(milliseconds: 300);
      await tester.tap(
        within(SegmentedButton<String>, find.text('Movies')).last,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expectVisible(find.text('Fauda (2015)'));
      expect(
        within(SearchScreen, find.byType(LinearProgressIndicator)),
        findsOneWidget,
      );
      expect(within(SearchScreen, find.byType(SkeletonGrid)), findsNothing);
      await settle(tester, 20);
      expect(server.searches, ['fauda/a/1', 'fauda/1/1']);

      server.failing.add('GET /api/search');
      await searchFor(tester, 'other');
      await settle(tester);
      expectVisible(
        find.text('Something is down. Still showing “fauda”.'),
      );
      expectVisible(find.text('Fauda (2015)'));

      server.failing.clear();
      await tester.tap(within(SearchScreen, find.byTooltip('Retry')));
      await settle(tester);
      expectVisible(find.text('Results for “other”'));
      await finish(tester, state);
    });

    testWidgets('typing alone asks for nothing', (tester) async {
      final state = await open(tester, server, 'Search');
      await tester.enterText(
        within(SearchScreen, find.byType(TextField)),
        'fau',
      );
      await wait(tester, const Duration(seconds: 2));
      expect(server.searches, isEmpty);
      await finish(tester, state);
    });
  });

  group('favorites', () {
    Finder autoSwitch() => within(FavoritesScreen, find.byType(Switch));
    bool isOn(WidgetTester tester) => tester.widget<Switch>(autoSwitch()).value;

    testWidgets('a series starred elsewhere shows up', (tester) async {
      final state = await open(tester, server, 'Favorites');
      expect(within(FavoritesScreen, find.byType(FavoriteCard)), findsOne);

      await openPage(tester, 'Browse');
      await settle(tester);
      await tester.tap(find.text('Series Pick 1 (2025)'));
      await settle(tester);
      await tester.tap(find.text('Add to favorites'));
      await settle(tester);
      await tester.pageBack();
      await settle(tester);
      await animate(tester);

      await openPage(tester, 'Favorites');
      await settle(tester);
      expect(
        within(FavoritesScreen, find.text('Series Pick 1 (2025)')),
        findsOneWidget,
      );
      await finish(tester, state);
    });

    testWidgets('reloads when the revision changes while it is showing', (
      tester,
    ) async {
      final state = await open(tester, server, 'Favorites');
      final before = server.count('GET /api/favorites');
      state.bumpFavorites();
      await settle(tester);
      expect(server.count('GET /api/favorites'), before + 1);
      await finish(tester, state);
    });

    testWidgets('the auto-add switch flips before the server answers', (
      tester,
    ) async {
      server.delays['PATCH /api/favorites/1234'] = const Duration(
        milliseconds: 300,
      );
      final state = await open(tester, server, 'Favorites');
      expect(isOn(tester), isFalse);
      await tester.tap(autoSwitch());
      await tester.pump();
      expect(isOn(tester), isTrue);
      expect(server.favAuto, isFalse); // not told yet
      await settle(tester, 20);
      expect(isOn(tester), isTrue);
      expect(server.favAuto, isTrue);
      expect(find.text('Auto-add on: michael · tv · 1080p'), findsOneWidget);
      await finish(tester, state);
    });

    testWidgets('and flips back when the server refuses', (tester) async {
      server.failing.add('PATCH /api/favorites/1234');
      final state = await open(tester, server, 'Favorites');
      await tester.tap(autoSwitch());
      await tester.pump();
      expect(isOn(tester), isTrue);
      await settle(tester);
      expect(isOn(tester), isFalse);
      expect(find.text('Something is down.'), findsOneWidget);
      await finish(tester, state);
    });
  });

  group('screen readers', () {
    SemanticsData semanticsOf(WidgetTester tester, Finder finder) =>
        tester.getSemantics(finder).getSemanticsData();

    testWidgets('favorites name the series on card and switch', (tester) async {
      final semantics = tester.ensureSemantics();
      final state = await open(tester, server, 'Favorites');
      final card = semanticsOf(tester, find.text('Fauda (2015)'));
      expect(card.flagsCollection.isButton, isTrue);
      for (final on in [false, true]) {
        final toggle = semanticsOf(tester, find.text('Auto-add new episodes'));
        expect(toggle.label, contains('Auto-add new episodes of Fauda (2015)'));
        expect(
          toggle.label,
          contains(on ? 'Added with the default above' : 'Only notify me'),
        );
        expect(
          toggle.flagsCollection.isToggled,
          on ? Tristate.isTrue : Tristate.isFalse,
        );
        if (!on) {
          await tester.tap(find.text('Auto-add new episodes'));
          await settle(tester);
        }
      }
      semantics.dispose();
      await finish(tester, state);
    });

    testWidgets('NAS rows are separate, and a full volume says so', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final state = await open(tester, server, 'NAS', size: desktop);
      final disk = semanticsOf(tester, find.textContaining('Slot 1'));
      expect(disk.label, isNot(contains('Slot 2')));
      expectVisible(find.text('Almost full'));
      expect(
        semanticsOf(tester, find.text('Almost full')).label,
        contains('DataVol1'),
      );
      semantics.dispose();
      await finish(tester, state);
    });

    testWidgets('search has a name, and announces what it found', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final state = await open(tester, server, 'Search');
      await searchFor(tester, 'fauda');
      await settle(tester);
      final field = semanticsOf(
        tester,
        find.byType(EditableText).hitTestable(),
      );
      expect(field.label, 'Search HeBits');
      expect(field.flagsCollection.isHeader, isFalse);
      final found = semanticsOf(tester, find.text('Results for “fauda”'));
      expect(found.label, 'Results for “fauda”, page 1 of 2');
      expect(found.flagsCollection.isLiveRegion, isTrue);

      server.answers['GET /api/search'] = {
        'query': 'x',
        'groups': <Object>[],
      };
      await searchFor(tester, 'x');
      await settle(tester);
      expect(
        semanticsOf(
          tester,
          find.text('No results on HeBits for “x”.'),
        ).flagsCollection.isLiveRegion,
        isTrue,
      );
      semantics.dispose();
      await finish(tester, state);
    });
  });

  testWidgets('the pager stays in view with enlarged text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    final state = await open(tester, server, 'Search');
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    await tester.pump();
    await searchFor(tester, 'fauda');
    await settle(tester);
    expect(find.byTooltip('Next page').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('Next page'));
    await settle(tester);
    expect(server.searches.last, 'fauda/a/2');
    await finish(tester, state);
  });

  for (final (page, label) in const [
    ('Search', 'Magnet / .torrent'),
    ('Favorites', 'Check episodes'),
    ('Plex', 'Scan all'),
  ]) {
    testWidgets('$page: the button floats on upright phones only', (
      tester,
    ) async {
      final state = await open(tester, server, page);
      final floating = find.widgetWithText(FloatingActionButton, label);
      expect(floating.hitTestable(), findsOneWidget);
      for (final size in [landscape, desktop]) {
        tester.view.physicalSize = size;
        await settle(tester, 2);
        expect(floating, findsNothing);
        expect(
          find.descendant(of: find.byType(AppBar), matching: find.text(label)),
          findsOneWidget,
        );
      }
      await finish(tester, state);
    });
  }

  group('a long title leaves the buttons within reach', () {
    for (final (size, scale) in const [
      (Size(1280, 770), 1.0),
      (Size(1280, 770), 1.5),
      (Size(1440, 800), 1.0),
      (landscape, 1.0),
      (landscape, 2.0),
      (phone, 2.0),
    ]) {
      final at =
          '${size.width.toInt()}x${size.height.toInt()} at ${scale}x text';
      testWidgets(at, (tester) async {
        server.answers['GET /api/search'] = {
          'query': 'rings',
          'page': 1,
          'pages': 1,
          'groups': [
            {
              ...server.fauda,
              'name_en': 'The Lord of the Rings: The Rings of Power',
              'name_he': 'שר הטבעות: טבעות הכוח',
              'favorite': false,
              'torrents': [
                for (var i = 1; i < 40; i++)
                  FakeServer.release(i, 'Rings.S05E11.1080p', '1080p', 4),
              ],
            },
          ],
        };
        final state = await open(tester, server, 'Search', size: size);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await searchFor(tester, 'rings');
        await settle(tester);
        final title = find.textContaining('The Lord of the Rings');
        await tester.ensureVisible(title);
        await tester.pump();
        await tester.tap(title);
        await settle(tester);
        expect(tester.takeException(), isNull);

        final page = within(GroupScreen, find.byType(CustomScrollView));
        final buttons = [
          find.text('Add to favorites').hitTestable(),
          find.text('IMDB').hitTestable(),
        ];
        bool shown(Finder button) => button.evaluate().isNotEmpty;
        if (size == landscape && scale == 1) {
          expect(buttons.every(shown), isTrue, reason: 'at rest');
        }
        final seen = <Finder>{};
        for (var i = 0; i < 12; i++) {
          seen.addAll(buttons.where(shown));
          await tester.drag(page, const Offset(0, -120));
          await tester.pump();
        }
        expect(seen, hasLength(2));
        expect(tester.takeException(), isNull);
        await finish(tester, state);
      });
    }

    testWidgets('a column that fits stays put', (tester) async {
      final state = await open(
        tester,
        server,
        'Search',
        size: const Size(1280, 1000),
      );
      server.answers['GET /api/search'] = {
        'query': 'x',
        'groups': [
          {
            ...server.fauda,
            'torrents': [
              for (var i = 1; i < 40; i++)
                FakeServer.release(i, 'Fauda.S05E11.1080p', '1080p', 4),
            ],
          },
        ],
      };
      await searchFor(tester, 'x');
      await settle(tester);
      await tester.tap(find.text('Fauda (2015)'));
      await settle(tester);
      final button = find.text('IMDB').hitTestable();
      final top = tester.getTopLeft(button);
      await tester.drag(
        within(GroupScreen, find.byType(CustomScrollView)),
        const Offset(0, -900),
      );
      await tester.pump();
      expect(tester.getTopLeft(button), top);
      await finish(tester, state);
    });
  });

  group('polling', () {
    for (final (page, call, period) in const [
      ('Activity', 'GET /api/events', Duration(seconds: 20)),
      ('NAS', 'GET /api/nas', Duration(seconds: 60)),
    ]) {
      testWidgets('$page polls only while it can be seen', (tester) async {
        final state = await boot(tester, server, size: desktop);
        await login(tester, state, server);
        expect(server.count(call), 0); // not before the first visit
        await openPage(tester, page);
        await settle(tester);
        final opened = server.count(call);
        await wait(tester, period);
        expect(server.count(call), opened + 1);

        // another tab: TickerMode off
        await openPage(tester, 'Search');
        await settle(tester);
        final left = server.count(call);
        await wait(tester, period * 3);
        expect(server.count(call), left);
        await openPage(tester, page);
        await settle(tester);
        expect(server.count(call), left + 1); // at once

        // hidden browser tab
        tester.binding
          ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
          ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        final hidden = server.count(call);
        await wait(tester, period * 3);
        expect(server.count(call), hidden);
        tester.binding
          ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
          ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await settle(tester);
        expect(server.count(call), hidden + 1);
        await finish(tester, state);
      });
    }

    testWidgets('the NAS page follows the period set on the server', (
      tester,
    ) async {
      server.answers['GET /api/nas'] = {
        'configured': true,
        'agents': <Object>[],
        'refresh': {'page_reload_seconds': 10},
      };
      final state = await open(tester, server, 'NAS');
      final before = server.count('GET /api/nas');
      await wait(tester, const Duration(seconds: 10));
      expect(server.count('GET /api/nas'), before + 1);
      await finish(tester, state);
    });
  });

  group('activity', () {
    testWidgets('a dismissed event stays away, unless that failed', (
      tester,
    ) async {
      server.answers['DELETE /api/events/4'] = {'ok': true};
      server.failing.add('DELETE /api/events/3');
      final state = await open(tester, server, 'Activity', size: desktop);
      final bear = find.textContaining('The Bear (2022)');
      final fauda = find.text('Fauda (2015) — auto-added');
      expectVisible(bear);

      await tester.tap(find.byTooltip('Dismiss').first);
      await tester.pump();
      expect(bear, findsNothing);
      // the fake server still lists it: such an answer must not revive it
      await wait(tester, const Duration(seconds: 20));
      expect(bear, findsNothing);

      await tester.tap(find.byTooltip('Dismiss').first);
      await tester.pump();
      expect(fauda, findsNothing);
      await settle(tester);
      expectVisible(fauda);
      await finish(tester, state);
    });

    test('day headings', () {
      final now = DateTime(2026, 9, 5, 0, 30); // a Saturday
      expect(dayLabel(DateTime(2026, 9, 5), now), 'Today');
      expect(dayLabel(DateTime(2026, 9, 4, 23, 59), now), 'Yesterday');
      expect(dayLabel(DateTime(2026, 9, 2), now), 'Wednesday');
      expect(dayLabel(DateTime(2026, 8, 29), now), '29 August');
      expect(dayLabel(DateTime(2025, 12, 31), now), '31 December 2025');
    });
  });

  test('NAS alert keys read as sentences', () {
    final report = NasReport.fromJson({
      'disks': [
        {'slot': 2, 'temp_c': 61, 'health': 'warning'},
      ],
      'volumes': [
        {'label': 'Data:1', 'used_percent': 93.6, 'status': 'degraded'},
      ],
      'system': {'health': 'bad'},
    });
    String text(String key) => nasAlertText(key, report);
    expect(text('disk:2:temp'), 'Disk 2 is hot: 61 °C');
    expect(text('disk:9:temp'), 'Disk 9 is hot');
    expect(text('disk:2:health'), 'Disk 2 health is warning');
    expect(text('vol:Data:1:usage'), 'Volume Data:1 is 94% full');
    expect(text('vol:Data:1:status'), 'Volume Data:1 status is degraded');
    expect(text('system:health'), 'System health is bad');
    expect(text('agent:offline'), 'The agent has stopped reporting');
    expect(text('fan:3:slow'), 'fan 3 slow');
  });

  test('HeBits categories trade their emoji for an icon', () {
    IconLabel of(String raw) => IconLabel.category(raw);
    expect((of('📺 TV').icon, of('📺 TV').text), (Icons.tv, 'TV'));
    expect(of('🎬 Movie Packs').icon, Icons.movie_outlined);
    expect(
      (of('🦄 New thing').icon, of('🦄 New thing').text),
      (
        null,
        'New thing',
      ),
    );
    expect(of('סרטים').text, 'סרטים');
  });

  test('posters decode near the size they are shown at', () {
    expect(Poster.decodeWidth(180, 1), 200);
    expect(Poster.decodeWidth(180, 2), 400);
    expect(Poster.decodeWidth(180, 3), isNull); // the server sends 500 px
    expect(Poster.decodeWidth(double.infinity, 1), isNull);
  });

  group('every state lays out without overflow', () {
    for (final (size, scale) in const [
      (phone, 1.0),
      (phone, 2.0),
      (landscape, 1.0),
      (desktop, 1.0),
      (desktop, 2.0),
    ]) {
      final at =
          '${size.width.toInt()}x${size.height.toInt()} at ${scale}x text';

      void enlarge(WidgetTester tester) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(
          tester.platformDispatcher.clearTextScaleFactorTestValue,
        );
      }

      for (final (page, screen, call, empty, data) in const [
        (
          'Favorites',
          FavoritesScreen,
          'GET /api/favorites',
          {'favorites': <Object>[]},
          FavoriteCard,
        ),
        (
          'Activity',
          ActivityScreen,
          'GET /api/events',
          {'events': <Object>[]},
          EventCard,
        ),
        (
          'Plex',
          PlexScreen,
          'GET /api/plex/sections',
          {'sections': <Object>[]},
          ToneBadge,
        ),
        (
          'NAS',
          NasScreen,
          'GET /api/nas',
          {'configured': false, 'agents': <Object>[]},
          HealthChip,
        ),
      ]) {
        testWidgets('$page $at', (tester) async {
          enlarge(tester);
          server.answers[call] = empty;
          server.delays[call] = const Duration(milliseconds: 200);
          final state = await boot(tester, server, size: size);
          await login(tester, state, server);

          await openPage(tester, page);
          expectVisible(within(screen, find.byType(Shimmer)));
          await settle(tester);
          expectVisible(within(screen, find.byType(EmptyState)));
          expect(tester.takeException(), isNull);

          // nothing to keep on screen: the whole pane says what went wrong
          server.failing.add(call);
          await wait(tester, const Duration(seconds: 61));
          expectVisible(within(screen, find.byType(ErrorState)));
          expectVisible(within(screen, find.text('Something is down.')));
          expect(tester.takeException(), isNull);

          server
            ..failing.clear()
            ..answers.clear();
          final retry = within(screen, find.text('Retry'));
          await tester.ensureVisible(retry);
          await tester.tap(retry);
          await settle(tester);
          expect(
            within(screen, find.byType(data, skipOffstage: false)),
            findsWidgets,
          );
          expect(tester.takeException(), isNull);

          // the poll fails: older data stays, under a banner
          server.failing.add(call);
          await wait(tester, const Duration(seconds: 61));
          expectVisible(within(screen, find.byType(StaleBanner)));
          expect(
            within(screen, find.byType(data, skipOffstage: false)),
            findsWidgets,
          );
          await tester.drag(
            within(screen, find.byType(Scrollable)).first,
            const Offset(0, -2000),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
          await finish(tester, state);
        });
      }

      testWidgets('Search and a title $at', (tester) async {
        enlarge(tester);
        final state = await open(tester, server, 'Search', size: size);
        expect(tester.takeException(), isNull);

        server.answers['GET /api/search'] = {
          'query': 'x',
          'groups': <Object>[],
        };
        await searchFor(tester, 'x');
        await settle(tester);
        expectVisible(find.text('No results on HeBits for “x”.'));
        expect(tester.takeException(), isNull);

        server.answers.clear();
        await searchFor(tester, 'fauda');
        await settle(tester);
        expect(tester.takeException(), isNull);

        final title = find.text('Fauda (2015)');
        await tester.ensureVisible(title);
        await tester.pump();
        await tester.tap(title);
        await settle(tester);
        expect(find.byType(GroupScreen), findsOneWidget);
        expect(
          find.byType(ReleaseRow, skipOffstage: false),
          findsAtLeast(1),
        );
        await tester.drag(
          within(GroupScreen, find.byType(CustomScrollView)),
          const Offset(0, -2000),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        await finish(tester, state);
      });
    }
  });

  testWidgets('a poster tile opens from the keyboard', (tester) async {
    final state = await open(tester, server, 'Search', size: desktop);
    await searchFor(tester, 'fauda');
    await settle(tester);
    final ink = find.ancestor(
      of: find.text('Fauda (2015)'),
      matching: find.byType(InkWell),
    );
    Focus.of(tester.element(find.text('Fauda (2015)'))).requestFocus();
    await tester.pump();
    expect(ink, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(find.byType(GroupScreen), findsOneWidget);
    await finish(tester, state);
  });
}
