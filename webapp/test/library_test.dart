// The library and torrent detail screens, driven through the real app against
// the fake server.
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/widgets/common.dart';
import 'package:qbit_web/widgets/torrent_row.dart';

import 'fake_server.dart';
import 'harness.dart';

const _fauda = 'Fauda.S05E10.1080p.WEB.H264-NTb';
const _movie = 'Some.Movie.2025.2160p.WEB.H265-NTb';

Finder _row(String name) => find.ancestor(
  of: find.text(name),
  matching: find.byType(TorrentRow),
);

Finder _inRow(String name, Finder what) =>
    find.descendant(of: _row(name), matching: what);

Future<AppState> _openLibrary(
  WidgetTester tester,
  FakeServer server, {
  Size size = const Size(390, 844),
  double textScale = 1,
}) async {
  final state = await boot(tester, server, size: size, textScale: textScale);
  await login(tester, state, server);
  await openPage(tester, 'Library');
  await settle(tester);
  return state;
}

Map<String, Object> _torrent(
  FakeServer server,
  String hash,
  String name,
  String state, {
  double progress = 0.5,
  List<String> tags = const [],
}) => {
  ...server.torrents.first,
  'hash': hash,
  'name': name,
  'state': state,
  'progress': progress,
  'dlspeed': 0,
  'upspeed': 0,
  'tags': tags,
};

void main() {
  late FakeServer server;

  setUp(() async {
    server = FakeServer();
    await server.start();
  });
  tearDown(() => server.stop());

  testWidgets('a slow answer to the previous filter is ignored', (
    tester,
  ) async {
    final state = await _openLibrary(tester, server);
    expectVisible(find.text(_movie));

    // the next unfiltered poll hangs on the server…
    server.torrentsDelay[''] = const Duration(milliseconds: 900);
    final before = server.count('GET /api/torrents');
    await tester.pump(const Duration(seconds: 5));
    await settle(tester, 2);
    expect(server.count('GET /api/torrents'), before + 1);

    // …while the user asks for one tag, which is answered at once
    await tester.tap(find.byTooltip('Tag or category'));
    await settle(tester, 6);
    await tester.tap(find.widgetWithText(ListTile, 'michael'));
    await settle(tester, 6);
    expectVisible(find.text(_fauda));
    expect(find.text(_movie), findsNothing);

    // the late answer to the old question must not bring the movie back
    await settle(tester, 30);
    expect(find.text(_movie), findsNothing);
    expect(find.widgetWithText(InputChip, 'michael'), findsOneWidget);

    await finish(tester, state);
  });

  testWidgets('switching the filter keeps the old rows until the new arrive', (
    tester,
  ) async {
    final state = await _openLibrary(tester, server);
    server.torrentsDelay['michael'] = const Duration(milliseconds: 500);
    await tester.tap(find.byTooltip('Tag or category'));
    await settle(tester, 6);
    await tester.tap(find.widgetWithText(ListTile, 'michael'));
    await animate(tester);
    expectVisible(find.text(_movie));
    expect(find.byType(SkeletonList), findsNothing);
    expect(
      tester
          .widget<SliverAnimatedOpacity>(find.byType(SliverAnimatedOpacity))
          .opacity,
      0.5,
    );

    await settle(tester, 24);
    expect(find.text(_movie), findsNothing);
    expectVisible(find.text(_fauda));
    await finish(tester, state);
  });

  testWidgets('a failed refresh keeps the rows, a failed filter does not', (
    tester,
  ) async {
    final state = await _openLibrary(tester, server);
    server.torrentsStatus = 503;
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    expectVisible(find.byType(StaleBanner));
    expectVisible(find.text(_movie));

    // the rows on screen are not "michael": showing them would be a lie
    await tester.tap(find.byTooltip('Tag or category'));
    await settle(tester, 6);
    await tester.tap(find.widgetWithText(ListTile, 'michael'));
    await settle(tester);
    expect(find.text(_movie), findsNothing);
    expectVisible(find.text('qBittorrent is not reachable'));
    expectVisible(find.text(server.torrentsDetail));

    server.torrentsStatus = 200;
    await tester.tap(find.text('Retry'));
    await settle(tester);
    expectVisible(find.text(_fauda));
    await finish(tester, state);
  });

  testWidgets('pause shows at once and is confirmed by the next answer', (
    tester,
  ) async {
    server.toggleDelay = const Duration(milliseconds: 400);
    final state = await _openLibrary(tester, server);
    expect(_inRow(_fauda, find.text('Downloading · 42.0%')), findsOneWidget);

    await tester.tap(_inRow(_fauda, find.byTooltip('Pause')));
    await tester.pump();
    // nothing has reached the server's torrents yet
    expect(server.torrents.first['state'], 'downloading');
    expect(_inRow(_fauda, find.text('Paused · 42.0%')), findsOneWidget);
    expect(_inRow(_fauda, find.byTooltip('Resume')), findsOneWidget);

    await settle(tester, 20);
    expect(server.calls, contains('POST /api/torrents/aaa/pause'));
    expect(_inRow(_fauda, find.text('Paused · 42.0%')), findsOneWidget);

    // and back again: the row must act on the new state, not a cached one
    await tester.tap(_inRow(_fauda, find.byTooltip('Resume')));
    await settle(tester, 20);
    expect(server.calls, contains('POST /api/torrents/aaa/resume'));
    expect(_inRow(_fauda, find.text('Downloading · 42.0%')), findsOneWidget);
    await finish(tester, state);
  });

  testWidgets('a refused pause is taken back with an error', (tester) async {
    server
      ..toggleDelay = const Duration(milliseconds: 300)
      ..toggleStatus = 502;
    final state = await _openLibrary(tester, server);
    await tester.tap(_inRow(_fauda, find.byTooltip('Pause')));
    await tester.pump();
    expect(_inRow(_fauda, find.text('Paused · 42.0%')), findsOneWidget);

    await settle(tester, 20);
    expect(_inRow(_fauda, find.text('Downloading · 42.0%')), findsOneWidget);
    expect(_inRow(_fauda, find.byTooltip('Pause')), findsOneWidget);
    expect(find.text('qBittorrent error: Conflict'), findsOneWidget);
    await finish(tester, state);
  });

  testWidgets('if qBittorrent never acts, its own state wins in the end', (
    tester,
  ) async {
    server.toggleApplies = false;
    final state = await _openLibrary(tester, server);
    await tester.tap(_inRow(_fauda, find.byTooltip('Pause')));
    await settle(tester);
    expect(_inRow(_fauda, find.text('Paused · 42.0%')), findsOneWidget);
    for (var i = 0; i < 2; i++) {
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
    }
    expect(_inRow(_fauda, find.text('Downloading · 42.0%')), findsOneWidget);
    await finish(tester, state);
  });

  testWidgets('pausing one torrent does not undo the pause before it', (
    tester,
  ) async {
    // qBittorrent takes a moment, and every tap asks for a new answer
    server.toggleApplies = false;
    server.torrents.addAll([
      for (final name in ['One', 'Two'])
        _torrent(server, name, name, 'forcedDL'),
    ]);
    final state = await _openLibrary(tester, server);
    for (final name in ['One', 'Two', _fauda]) {
      await tester.tap(_inRow(name, find.byTooltip('Pause')));
      await settle(tester, 2);
    }
    for (final name in ['One', 'Two', _fauda]) {
      expect(_inRow(name, find.byTooltip('Resume')), findsOneWidget);
    }
    await finish(tester, state);
  });

  testWidgets('tapping twice quickly ends where the user left it', (
    tester,
  ) async {
    server.toggleDelay = const Duration(milliseconds: 200);
    final state = await _openLibrary(tester, server);
    await tester.tap(_inRow(_fauda, find.byTooltip('Pause')));
    await tester.pump();
    await tester.tap(_inRow(_fauda, find.byTooltip('Resume')));
    await tester.pump();
    expect(_inRow(_fauda, find.byTooltip('Pause')), findsOneWidget);
    await settle(tester, 24);
    expect(server.torrents.first['state'], 'downloading');
    expect(server.calls.last, isNot(contains('pause')));
    await finish(tester, state);
  });

  testWidgets('paused offers Resume, and reads as finished once it is', (
    tester,
  ) async {
    server.torrents
      ..clear()
      ..addAll([
        for (final s in ['pausedDL', 'pausedUP', 'stoppedDL', 'stoppedUP'])
          _torrent(
            FakeServer(),
            s,
            'Name of $s',
            s,
            progress: s.endsWith('UP') ? 1 : 0.5,
          ),
      ]);
    final state = await _openLibrary(tester, server);
    for (final s in ['pausedDL', 'stoppedDL']) {
      expect(_inRow('Name of $s', find.text('Paused · 50.0%')), findsOneWidget);
    }
    for (final s in ['pausedUP', 'stoppedUP']) {
      expect(
        _inRow('Name of $s', find.text('Complete · paused')),
        findsOneWidget,
      );
      expect(_inRow('Name of $s', find.byIcon(Icons.check)), findsOneWidget);
    }
    expect(find.byTooltip('Resume'), findsNWidgets(4));
    // the state chips
    expect(find.text('Paused 2'), findsOneWidget);
    await tester.ensureVisible(find.text('Complete 2'));
    await tester.pump();
    await tester.tap(find.text('Complete 2'));
    await tester.pump();
    expect(find.byType(TorrentRow), findsNWidgets(2));
    expectVisible(find.text('Name of stoppedUP'));
    await finish(tester, state);
  });

  testWidgets('state chips and the name field narrow the list', (tester) async {
    server.torrents.add(
      _torrent(server, 'ccc', 'Paused.One', 'stoppedDL'),
    );
    final state = await _openLibrary(tester, server);
    expect(find.byType(TorrentRow), findsNWidgets(3));

    await tester.ensureVisible(find.text('Paused 1')); // the chips scroll
    await tester.pump();
    await tester.tap(find.text('Paused 1'));
    await tester.pump();
    expect(find.byType(TorrentRow), findsOneWidget);
    expectVisible(find.text('Paused.One'));

    await tester.ensureVisible(find.text('All 3'));
    await tester.pump();
    await tester.tap(find.text('All 3'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, 'movie');
    await tester.pump();
    expect(find.byType(TorrentRow), findsOneWidget);
    expectVisible(find.text(_movie));

    await tester.enterText(find.byType(TextField).last, 'zzz');
    await tester.pump();
    expectVisible(find.text('No torrent matches “zzz”'));
    await tester.tap(find.text('Clear filters'));
    await tester.pump();
    expect(find.byType(TorrentRow), findsNWidgets(3));
    await finish(tester, state);
  });

  testWidgets('a poll keeps unchanged rows and the scroll position', (
    tester,
  ) async {
    server.torrents.addAll([
      for (var i = 0; i < 40; i++)
        {
          ..._torrent(server, 'h$i', 'Filler $i', 'stalledUP', progress: 1),
          'added_on': 1000 - i, // below the other two
        },
    ]);
    final state = await _openLibrary(tester, server);
    final list = find.descendant(
      of: find.byType(CustomScrollView),
      matching: find.byType(Scrollable),
    );
    await tester.drag(list.first, const Offset(0, -60));
    await tester.pump(const Duration(seconds: 1));
    double offset() => tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!
        .offset;
    final before = offset();
    expect(before, greaterThan(0));
    final fauda = tester.widget(_row(_fauda));
    final movie = tester.widget(_row(_movie));

    server.torrents.first['progress'] = 0.5;
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    expect(offset(), before);
    expect(tester.widget(_row(_fauda)), isNot(same(fauda)));
    expect(tester.widget(_row(_movie)), same(movie)); // not even rebuilt
    await finish(tester, state);
  });

  testWidgets('an empty library can still be pulled to refresh', (
    tester,
  ) async {
    server.torrents.clear();
    final state = await _openLibrary(tester, server);
    expectVisible(find.text('No torrents yet'));
    final before = server.count('GET /api/torrents');
    await tester.fling(
      find.text('No torrents yet'),
      const Offset(0, 400),
      1000,
    );
    await tester.pump();
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await settle(tester);
    expect(server.count('GET /api/torrents'), greaterThan(before));
    await finish(tester, state);
  });

  testWidgets('the add button follows the permission', (tester) async {
    server.userPages.addAll({'library': true, 'add': false});
    final state = await boot(tester, server);
    await tester.enterText(find.byType(TextField).last, 'user');
    await tester.tap(find.text('Connect'));
    await settle(tester);
    await openPage(tester, 'Library');
    await settle(tester);
    expectVisible(find.text(_fauda));
    expect(find.byTooltip('Add torrent'), findsNothing);

    server.userPages['add'] = true;
    await tester.runAsync(state.refreshStatus);
    await tester.pump();
    expect(find.byTooltip('Add torrent'), findsOneWidget);
    await finish(tester, state);
  });

  testWidgets('desktop shows a table that sorts by its headings', (
    tester,
  ) async {
    final state = await _openLibrary(
      tester,
      server,
      size: const Size(1280, 800),
    );
    expect(find.byType(TorrentTableHeader), findsOneWidget);
    double y(String name) => tester.getTopLeft(find.text(name)).dy;
    expect(y(_fauda), lessThan(y(_movie))); // newest first

    await tester.tap(find.text('Size'));
    await tester.pump();
    expect(y(_movie), lessThan(y(_fauda))); // biggest first
    await tester.tap(find.text('Size'));
    await tester.pump();
    expect(y(_fauda), lessThan(y(_movie)));
    await finish(tester, state);
  });

  testWidgets('turning the phone or resizing the window loses nothing', (
    tester,
  ) async {
    final state = await _openLibrary(tester, server);
    await openSearch(tester);
    await settle(tester);
    await tester.enterText(find.byType(TextField).hitTestable().first, 'fauda');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await settle(tester);
    await openPage(tester, 'Library');
    await settle(tester);
    await tester.enterText(find.byType(TextField).hitTestable().first, 'movie');
    await tester.pump();
    expect(find.byType(TorrentRow), findsOneWidget);
    final searches = server.searches.length;

    for (final size in const [
      Size(844, 390),
      Size(1280, 800),
      Size(390, 844),
    ]) {
      tester.view.physicalSize = size;
      await settle(tester);
      expect(tester.takeException(), isNull, reason: '$size');
      expect(find.byType(TorrentRow), findsOneWidget, reason: '$size');
      expectVisible(find.text(_movie));
      await openPage(tester, 'Search');
      await settle(tester);
      expectVisible(find.text('Fauda (2015)'));
      await openPage(tester, 'Library');
      await settle(tester);
    }
    expect(server.searches, hasLength(searches));

    // what is open above the pages survives too
    await tester.tap(find.byTooltip('Clear').hitTestable());
    await tester.pump();
    await tester.tap(find.text(_fauda));
    await settle(tester);
    expectVisible(find.text('Transfer'));
    tester.view.physicalSize = const Size(844, 390);
    await settle(tester);
    expectVisible(find.text('Transfer'));
    await finish(tester, state);
  });

  testWidgets('on desktop a torrent opens next to the rail', (tester) async {
    final semantics = tester.ensureSemantics();
    final state = await _openLibrary(
      tester,
      server,
      size: const Size(1280, 800),
    );
    Future<void> open() async {
      await tester.tap(find.text(_fauda));
      await settle(tester);
      expectVisible(find.text('Transfer'));
      expect(find.byType(NavigationRail).hitTestable(), findsOneWidget);
      // for screen readers too
      expect(find.semantics.byLabel(RegExp('^Browse')), findsOne);
    }

    // the browser's Back closes the torrent first
    await open();
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('Transfer'), findsNothing);
    expectVisible(find.byType(TorrentTableHeader));

    // choosing a page, even the same one, closes it as well
    await open();
    await openPage(tester, 'Library');
    await settle(tester);
    expect(find.text('Transfer'), findsNothing);
    await open();
    await openPage(tester, 'Browse');
    await settle(tester);
    expect(find.text('Transfer'), findsNothing);
    expectVisible(find.text('New on HeBits'));
    await tester.binding.handlePopRoute();
    await settle(tester);
    expectVisible(find.byType(TorrentTableHeader));
    semantics.dispose();
    await finish(tester, state);
  });

  testWidgets('a torrent closes when its page is switched off', (tester) async {
    server.userPages['library'] = true;
    final state = await boot(tester, server);
    await tester.enterText(find.byType(TextField).last, 'user');
    await tester.tap(find.text('Connect'));
    await settle(tester);
    await openPage(tester, 'Library');
    await settle(tester);
    await tester.tap(find.text(_fauda));
    await settle(tester);
    expectVisible(find.text('Transfer'));

    server.userPages['library'] = false;
    await tester.pump(const Duration(seconds: 3)); // the next poll gets a 403
    await settle(tester, 20);
    expect(find.text('Transfer'), findsNothing);
    expect(find.byType(StaleBanner), findsNothing);
    expectVisible(find.text('New on HeBits'));
    expect(state.connected, isTrue);
    server.calls.clear();
    await tester.pump(const Duration(seconds: 10));
    await settle(tester);
    expect(server.count('GET /api/torrents/aaa'), 0);
    await finish(tester, state);
  });

  testWidgets('MAGNET: in capitals reaches the server in lower case', (
    tester,
  ) async {
    server.answers['POST /api/add/magnet'] = {'ok': true, 'name': 'magnet'};
    final state = await _openLibrary(tester, server);
    await tester.tap(find.byTooltip('Add torrent'));
    await animate(tester);
    await tester.tap(find.text('Magnet link'));
    await animate(tester);
    await tester.enterText(
      find.byType(TextField).last,
      ' MAGNET:?xt=urn:btih:ABC ',
    );
    await tester.tap(find.text('Continue'));
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'michael'));
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'tv'));
    await settle(tester, 20);
    expect(
      server.bodies['POST /api/add/magnet']?['magnet'],
      'magnet:?xt=urn:btih:ABC',
    );
    await finish(tester, state);
  });

  testWidgets('the detail names the raw qBittorrent state', (tester) async {
    server.torrents.first['state'] = 'forcedDL';
    final state = await _openLibrary(tester, server);
    await tester.tap(find.text(_fauda));
    await settle(tester);
    await tester.scrollUntilVisible(
      find.text('forcedDL'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView).hitTestable(),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('forcedDL'), findsOneWidget);
    await finish(tester, state);
  });

  testWidgets('rows and headings show the keyboard focus and say what they '
      'are', (tester) async {
    final semantics = tester.ensureSemantics();
    final state = await _openLibrary(
      tester,
      server,
      size: const Size(1280, 800),
    );
    final size = tester.getSemantics(find.bySemanticsLabel('Sort by size'));
    expect(size.rect.height, greaterThanOrEqualTo(48));
    await tester.tap(find.text('Size'));
    await tester.pump();
    expect(find.bySemanticsLabel('Size, sorted descending'), findsOneWidget);
    final pause = tester
        .getSemantics(_inRow(_fauda, find.byTooltip('Pause')))
        .getSemanticsData();
    expect((pause.tooltip, pause.label), ('Pause', _fauda));
    expect(
      tester
          .getSemantics(find.text(_fauda))
          .getSemanticsData()
          .flagsCollection
          .isButton,
      isTrue,
    );

    final outlined = find.byWidgetPredicate(
      (w) =>
          w is DecoratedBox &&
          w.position == DecorationPosition.foreground &&
          (w.decoration as BoxDecoration).border != null,
    );
    expect(outlined, findsNothing);
    final seen = <Type>{};
    for (var i = 0; i < 40; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      for (final type in [TorrentTableHeader, TorrentRow]) {
        final inside = find.descendant(
          of: find.byType(type),
          matching: outlined,
        );
        if (inside.evaluate().isNotEmpty) seen.add(type);
      }
    }
    expect(seen, {TorrentTableHeader, TorrentRow});
    semantics.dispose();
    await finish(tester, state);
  });

  testWidgets('the state line keeps its percentage at 200% text', (
    tester,
  ) async {
    final state = await _openLibrary(
      tester,
      server,
      size: const Size(320, 640),
      textScale: 2,
    );
    final line = tester.renderObject<RenderParagraph>(
      _inRow(_fauda, find.text('Downloading · 42.0%')),
    );
    expect(line.didExceedMaxLines, isFalse);
    await finish(tester, state);
  });

  testWidgets('a landscape phone gets its controls on one line', (
    tester,
  ) async {
    final state = await _openLibrary(
      tester,
      server,
      size: const Size(844, 390),
    );
    expect(
      tester.getCenter(find.text('All 2')).dy,
      closeTo(tester.getCenter(find.byType(TextField).last).dy, 4),
    );
    await finish(tester, state);
  });

  testWidgets('desktop adds from the bar, aligned with the content', (
    tester,
  ) async {
    final state = await _openLibrary(
      tester,
      server,
      size: const Size(1920, 1000),
    );
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(
      tester
          .getTopLeft(
            find.descendant(
              of: find.byType(AppBar),
              matching: find.text('Library'),
            ),
          )
          .dx,
      closeTo(
        tester.getTopLeft(find.byType(TorrentTableHeader)).dx + 16,
        1,
      ),
    );
    await tester.tap(find.text('Add torrent'));
    await animate(tester);
    expectVisible(find.text('Magnet link'));
    await finish(tester, state);
  });

  testWidgets('removing a torrent asks first and can delete its files', (
    tester,
  ) async {
    final state = await _openLibrary(tester, server);
    await tester.tap(find.text(_fauda));
    await settle(tester);
    expect(find.text(_fauda), findsOneWidget); // the name appears once
    await tester.tap(find.text('Remove…'));
    await animate(tester);
    expect(find.text('Remove this torrent?'), findsOneWidget);
    await tester.tap(find.text('Also delete the downloaded files'));
    await tester.pump();
    await tester.tap(find.text('Remove and delete files'));
    await settle(tester);
    expect(server.calls, contains('DELETE /api/torrents/aaa'));
    expectVisible(find.text('Library'));
    await finish(tester, state);
  });

  testWidgets('only the visible one of library and detail polls', (
    tester,
  ) async {
    final state = await _openLibrary(tester, server);
    await tester.tap(find.text(_fauda));
    await settle(tester);
    server.calls.clear();
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
    expect(server.count('GET /api/torrents'), 0);
    expect(server.count('GET /api/torrents/aaa'), greaterThan(0));

    await tester.pageBack();
    await settle(tester);
    expect(server.count('GET /api/torrents'), 1); // caught up at once
    await finish(tester, state);
  });

  for (final (size, scale) in const [
    (Size(390, 844), 1.0),
    (Size(390, 844), 2.0),
    (Size(844, 390), 1.0),
    (Size(844, 390), 2.0),
    (Size(1200, 800), 1.0),
    (Size(1200, 800), 2.0),
  ]) {
    final label = '${size.width.toInt()}x${size.height.toInt()} at x$scale';
    testWidgets('library and detail lay out at $label', (tester) async {
      server.torrents.addAll([
        _torrent(
          server,
          'long',
          'The.Lord.of.the.Rings.The.Rings.of.Power.S02E08.Shadow.and.Flame.'
              '2160p.AMZN.WEB-DL.DDP5.1.Atmos.DV.HDR10Plus.H.265-FLUX',
          'forcedMetaDL',
          tags: ['michael', 'kids', 'a tag with a rather long name'],
        ),
        _torrent(server, 'he', 'שטיסל - עונה 3 פרק 9 1080p', 'missingFiles'),
      ]);
      server.torrentsStatus = 503;
      final state = await _openLibrary(
        tester,
        server,
        size: size,
        textScale: scale,
      );
      expectVisible(find.byType(ErrorState));
      expect(tester.takeException(), isNull);

      server.torrentsStatus = 200;
      await tester.ensureVisible(find.text('Retry'));
      await tester.pump();
      await tester.tap(find.text('Retry'));
      await settle(tester);
      expectVisible(find.byType(TorrentRow));
      expect(tester.takeException(), isNull);

      server.torrentsStatus = 503;
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
      expectVisible(find.byType(StaleBanner));
      expect(tester.takeException(), isNull);
      server.torrentsStatus = 200;
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);

      await tester.tap(
        size.width >= 1200 && scale == 1
            ? find.widgetWithText(FilledButton, 'Add torrent')
            : find.byTooltip('Add torrent').hitTestable(),
      );
      await animate(tester);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Magnet link'));
      await animate(tester);
      await tester.tap(find.text('Continue'));
      await animate(tester);
      expect(find.text('A magnet link starts with “magnet:”'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Cancel'));
      await animate(tester);

      await tester.scrollUntilVisible(
        find.text(_fauda),
        120,
        scrollable: find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              ),
            )
            .first,
      );
      await tester.tap(find.text(_fauda));
      await settle(tester);
      expectVisible(find.text('Transfer', skipOffstage: false));
      expect(tester.takeException(), isNull);
      await finish(tester, state);
    });
  }
}
