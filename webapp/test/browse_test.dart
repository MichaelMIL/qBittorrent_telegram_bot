// Widget tests for the "New on HeBits" browse feed: home-screen load,
// infinite scroll (including the stale-response guard), refresh, genre
// filter, per-category and per-tab state, error/empty states and the
// tile → detail round trip.
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/screens/browse_screen.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/widgets/common.dart';
import 'package:qbit_web/widgets/group_grid.dart';

import 'fake_server.dart';
import 'fonts.dart';
import 'harness.dart';

/// Scope a finder to the browse screen: every other screen stays mounted in
/// the shell's IndexedStack, and several of them also own a 'Reload' button
/// or an EmptyState.
Finder inBrowse(Finder finder) =>
    find.descendant(of: find.byType(BrowseScreen), matching: finder);

Finder get reload => inBrowse(find.byTooltip('Reload'));

/// A poster mark, or a tile's seeders, by its icon.
Finder mark(IconData icon) => inBrowse(
  find.descendant(of: find.byType(GroupTile), matching: find.byIcon(icon)),
);
Finder get grid => inBrowse(find.byType(CustomScrollView));

/// Boot and log in: Browse is the home screen on every width, so it is on
/// screen — and loading — as soon as the shell appears.
Future<AppState> openBrowse(
  WidgetTester tester,
  FakeServer server, {
  Size size = const Size(1200, 800),
  double scale = 1,
}) async {
  final state = await boot(tester, server, size: size, textScale: scale);
  await login(tester, state, server);
  await settle(tester, 20);
  return state;
}

/// Fling the grid towards its end so the load-more trigger fires.
Future<void> scrollToBottom(WidgetTester tester) async {
  await tester.drag(grid, const Offset(0, -4000));
  await tester.pump();
  await settle(tester, 20);
}

void main() {
  late FakeServer server;

  setUpAll(loadAppFonts); // what fits below a poster depends on them
  setUp(() async {
    server = FakeServer();
    await server.start();
  });
  tearDown(() => server.stop());

  testWidgets('browse is home: it loads once and other tabs leave it alone', (
    tester,
  ) async {
    final state = await boot(tester, server);
    await login(tester, state, server);
    expectVisible(inBrowse(find.text('New on HeBits')));
    await settle(tester); // first fetch fires once the shell is on screen
    expect(server.browseCalls, ['series/1']);
    expectVisible(inBrowse(find.text('Series Top 1 (2015)')));
    expectVisible(inBrowse(find.text('Series Pick 1 (2025)')));
    expectVisible(inBrowse(find.text('Series')));
    expectVisible(inBrowse(find.text('Movies')));

    await tester.tap(find.text('Library'));
    await settle(tester);
    expectNotVisible(find.text('New on HeBits'));
    expect(server.browseCalls, ['series/1']); // no refetch on leaving

    await finish(tester, state);
  });

  testWidgets('the rail shows browse first and keeps its content', (
    tester,
  ) async {
    final state = await openBrowse(tester, server);
    expect(server.browseCalls, ['series/1']);
    expectVisible(inBrowse(find.text('Series Top 1 (2015)')));

    await openPage(tester, 'Search');
    expectVisible(find.text('Search HeBits…'));
    await openPage(tester, 'Browse');
    expectVisible(inBrowse(find.text('Series Top 1 (2015)')));
    expect(server.browseCalls, ['series/1']);

    await finish(tester, state);
  });

  testWidgets('search is one tap away from browse on a phone', (tester) async {
    final state = await openBrowse(tester, server, size: const Size(390, 844));
    expectVisible(inBrowse(find.text('New on HeBits')));

    await tester.tap(find.byTooltip('Search HeBits'));
    await tester.pump();
    expectVisible(find.text('Search HeBits…'));
    expectNotVisible(find.text('New on HeBits'));

    await openPage(tester, 'Browse');
    expectVisible(inBrowse(find.text('New on HeBits')));
    expectVisible(inBrowse(find.text('Series Top 1 (2015)')));

    await finish(tester, state);
  });

  testWidgets('genre filter: pick Comedy, feed restarts, chip shows it, '
      'clear', (tester) async {
    final state = await openBrowse(tester, server);
    expect(server.browseGenres, ['']);

    await tester.tap(find.byTooltip('Filter by genre'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400)); // sheet animation
    expectVisible(find.text('All genres'));
    await tester.tap(find.text('Comedy'));
    await settle(tester, 20);
    expect(server.browseGenres.last, 'קומדיה');
    expect(server.browseCalls.last, 'series/1'); // from the top again
    expectVisible(inBrowse(find.text('Comedy')));

    // the chip's own button clears it again
    await tester.tap(find.byTooltip('Show all genres'));
    await settle(tester, 20);
    expect(server.browseGenres.last, '');
    expectVisible(inBrowse(find.text('Genre')));

    await finish(tester, state);
  });

  testWidgets('tiles show the favorite, freeleech, snatched and local marks', (
    tester,
  ) async {
    final state = await openBrowse(tester, server);

    expect(mark(Icons.star), findsOneWidget); // favorite, not auto-added
    expect(inBrowse(find.text('Free')), findsOneWidget); // freeleech release
    expect(mark(Icons.cloud_done_outlined), findsOneWidget); // snatched
    expect(mark(Icons.check_circle), findsOneWidget); // downloaded locally
    expect(mark(Icons.downloading), findsOneWidget); // downloading now
    expect(inBrowse(find.text('42%')), findsOneWidget);
    // the summary line of a multi-release group and of a single-release one,
    // each with its seeders
    expect(inBrowse(find.text('1080p · 4 releases')), findsOneWidget);
    expect(inBrowse(find.text('707')), findsOneWidget);
    expect(inBrowse(find.text('1080p · 1.90 GiB')), findsOneWidget);
    expect(inBrowse(find.text('9')), findsOneWidget);
    expect(mark(Icons.eco_outlined), findsNWidgets(2));

    await finish(tester, state);
  });

  for (final (size, scale) in const [
    (Size(844, 390), 1.0),
    (Size(844, 390), 2.0),
    (Size(390, 844), 2.0),
  ]) {
    final at = '${size.width.toInt()}x${size.height.toInt()} at ${scale}x text';
    testWidgets('small posters keep the release count and seeders: $at', (
      tester,
    ) async {
      server.browseFill = 6;
      final state = await openBrowse(tester, server, size: size, scale: scale);
      expect(tester.takeException(), isNull);
      final top = find.ancestor(
        of: find.text('Series Top 1 (2015)'),
        matching: find.byType(GroupTile),
      );
      for (final text in [RegExp(r'4 rel(eases|\.)$'), RegExp(r'^707$')]) {
        final line = find.descendant(
          of: top,
          matching: find.textContaining(text),
        );
        expect(line, findsOneWidget);
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: line, matching: find.byType(RichText)),
        );
        expect(paragraph.didExceedMaxLines, isFalse, reason: '$text is cut');
        // and not below the edge of the tile
        expect(
          tester.getRect(line).bottom,
          lessThanOrEqualTo(tester.getRect(top).bottom + 0.5),
        );
      }
      await finish(tester, state);
    });
  }

  testWidgets('a failed genre change is not mixed with the old genre', (
    tester,
  ) async {
    server
      ..browsePages = 3
      ..browseFill = 30;
    final state = await openBrowse(tester, server);
    server.browseStatus = 502;
    await tester.tap(find.byTooltip('Filter by genre'));
    await animate(tester);
    await tester.tap(find.text('Comedy'));
    await settle(tester);
    final banner = inBrowse(
      find.text("Couldn't load Comedy — still showing all genres"),
    );
    expectVisible(banner);

    // the server is back, but only Retry may ask it: for page 1
    server.browseStatus = 200;
    final before = server.browseCalls.length;
    await scrollToBottom(tester);
    expect(server.browseCalls, hasLength(before));
    expectVisible(banner);
    expectVisible(inBrowse(find.text('32 titles')));

    await tester.tap(inBrowse(find.byTooltip('Retry')));
    await settle(tester, 20);
    expect(server.browseCalls[before], 'series/1');
    expect(server.browseGenres[before], 'קומדיה');
    expect(banner, findsNothing);
    expectVisible(inBrowse(find.text('32 titles')));
    await scrollToBottom(tester);
    expect(server.browseCalls.last, 'series/2');
    expect(server.browseGenres.last, 'קומדיה');
    await finish(tester, state);
  });

  testWidgets('a series unstarred on another page loses its star here', (
    tester,
  ) async {
    final state = await openBrowse(tester, server);
    expect(mark(Icons.star), findsOneWidget);
    await openPage(tester, 'Library');
    await settle(tester);
    // the fake's list of favorites does not have it
    state.bumpFavorites();
    await settle(tester);
    expect(server.count('GET /api/favorites'), 0); // nobody is looking

    await openPage(tester, 'Browse');
    await settle(tester);
    expect(mark(Icons.star), findsNothing);
    expect(server.count('GET /api/favorites'), 1);
    expect(server.browseCalls, ['series/1']); // the feed itself is not reloaded
    await finish(tester, state);
  });

  testWidgets('short pages keep loading until the feed is full', (
    tester,
  ) async {
    server.browsePages = 3; // two tiles per page never fill a 1200x800 window
    final state = await openBrowse(tester, server);

    expect(server.browseCalls, ['series/1', 'series/2', 'series/3']);
    expectVisible(inBrowse(find.text('Series Top 1 (2015)')));
    expectVisible(inBrowse(find.text('Series Top 3 (2015)')));
    expect(
      find.text("That's everything — 6 titles.", skipOffstage: false),
      findsOneWidget,
    );
    expectVisible(inBrowse(find.text('6 titles · all')));

    await finish(tester, state);
  });

  testWidgets('scrolling near the bottom loads the next page and appends', (
    tester,
  ) async {
    server
      ..browsePages = 3
      ..browseFill = 30; // 32 tiles per page → the grid scrolls
    final state = await openBrowse(tester, server);
    expect(server.browseCalls, ['series/1']);
    expectVisible(inBrowse(find.text('32 titles')));

    await scrollToBottom(tester);
    expect(server.browseCalls, ['series/1', 'series/2']);
    // appended, not replaced: the counter covers both pages (tiles that were
    // scrolled away are unbuilt by the lazy grid, so count, don't find them)
    expectVisible(inBrowse(find.text('64 titles')));

    await scrollToBottom(tester);
    expect(server.browseCalls, ['series/1', 'series/2', 'series/3']);
    await scrollToBottom(tester);
    expect(server.browseCalls, ['series/1', 'series/2', 'series/3']); // done
    expect(
      find.text("That's everything — 96 titles.", skipOffstage: false),
      findsOneWidget,
    );

    await finish(tester, state);
  });

  testWidgets('a superseded response is dropped', (tester) async {
    // page 2 crawls; a reload (page 1) is answered first → page 2 must be
    // ignored when it finally lands
    server
      ..browsePages = 3
      ..browseFill = 30
      ..browseDelay['series/2'] = const Duration(milliseconds: 600);
    final state = await openBrowse(tester, server);

    await tester.drag(grid, const Offset(0, -4000));
    await tester.pump(); // asks for page 2
    await tester.tap(reload); // asks for page 1 before 2 lands
    await settle(tester, 40);

    expect(server.browseCalls, ['series/1', 'series/2', 'series/1']);
    expect(
      find.text('Series Top 2 (2015)', skipOffstage: false),
      findsNothing,
    );
    expect(
      find.text('Series Top 1 (2015)', skipOffstage: false),
      findsOneWidget,
    );

    await finish(tester, state);
  });

  testWidgets('reload starts over from page 1', (tester) async {
    server.browsePages = 3;
    final state = await openBrowse(tester, server);
    expect(server.browseCalls, ['series/1', 'series/2', 'series/3']);

    await tester.tap(reload);
    await tester.pump();
    // the grid keeps rendering under a thin progress line
    expectVisible(inBrowse(find.text('Series Top 1 (2015)')));
    expect(inBrowse(find.byType(LinearProgressIndicator)), findsOneWidget);
    expect(inBrowse(find.byType(CircularProgressIndicator)), findsNothing);
    await settle(tester, 20);

    expect(server.browseCalls, [
      'series/1',
      'series/2',
      'series/3',
      'series/1',
      'series/2',
      'series/3',
    ]);
    expectVisible(inBrowse(find.text('Series Top 3 (2015)')));

    await finish(tester, state);
  });

  testWidgets('pull to refresh starts over from page 1', (tester) async {
    final state = await openBrowse(tester, server);

    final drag = await tester.startGesture(tester.getCenter(grid));
    for (var i = 0; i < 8; i++) {
      await drag.moveBy(const Offset(0, 50));
      await tester.pump();
    }
    await drag.up();
    // the indicator has to animate into place before it calls onRefresh, and
    // settle() only pumps zero-duration frames between its I/O windows
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester, 20);

    expect(server.browseCalls, ['series/1', 'series/1']);
    expectVisible(inBrowse(find.text('Series Top 1 (2015)')));

    await finish(tester, state);
  });

  testWidgets('a failed first load shows the server detail and retries', (
    tester,
  ) async {
    server.browseStatus = 502;
    final state = await openBrowse(tester, server);
    expectVisible(inBrowse(find.text(server.browseDetail)));
    expect(inBrowse(find.text('Retry')), findsOneWidget);

    await tester.tap(inBrowse(find.text('Retry')));
    await settle(tester);
    expect(server.browseCalls, ['series/1', 'series/1']);
    expectVisible(inBrowse(find.text(server.browseDetail)));

    server.browseStatus = 200;
    await tester.tap(inBrowse(find.text('Retry')));
    await settle(tester);
    expectVisible(inBrowse(find.text('Series Top 1 (2015)')));
    expect(inBrowse(find.text(server.browseDetail)), findsNothing);

    await finish(tester, state);
  });

  testWidgets('a failed next page shows the error in the footer with a retry', (
    tester,
  ) async {
    server
      ..browsePages = 2
      ..browseFill = 30;
    final state = await openBrowse(tester, server);
    expect(server.browseCalls, ['series/1']);

    server.browseStatus = 502;
    await scrollToBottom(tester);
    expect(server.browseCalls, ['series/1', 'series/2']);
    expectVisible(inBrowse(find.text(server.browseDetail)));
    // page 1 is kept; the error lives under the grid
    expectVisible(inBrowse(find.text('32 titles')));

    server.browseStatus = 200;
    await tester.tap(inBrowse(find.text('Retry')));
    await settle(tester, 20);
    expect(server.browseCalls, ['series/1', 'series/2', 'series/2']);
    expect(
      find.text("That's everything — 64 titles.", skipOffstage: false),
      findsOneWidget,
    );

    await finish(tester, state);
  });

  testWidgets('an empty feed offers a reload', (tester) async {
    server.browseEmpty = true;
    final state = await openBrowse(tester, server);

    expectVisible(inBrowse(find.text('HeBits had nothing new here.')));
    expect(inBrowse(find.text('Reload')), findsOneWidget);
    expect(inBrowse(find.text('Retry')), findsNothing);

    server.browseEmpty = false;
    await tester.tap(inBrowse(find.text('Reload')));
    await settle(tester);
    expect(server.browseCalls, ['series/1', 'series/1']);
    expectVisible(inBrowse(find.text('Series Top 1 (2015)')));

    await finish(tester, state);
  });

  testWidgets('a group with no releases is skipped, not rendered', (
    tester,
  ) async {
    server.browseGhost = true;
    final state = await openBrowse(tester, server);

    expect(inBrowse(find.text('Series Ghost 1 (2025)')), findsNothing);
    expectVisible(inBrowse(find.text('Series Top 1 (2015)')));
    expectVisible(inBrowse(find.text('Series Pick 1 (2025)')));
    expect(tester.takeException(), isNull);

    await finish(tester, state);
  });

  testWidgets('each category keeps its own feed', (tester) async {
    server.browsePages = 2;
    final state = await openBrowse(tester, server);
    expect(server.browseCalls, ['series/1', 'series/2']);

    await tester.tap(inBrowse(find.text('Movies')));
    await settle(tester, 20);
    expect(server.browseCalls, [
      'series/1',
      'series/2',
      'movies/1',
      'movies/2',
    ]);
    expectVisible(inBrowse(find.text('Movies Top 1 (2015)')));
    expectNotVisible(find.text('Series Top 2 (2015)'));
    // the series grid is only hidden — its groups are still there
    expect(
      find.text('Series Top 2 (2015)', skipOffstage: false),
      findsOneWidget,
    );

    await tester.tap(inBrowse(find.text('Series')));
    await settle(tester);
    expect(server.browseCalls.length, 4); // no refetch
    expectVisible(inBrowse(find.text('Series Top 2 (2015)')));
    expectNotVisible(find.text('Movies Top 1 (2015)'));

    await finish(tester, state);
  });

  testWidgets('leaving and re-entering the tab keeps the feed', (tester) async {
    final state = await openBrowse(tester, server);

    await tester.tap(find.text('Library'));
    await settle(tester);
    expectNotVisible(find.text('Series Top 1 (2015)'));
    expect(
      find.text('Series Top 1 (2015)', skipOffstage: false),
      findsOneWidget,
    );

    await tester.tap(find.text('Browse'));
    await settle(tester);
    expect(server.browseCalls, ['series/1']); // no refetch
    expectVisible(inBrowse(find.text('Series Top 1 (2015)')));

    await finish(tester, state);
  });

  testWidgets('a tile opens the group screen and the grid picks up the '
      'favorite', (tester) async {
    final state = await openBrowse(tester, server);
    expect(mark(Icons.star), findsOneWidget); // only the "Top" group

    await tester.tap(inBrowse(find.text('Series Pick 1 (2025)')));
    await settle(tester);
    expect(find.text('Series Pick 1'), findsOneWidget); // detail app bar
    expect(find.text('Series.Pick.1.1080p.WEB.H264-NTb'), findsOneWidget);

    await tester.tap(find.text('Add to favorites'));
    await settle(tester);
    expect(server.favAdded, ['pick-series-1']);
    expect(find.text('Favorite'), findsOneWidget);

    await tester.pageBack();
    await settle(tester);
    expectVisible(inBrowse(find.text('Series Top 1 (2015)')));
    expect(server.browseCalls, ['series/1']); // popping does not refetch
    expect(mark(Icons.star), findsNWidgets(2)); // marker repainted

    await finish(tester, state);
  });

  testWidgets('the first load shows a skeleton, not a spinner', (
    tester,
  ) async {
    server.browseDelay['series/1'] = const Duration(milliseconds: 700);
    final state = await boot(tester, server);
    await login(tester, state, server);
    expectVisible(inBrowse(find.byType(SkeletonGrid)));
    expect(inBrowse(find.byType(CircularProgressIndicator)), findsNothing);
    await settle(tester, 25);
    expect(inBrowse(find.byType(SkeletonGrid)), findsNothing);
    expectVisible(inBrowse(find.text('Series Top 1 (2015)')));
    await finish(tester, state);
  });

  testWidgets('a failed reload keeps the feed under a banner', (tester) async {
    final state = await openBrowse(tester, server);
    server.browseStatus = 502;
    await tester.tap(reload);
    await settle(tester);
    expectVisible(inBrowse(find.byType(StaleBanner)));
    expectVisible(inBrowse(find.text('Series Top 1 (2015)')));

    server.browseStatus = 200;
    await tester.tap(inBrowse(find.byTooltip('Retry')));
    await settle(tester);
    expect(inBrowse(find.byType(StaleBanner)), findsNothing);
    await finish(tester, state);
  });

  for (final size in const [Size(390, 844), Size(1200, 800), Size(844, 390)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('every state lays out at $label without overflow', (
      tester,
    ) async {
      server.browseEmpty = true;
      final state = await openBrowse(tester, server, size: size);
      expectVisible(inBrowse(find.text('HeBits had nothing new here.')));
      expect(tester.takeException(), isNull);

      server
        ..browseEmpty = false
        ..browseStatus = 502;
      await tester.tap(inBrowse(find.text('Reload')));
      await settle(tester);
      expectVisible(inBrowse(find.text(server.browseDetail)));
      expect(tester.takeException(), isNull);

      server
        ..browseStatus = 200
        ..browsePages = 2;
      await tester.tap(inBrowse(find.text('Retry')));
      await settle(tester, 20);
      expectVisible(inBrowse(find.text('Series Top 1 (2015)')));
      expect(
        find.text("That's everything — 4 titles.", skipOffstage: false),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await finish(tester, state);
    });
  }
}
