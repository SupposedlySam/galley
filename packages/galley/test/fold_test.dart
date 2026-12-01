import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/capture.dart';
import 'package:galley/src/explore.dart';
import 'package:galley/src/fold.dart';
import 'package:galley/src/fonts.dart';
import 'package:galley/src/render.dart';
import 'package:galley_core/galley_core.dart';

import 'support/toy_app.dart';
import 'toy_host.dart';

// DESIGN D25: what is below the fold is a page, a frame of its own.
void main() {
  late GalleyFonts fonts;
  setUpAll(() async => fonts = await GalleyFonts.load());

  final recorder = TreeRecorder(packageRoot: packageRoot(), sourceRoots: ['test/support']);
  FrameRenderer rendererOf(Map<String, WidgetBuilder> screens) => FrameRenderer(
    host: ToyHost(screens: screens),
    recorder: recorder,
    fonts: fonts,
  );
  late final long = rendererOf({'/long': (_) => const LongScreen()});
  final frame = toyFrame('/long');

  Future<T> onFrame<T>(WidgetTester tester, Future<T> Function() body) async {
    final undo = toyAxes.apply(tester, frame.key);
    try {
      return await body();
    } finally {
      undo();
    }
  }

  ScrollPosition listOf(WidgetTester tester) =>
      tester.state<ScrollableState>(find.byType(Scrollable)).position;

  testWidgets('each page scrolls seven eighths of the view further, and measures what is left', (
    tester,
  ) async {
    final seen = <({double pixels, double below, double max, double view})>[];
    for (var page = 0; ; page++) {
      final o = await onFrame(tester, () => long.render(tester, frame, page: page));
      expect(o.errors, isEmpty, reason: 'page $page');
      final list = listOf(tester);
      seen.add((
        pixels: list.pixels,
        below: o.below!,
        max: list.maxScrollExtent,
        view: list.viewportDimension,
      ));
      await FrameRenderer.unmount(tester);
      if (o.below == 0) break;
      expect(page, lessThan(10), reason: 'a list of 31 rows ends within ten pages');
    }
    // The population: the list is 31 rows (30 items and the button) of 56 or so, longer than
    // two views, so it takes more than two pages, and fewer than its rows.
    expect(seen.length, inInclusiveRange(3, 6));
    final view = seen.first.view;
    for (final (page, s) in seen.indexed) {
      final expected = page * view * 7 / 8;
      if (page < seen.length - 1) {
        expect(s.pixels, closeTo(expected, 0.01), reason: 'page $page');
        expect(s.below, closeTo(s.max - s.pixels, 0.01), reason: 'page $page');
        expect(s.below, greaterThan(0));
      } else {
        // The last page stops at the end of the content, short of a whole step.
        expect(s.pixels, closeTo(s.max, 0.01));
        expect(s.pixels, lessThan(expected));
        expect(s.below, 0);
      }
    }
    expect(seen.first.pixels, 0);

    // One page past the end is an error naming it, never a page that repeats the last.
    final past = await onFrame(tester, () => long.render(tester, frame, page: seen.length));
    await FrameRenderer.unmount(tester);
    expect(past.errors.single, contains('page ${seen.length}: the screen has nothing more below'));
    expect(past.below, isNull, reason: 'an error frame reads nothing below');
  });

  testWidgets('a screen that fits, or has no scroll view, has 0 below, and no page', (
    tester,
  ) async {
    for (final (path, screen) in [
      ('/short', (BuildContext _) => const LongScreen(rows: 3)),
      ('/home', null),
    ]) {
      final r = rendererOf({path: ?screen});
      final f = toyFrame(path);
      final o = await onFrame(tester, () => r.render(tester, f));
      await FrameRenderer.unmount(tester);
      expect(o.errors, isEmpty, reason: path);
      expect(o.below, 0, reason: path);
      final page = await onFrame(tester, () => r.render(tester, f, page: 1));
      await FrameRenderer.unmount(tester);
      expect(page.errors.single, contains('page 1'), reason: path);
    }
  });

  testWidgets('a tap is followed on its page, and the screen after it is rendered there', (
    tester,
  ) async {
    var last = 0;
    while ((await onFrame(tester, () => long.render(tester, frame, page: last))).below! > 0) {
      await FrameRenderer.unmount(tester);
      last++;
    }
    final targets = (await onFrame(tester, () => long.render(tester, frame, page: last))).targets!;
    await FrameRenderer.unmount(tester);
    final open = targets.singleWhere((t) => t.label == 'Open');

    final lead = await onFrame(tester, () => long.follow(tester, frame, open, page: last));
    await FrameRenderer.unmount(tester);
    expect(lead, isA<ChangesHere>());
    // Positive control: on page 0 the button is not laid out, so the tap is not there.
    final off = await onFrame(tester, () => long.follow(tester, frame, open));
    await FrameRenderer.unmount(tester);
    expect(off, isA<LeadUnknown>());

    final after = await onFrame(
      tester,
      () => long.render(tester, frame, page: last, tapping: [open.id]),
    );
    expect(after.errors, isEmpty);
    expect(find.text('Opened at the foot'), findsOneWidget);
    await FrameRenderer.unmount(tester);

    // The explorer keys its change as a page, then the tap.
    final explorer = HotspotExplorer(long);
    final hotspots = await onFrame(
      tester,
      () => explorer.explore(tester, frame, [open], page: last),
    );
    final captured = (hotspots.single.leads as ChangesHere).after!;
    expect(
      frame.key.onPage(last).withValue(FrameKey.afterAxis, captured),
      HotspotExplorer.keyOf(frame.key, page: last, taps: [open.id]),
    );
  });

  testWidgets('the main scroll view is the largest in view that a tap reaches', (tester) async {
    final split = rendererOf({'/split': (_) => const SplitScreen()});
    final f = toyFrame('/split');
    final o = await onFrame(tester, () => split.render(tester, f));
    final lists = find.byType(Scrollable).evaluate().map((e) => (e as StatefulElement).state);
    final [short, tall] = [for (final s in lists) (s as ScrollableState).position];
    await FrameRenderer.unmount(tester);
    // The population: both can scroll down, and they have different amounts below.
    expect(short.maxScrollExtent, greaterThan(0));
    expect(tall.maxScrollExtent, isNot(closeTo(short.maxScrollExtent, 1)));
    expect(o.below, closeTo(tall.maxScrollExtent, 0.01));

    // Under a dialog's barrier, the list is not reached: the dialog shows nothing below.
    final shown = await onFrame(tester, () => long.render(tester, frame));
    await FrameRenderer.unmount(tester);
    final ask = shown.targets!.singleWhere((t) => t.label == 'Ask');
    final asked = await onFrame(tester, () => long.render(tester, frame, tapping: [ask.id]));
    await FrameRenderer.unmount(tester);
    expect(asked.errors, isEmpty);
    expect(shown.below, greaterThan(0), reason: 'the positive control');
    expect(asked.below, 0);
  });

  testWidgets('a page down stops at the end, before the physics would have to put it back', (
    tester,
  ) async {
    await onFrame(tester, () => long.render(tester, frame));
    final main = MainScroll.of(tester)!;
    final stops = <double>[];
    for (var i = 0; i < 8; i++) {
      main.pageDown();
      stops.add(main.position.pixels);
    }
    await FrameRenderer.unmount(tester);
    expect(stops.last, main.position.maxScrollExtent);
    expect(stops, everyElement(lessThanOrEqualTo(main.position.maxScrollExtent)));
  });

  test('under one logical pixel below is nothing below, as floating point leaves an end', () {
    expect(MainScroll.belowOf(max: 1000, pixels: 999.9999), 0);
    expect(MainScroll.belowOf(max: 1000, pixels: 999.2), 0);
    expect(MainScroll.belowOf(max: 1000, pixels: 998), 2);
    expect(MainScroll.belowOf(max: 0, pixels: 0), 0);
  });

  test('keyOf is the page, then the taps', () {
    final key = HotspotExplorer.keyOf(frame.key, page: 2, taps: ['a', 'b']);
    expect(key.page, 2);
    expect(key.taps, [HotspotExplorer.afterOf('a'), HotspotExplorer.afterOf('b')]);
    expect(HotspotExplorer.keyOf(frame.key), frame.key);
  });
}
