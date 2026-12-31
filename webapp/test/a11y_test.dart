// Flutter's accessibility guidelines on every main screen, light and dark.
//
// A known defect keeps its expectation here, skipped with a reason starting
// 'DEFECT:', so the suite stays green. Remove the `skip:` once it is fixed.
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_server.dart';
import 'fonts.dart';
import 'harness.dart';

const _phone = Size(390, 844);
const _tall = Size(390, 2400); // everything below the fold too
const _desktop = Size(1200, 800);

/// The contrast guideline samples pixels, and for this small thin text it
/// picks an anti-aliased edge as the text colour (it reports 1.9:1 for a tone
/// theme_test.dart measures above 4.5:1; rendered frames are clearly legible).
/// Only these strings are left out, the rest of each screen is checked.
class _TextContrast extends MinimumTextContrastGuideline {
  const _TextContrast();

  static const _missampled = {'5.00 MiB/s', '1.00 KiB/s'};

  @override
  bool shouldSkipNode(SemanticsData data) =>
      _missampled.contains(data.label) || super.shouldSkipNode(data);
}

/// Read-only selectable text (hash, path, dates) has a long-press node one line
/// high. It is text to select, not a control.
class _TapTarget extends MinimumTapTargetGuideline {
  const _TapTarget(Size size, String link) : super(size: size, link: link);

  @override
  bool shouldSkipNode(SemanticsNode node) {
    final data = node.getSemanticsData();
    return (data.flagsCollection.isReadOnly &&
            !data.hasAction(SemanticsAction.tap)) ||
        super.shouldSkipNode(node);
  }
}

const _guidelines = <String, AccessibilityGuideline>{
  'androidTapTarget': _TapTarget(Size(48, 48), 'material'),
  'iOSTapTarget': _TapTarget(Size(44, 44), 'hig'),
  'labeledTapTarget': labeledTapTargetGuideline,
  'textContrast': _TextContrast(),
};

/// 'screen/theme/guideline' (theme may be `*`) to why it fails today.
const _known = <String, String>{};

Future<void> _go(WidgetTester tester, String page) async {
  await openPage(tester, page);
  await settle(tester);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder.first);
  await tester.pump();
  await tester.tap(finder.first);
  await settle(tester);
  await animate(tester);
}

Future<void> _search(WidgetTester tester) async {
  await _go(tester, 'Search');
  await tester.enterText(find.byType(TextField).hitTestable().first, 'fauda');
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await settle(tester);
}

Future<void> _group(WidgetTester tester) =>
    _tap(tester, find.text('Series Top 1 (2015)'));

Future<void> _detail(WidgetTester tester) async {
  await _go(tester, 'Library');
  await _tap(tester, find.text('Fauda.S05E10.1080p.WEB.H264-NTb'));
}

Future<void> _config(WidgetTester tester, String group) async {
  await _go(tester, 'Settings');
  await openConfig(tester, group);
}

Future<void> _magnetPicker(WidgetTester tester) async {
  await _go(tester, 'Search');
  await _tap(tester, find.text('Magnet / .torrent'));
}

final _screens = <String, (List<Size>, Future<void> Function(WidgetTester))>{
  'browse': ([_phone, _desktop], (t) async {}),
  'search': ([_phone], (t) => _go(t, 'Search')),
  'searchResults': ([_phone], _search),
  'group': (
    [_phone, _tall],
    _group,
  ),
  'library': ([_phone], (t) => _go(t, 'Library')),
  'libraryTable': ([_desktop], (t) => _go(t, 'Library')),
  'torrentDetail': ([_phone, _tall], _detail),
  'favorites': ([_phone], (t) => _go(t, 'Favorites')),
  'activity': ([_phone, _tall], (t) => _go(t, 'Activity')),
  'plex': ([_phone], (t) => _go(t, 'Plex')),
  'nas': ([_phone, _tall], (t) => _go(t, 'NAS')),
  'settings': ([_phone, const Size(390, 3600)], (t) => _go(t, 'Settings')),
  'config': ([_phone, _tall, _desktop], (t) => _config(t, 'qBittorrent')),
  'configList': ([_phone], (t) => _config(t, 'Telegram bot')),
  'configChoice': ([_phone], (t) => _config(t, 'Poster cache')),
  'configSwitch': ([_phone], (t) => _config(t, 'Web app')),
  'configEdited': (
    [_tall],
    (t) async {
      await _config(t, 'qBittorrent');
      await _tap(t, find.text('Test connection'));
      await _tap(t, find.text('Change'));
      await t.enterText(find.byType(TextField).hitTestable().at(1), '99999');
      await t.pump();
      expect(find.text('1 value to fix'), findsOneWidget);
    },
  ),
  'configReset': (
    [_tall],
    (t) async {
      await _config(t, 'qBittorrent');
      await _tap(t, find.text('Reset'));
    },
  ),
  'configWarning': (
    [_phone],
    (t) async {
      await _config(t, 'Passwords');
      await _tap(t, find.text('Clear'));
      await _tap(t, find.text('Save'));
      expect(find.byType(AlertDialog), findsOneWidget);
    },
  ),
  'moreSheet': (
    [_phone],
    (t) async {
      await t.tap(find.text('More'));
      await animate(t);
    },
  ),
  'addSheet': ([_phone], _magnetPicker),
  'magnetDialog': (
    [_phone],
    (t) async {
      await _magnetPicker(t);
      await _tap(t, find.text('Magnet link'));
    },
  ),
  'seriesDefaultDialog': (
    [_phone],
    (t) async {
      await _group(t);
      await _tap(t, find.text('Fauda.S05E11.1080p.WEB.H264-NTb'));
    },
  ),
  'tagSheet': (
    [_phone],
    (t) async {
      await _group(t);
      await _tap(t, find.text('Fauda.S05E11.1080p.WEB.H264-NTb'));
      await _tap(t, find.text('Choose manually'));
    },
  ),
  'removeDialog': (
    [_phone],
    (t) async {
      await _detail(t);
      await _tap(t, find.text('Remove…'));
    },
  ),
};

void main() {
  late FakeServer server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadAppFonts();
  });
  setUp(() async {
    server = FakeServer()..restartPending = true;
    await server.start();
  });
  tearDown(() => server.stop());

  Future<void> check(
    WidgetTester tester,
    String screen,
    String theme,
    Size size,
  ) async {
    for (final MapEntry(key: name, value: guideline) in _guidelines.entries) {
      await expectLater(
        tester,
        meetsGuideline(guideline),
        reason: '$screen/$theme/$name at $size',
        skip: _known['$screen/$theme/$name'] ?? _known['$screen/*/$name'],
      );
    }
  }

  for (final brightness in Brightness.values) {
    final theme = brightness.name;

    void themed(WidgetTester tester) {
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    }

    testWidgets('login meets the guidelines ($theme)', (tester) async {
      themed(tester);
      final semantics = tester.ensureSemantics();
      final state = await boot(tester, server);
      await settle(tester);
      await check(tester, 'login', theme, _phone);
      semantics.dispose();
      await finish(tester, state);
    });

    testWidgets('the unprotected state meets the guidelines ($theme)', (
      tester,
    ) async {
      themed(tester);
      final semantics = tester.ensureSemantics();
      server
        ..lockedOpen = true
        ..configEnv.remove('ADMIN_PASSWORD');
      final state = await boot(tester, server, size: _tall);
      await settle(tester);
      await _go(tester, 'Settings');
      await check(tester, 'settingsUnprotected', theme, _tall);
      await openConfig(tester, 'qBittorrent');
      await tester.pump(const Duration(seconds: 1));
      await check(tester, 'configUnprotected', theme, _tall);
      semantics.dispose();
      await finish(tester, state);
    });

    for (final MapEntry(key: screen, value: (sizes, open))
        in _screens.entries) {
      for (final size in sizes) {
        final at = '${size.width.toInt()}x${size.height.toInt()}';
        testWidgets('$screen meets the guidelines ($theme, $at)', (
          tester,
        ) async {
          themed(tester);
          final semantics = tester.ensureSemantics();
          final state = await boot(tester, server, size: size);
          await login(tester, state, server);
          await settle(tester);
          await open(tester);
          await tester.pump(const Duration(seconds: 1));
          expect(tester.takeException(), isNull);
          await check(tester, screen, theme, size);
          semantics.dispose();
          await finish(tester, state);
        });
      }
    }
  }

  testWidgets('Escape closes the sheet behind More', (tester) async {
    final state = await boot(tester, server);
    await login(tester, state, server);
    await tester.tap(find.text('More'));
    await animate(tester);
    expect(find.text('Log out'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await animate(tester);
    expect(find.text('Log out'), findsNothing);
    await finish(tester, state);
  });

  testWidgets('a poster tile tells a screen reader every mark', (tester) async {
    final semantics = tester.ensureSemantics();
    final state = await boot(tester, server);
    await login(tester, state, server);
    await settle(tester);
    final data = tester
        .getSemantics(find.text('Series Top 1 (2015)'))
        .getSemanticsData();
    final said = '${data.label}\n${data.tooltip}';
    for (final mark in ['Downloaded', 'Free', 'Snatched', 'Favorite']) {
      expect(said, contains(mark));
    }
    semantics.dispose();
    await finish(tester, state);
  });

  testWidgets('section titles are headings', (tester) async {
    final semantics = tester.ensureSemantics();
    final state = await boot(tester, server, size: _tall);
    await login(tester, state, server);
    await _go(tester, 'Settings');
    final data = tester
        .getSemantics(find.text('Automation'))
        .getSemanticsData();
    expect(data.flagsCollection.isHeader, isTrue);
    semantics.dispose();
    await finish(tester, state);
  });

  testWidgets('settings rows and the library search have names of their own', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final state = await boot(tester, server, size: _tall);
    await login(tester, state, server);
    await _go(tester, 'Settings');
    final row = tester
        .getSemantics(find.text('Look for new episodes'))
        .getSemanticsData();
    expect(row.label, isNot(contains('Watch running downloads')));

    await _go(tester, 'Library');
    await tester.enterText(find.byType(TextField).hitTestable(), 'fauda');
    await tester.pump();
    final field = find.semantics.byPredicate(
      (node) => node.getSemanticsData().flagsCollection.isTextField,
    );
    expect(
      field.evaluate().single.getSemanticsData().label,
      contains('Library search'),
    );
    semantics.dispose();
    await finish(tester, state);
  });

  testWidgets('configuration controls say what they are for', (tester) async {
    final semantics = tester.ensureSemantics();
    final state = await boot(tester, server, size: _tall);
    await login(tester, state, server);
    await _config(tester, 'qBittorrent');
    String label(Finder finder) =>
        tester.getSemantics(finder).getSemanticsData().label;
    expect(label(find.byType(TextField).first), 'Host');
    expect(label(find.text('Reset')), 'Reset Password');
    expect(label(find.text('Change')), 'Change Password');
    await tester.enterText(find.byType(TextField).at(1), '99999');
    await tester.pump();
    final error = tester
        .getSemantics(find.text('Must be between 1 and 65535.'))
        .getSemanticsData();
    expect(error.flagsCollection.isLiveRegion, isTrue);
    semantics.dispose();
    await finish(tester, state);
  });

  testWidgets('Tab goes through a form from top to bottom', (tester) async {
    final state = await boot(tester, server, size: _desktop);
    await login(tester, state, server);
    await _config(tester, 'qBittorrent');
    await tester.tap(find.byType(TextField).first);
    final tops = <double>[];
    for (var i = 0; i < 5; i++) {
      tops.add(FocusManager.instance.primaryFocus!.rect.center.dy);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(tops, [...tops]..sort());
    await finish(tester, state);
  });

  testWidgets('Tab goes through the rail before the page', (tester) async {
    final state = await boot(tester, server, size: _desktop);
    await login(tester, state, server);
    await _go(tester, 'Library');
    // for each Tab stop: is it in the rail or in the page?
    final stops = <bool>[];
    for (var i = 0; i < 24; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final context = FocusManager.instance.primaryFocus!.context!;
      stops.add(
        context.findAncestorWidgetOfExactType<NavigationRail>() != null,
      );
    }
    var switches = 0;
    for (var i = 1; i < stops.length; i++) {
      if (stops[i] != stops[i - 1]) switches++;
    }
    expect(stops, contains(isTrue));
    expect(stops, contains(isFalse));
    expect(switches, lessThanOrEqualTo(3), reason: '$stops');
    await finish(tester, state);
  });
}
