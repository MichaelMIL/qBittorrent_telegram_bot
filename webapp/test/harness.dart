// Shared plumbing for the widget tests: they drive the real app against
// `FakeServer`, an in-process HTTP server, so there is no DI seam to fake.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/main.dart';
import 'package:qbit_web/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_server.dart';

/// Let real network calls (to the in-process fake server) complete, then
/// rebuild. Widget tests run under fake async, so I/O needs runAsync.
/// Each round trip needs real time (I/O) followed by a pump (microtasks
/// queued in the fake zone), so alternate the two a number of times.
Future<void> settle(WidgetTester tester, [int rounds = 12]) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 400));
}

Future<AppState> boot(
  WidgetTester tester,
  FakeServer server, {
  Size size = const Size(390, 844),
  double textScale = 1,
}) async {
  HttpOverrides.global = null; // flutter_test blocks HTTP by default
  SharedPreferences.setMockInitialValues({'baseUrl': server.url});
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final state = AppState();
  await tester.runAsync(state.init);
  await tester.pumpWidget(AppScope(state: state, child: const QbitApp()));
  await tester.pump();
  return state;
}

/// Tear the tree down, then the state (its poll timer would otherwise count
/// as a pending timer when the test ends).
Future<void> finish(WidgetTester tester, AppState state) async {
  await settle(tester); // let in-flight requests finish
  await tester.pumpWidget(const SizedBox());
  state.dispose(); // closes the HTTP client → no keep-alive timers
  await tester.pump(
    const Duration(minutes: 5),
  ); // flush whatever fake timers remain
}

Future<void> login(
  WidgetTester tester,
  AppState state,
  FakeServer server,
) async {
  expect(find.text('Connect'), findsOneWidget);
  await tester.enterText(find.byType(TextField).last, server.password);
  await tester.ensureVisible(find.text('Connect')); // short windows
  await tester.tap(find.text('Connect'));
  await settle(tester);
  expect(state.connected, isTrue);
}

/// Let an opening or closing sheet, dialog or page finish its animation.
Future<void> animate(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump();
}

/// Scroll the list on screen until [finder] is well inside it, so a tap lands.
Future<void> reveal(
  WidgetTester tester,
  Finder finder, {
  double delta = 200,
}) async {
  await tester.scrollUntilVisible(finder, delta);
  await tester.ensureVisible(finder);
  await tester.pump();
}

/// Switch the shell to the page called [label]: its slot in the bottom bar or
/// rail, or its line in the "More" list where it has none.
Future<void> openPage(WidgetTester tester, String label) async {
  Finder slot(String text) => find
      .descendant(
        of: find.byWidgetPredicate(
          (w) => w is NavigationBar || w is NavigationRail,
        ),
        matching: find.text(text),
      )
      .hitTestable();
  // a short rail has no labels, only tooltips
  Finder icon(String text) => find
      .descendant(
        of: find.byType(NavigationRail),
        matching: find.byTooltip(text),
      )
      .hitTestable();
  for (final target in [slot(label), icon(label)]) {
    if (target.evaluate().isNotEmpty) {
      await tester.tap(target.first);
      return tester.pump();
    }
  }
  final more = slot('More').evaluate().isNotEmpty ? slot('More') : icon('More');
  await tester.tap(more.first);
  await animate(tester);
  final line = find.widgetWithText(ListTile, label);
  await tester.ensureVisible(line);
  await tester.tap(line);
  await animate(tester);
}

/// Switch the shell to Search.
Future<void> openSearch(WidgetTester tester) => openPage(tester, 'Search');

/// From Settings, open the editor of the configuration group titled [title].
Future<void> openConfig(
  WidgetTester tester,
  String title, [
  int rounds = 12,
]) async {
  final row = find.widgetWithText(ListTile, title);
  // the rail scrolls too
  final list = find.descendant(
    of: find.byType(ListView).hitTestable(),
    matching: find.byType(Scrollable),
  );
  await tester.scrollUntilVisible(row, 150, scrollable: list.first);
  await tester.ensureVisible(row);
  await tester.pump();
  await tester.tap(row);
  await settle(tester, rounds);
}

/// Whether at least one widget matched by [finder] is actually shown.
///
/// The shell (and the browse screen's category tabs) keep every child mounted
/// inside an `IndexedStack`, which hides the unselected ones with an invisible
/// `Visibility` rather than unmounting them. `find.text` therefore matches
/// screens the user cannot see; these helpers assert what is on screen.
bool isVisible(Finder finder) {
  for (final element in finder.evaluate()) {
    var hidden = false;
    element.visitAncestorElements((ancestor) {
      final widget = ancestor.widget;
      if ((widget is Visibility && !widget.visible) ||
          (widget is Offstage && widget.offstage)) {
        hidden = true;
      }
      return !hidden;
    });
    if (!hidden) return true;
  }
  return false;
}

/// Expect [finder] to match something the user can actually see.
void expectVisible(Finder finder) {
  expect(finder, findsWidgets, reason: 'no match for $finder');
  expect(isVisible(finder), isTrue, reason: '$finder is mounted but hidden');
}

/// Expect [finder] to match nothing the user can see (it may stay mounted).
void expectNotVisible(Finder finder) {
  expect(isVisible(finder), isFalse, reason: '$finder is visible');
}
