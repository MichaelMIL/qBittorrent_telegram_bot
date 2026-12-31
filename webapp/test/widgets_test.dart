import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/torrent_state.dart';
import 'package:qbit_web/widgets/common.dart';

import 'fake_server.dart';
import 'harness.dart';

Widget host(Widget child, {bool reducedMotion = false}) => MaterialApp(
  theme: AppTheme.light,
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reducedMotion),
    child: Scaffold(body: child),
  ),
);

double barValue(WidgetTester tester) => tester
    .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
    .value!;

void main() {
  group('torrent states', () {
    const expected = {
      'allocating': (TorrentGroup.queued, 'Allocating'),
      'checkingDL': (TorrentGroup.queued, 'Checking'),
      'checkingUP': (TorrentGroup.queued, 'Checking'),
      'checkingResumeData': (TorrentGroup.queued, 'Checking resume data'),
      'downloading': (TorrentGroup.downloading, 'Downloading'),
      'forcedDL': (TorrentGroup.downloading, 'Downloading (forced)'),
      'forcedUP': (TorrentGroup.complete, 'Seeding (forced)'),
      'forcedMetaDL': (TorrentGroup.downloading, 'Fetching metadata (forced)'),
      'metaDL': (TorrentGroup.downloading, 'Fetching metadata'),
      'error': (TorrentGroup.error, 'Error'),
      'missingFiles': (TorrentGroup.error, 'Missing files'),
      'moving': (TorrentGroup.queued, 'Moving files'),
      'pausedDL': (TorrentGroup.paused, 'Paused'),
      'pausedUP': (TorrentGroup.complete, 'Complete · paused'),
      'stoppedDL': (TorrentGroup.paused, 'Paused'),
      'stoppedUP': (TorrentGroup.complete, 'Complete · paused'),
      'queuedDL': (TorrentGroup.queued, 'Queued'),
      'queuedUP': (TorrentGroup.queued, 'Queued (seeding)'),
      'stalledDL': (TorrentGroup.stalled, 'Stalled'),
      'stalledUP': (TorrentGroup.complete, 'Complete'),
      'uploading': (TorrentGroup.complete, 'Seeding'),
      'unknown': (TorrentGroup.unknown, 'Unknown'),
    };

    test('every state has a group and a label', () {
      expect(torrentStates.keys.toSet(), expected.keys.toSet());
      expected.forEach((state, want) {
        final info = TorrentStateInfo.of(state);
        expect((info.group, info.label), want, reason: state);
      });
    });

    test('a state from the future keeps its raw name', () {
      final info = TorrentStateInfo.of('teleporting');
      expect((info.group, info.label), (TorrentGroup.unknown, 'teleporting'));
      expect(TorrentStateInfo.of('').label, 'Unknown');
    });

    testWidgets('a finished torrent that is paused looks finished', (
      tester,
    ) async {
      for (final state in ['pausedUP', 'stoppedUP']) {
        await tester.pumpWidget(host(StateChip(state)));
        expect(find.text('Complete · paused'), findsOneWidget);
        expect(find.byIcon(Icons.check), findsOneWidget);
        expect(find.byIcon(Icons.pause), findsNothing);
      }
    });

    testWidgets('chip shows label and glyph', (tester) async {
      await tester.pumpWidget(host(const StateChip('missingFiles')));
      expect(find.text('Missing files'), findsOneWidget);
      expect(find.byIcon(Icons.folder_off_outlined), findsOneWidget);
    });
  });

  group('AnimatedProgressBar', () {
    testWidgets('glides to a new value', (tester) async {
      await tester.pumpWidget(host(const AnimatedProgressBar(value: 0.2)));
      expect(barValue(tester), 0.2);
      await tester.pumpWidget(host(const AnimatedProgressBar(value: 0.8)));
      await tester.pump(const Duration(milliseconds: 100));
      expect(barValue(tester), allOf(greaterThan(0.2), lessThan(0.8)));
      await tester.pumpAndSettle();
      expect(barValue(tester), 0.8);
    });

    testWidgets('jumps under reduced motion', (tester) async {
      await tester.pumpWidget(
        host(const AnimatedProgressBar(value: 0.2), reducedMotion: true),
      );
      await tester.pumpWidget(
        host(const AnimatedProgressBar(value: 0.8), reducedMotion: true),
      );
      await tester.pump();
      expect(barValue(tester), 0.8);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('announces percent, never 100 before done', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        host(
          const Column(
            children: [
              AnimatedProgressBar.torrent(state: 'downloading', value: 0.42),
              AnimatedProgressBar(value: 0.998, label: 'Volume 1'),
              AnimatedProgressBar(value: 1),
              AnimatedProgressBar(value: double.nan),
            ],
          ),
        ),
      );
      expect(find.bySemanticsLabel('42 percent'), findsOneWidget);
      expect(find.bySemanticsLabel('Volume 1, 99 percent'), findsOneWidget);
      expect(find.bySemanticsLabel('100 percent'), findsOneWidget);
      expect(find.bySemanticsLabel('0 percent'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('error and healthy torrents differ in colour', (tester) async {
      Future<Color?> colorOf(String state) async {
        await tester.pumpWidget(
          host(AnimatedProgressBar.torrent(state: state, value: 0.5)),
        );
        return tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .color;
      }

      expect(await colorOf('missingFiles'), AppColors.light.error.color);
      expect(await colorOf('downloading'), AppColors.light.downloading.color);
    });
  });

  testWidgets('TitleText follows the language of the name', (tester) async {
    Future<TextDirection?> directionOf(String name) async {
      await tester.pumpWidget(host(TitleText(name)));
      return tester.widget<Text>(find.text(name)).textDirection;
    }

    expect(await directionOf('קופה ראשית 720p'), TextDirection.rtl);
    expect(await directionOf('Fauda.S05E10.1080p'), TextDirection.ltr);
  });

  testWidgets('skeletons shimmer, but not under reduced motion', (
    tester,
  ) async {
    await tester.pumpWidget(host(const SkeletonList()));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpWidget(host(const SkeletonGrid(), reducedMotion: true));
    await tester.pumpAndSettle();
    expect(find.byType(SkeletonCard), findsWidgets);
  });

  testWidgets('ErrorState retries; without a callback there is no button', (
    tester,
  ) async {
    var retries = 0;
    await tester.pumpWidget(
      host(ErrorState(message: 'Offline', onRetry: () => retries++)),
    );
    await tester.tap(find.text('Retry'));
    expect(retries, 1);
    await tester.pumpWidget(host(const ErrorState(message: 'Gone')));
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('messages and banner fit a small screen with 200% text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: Column(
            children: [
              StaleBanner(onRetry: () {}),
              const Expanded(
                child: EmptyState(
                  icon: Icons.inbox_outlined,
                  title: 'Nothing here yet',
                  message: 'Add a magnet link to get going.',
                ),
              ),
            ],
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('ContentWidth scrolls from the side margins', (tester) async {
    tester.view.physicalSize = const Size(1400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      host(
        ContentWidth(
          builder: (_, padding) => ListView.builder(
            padding: padding,
            itemCount: 50,
            itemBuilder: (_, i) => SizedBox(height: 50, child: Text('row $i')),
          ),
        ),
      ),
    );
    expect(tester.getTopLeft(find.text('row 0')).dx, 250);
    await tester.dragFrom(const Offset(20, 500), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.text('row 0'), findsNothing);
  });

  group('app', () {
    late FakeServer server;
    setUp(() async {
      server = FakeServer();
      await server.start();
    });
    tearDown(() => server.stop());

    for (final brightness in Brightness.values) {
      testWidgets('runs in ${brightness.name}', (tester) async {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        final state = await boot(tester, server);
        await login(tester, state, server);
        final theme = Theme.of(tester.element(find.byType(NavigationBar)));
        expect(theme.brightness, brightness);
        expect(
          theme.extension<AppColors>(),
          brightness == Brightness.dark ? AppColors.dark : AppColors.light,
        );
        expect(tester.takeException(), isNull);
        await finish(tester, state);
      });
    }
  });
}
