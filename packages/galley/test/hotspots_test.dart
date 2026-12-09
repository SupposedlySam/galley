import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley/src/capture.dart';
import 'package:galley/src/explore.dart';
import 'package:galley/src/fonts.dart';
import 'package:galley/src/hotspots.dart';
import 'package:galley/src/packer.dart' show mismatchOf;
import 'package:galley/src/render.dart';
import 'package:galley_core/galley_core.dart';

import 'support/ticker_screen.dart';
import 'support/toy_app.dart';
import 'toy_host.dart';

void main() {
  late GalleyFonts fonts;
  setUpAll(() async => fonts = await GalleyFonts.load());

  final recorder = TreeRecorder(packageRoot: packageRoot(), sourceRoots: ['test/support']);
  ToyHost tapHost() => ToyHost(screens: {'/taps': (_) => const TapScreen()});
  FrameRenderer rendererOf(ToyHost host) =>
      FrameRenderer(host: host, recorder: recorder, fonts: fonts);

  /// Runs [body] with [frame]'s axes applied, as the packer does.
  Future<T> onFrame<T>(WidgetTester tester, GalleyFrame frame, Future<T> Function() body) async {
    final undo = toyAxes.apply(tester, frame.key);
    try {
      return await body();
    } finally {
      undo();
    }
  }

  group('HotspotFinder', () {
    testWidgets('finds each enabled button, where it is drawn, and not the disabled one', (
      tester,
    ) async {
      final frame = toyFrame('/taps');
      final o = await onFrame(tester, frame, () => rendererOf(tapHost()).render(tester, frame));

      expect(o.errors, isEmpty);
      // The population: four enabled buttons, in the order they are laid out. The disabled one
      // offers no tap, and the text inside each button is merged into it, not a target apart.
      expect([for (final t in o.targets!) t.label], ['Next', 'Count 0', 'Idle', 'Throw']);
      for (final t in o.targets!) {
        final drawn = tester.getRect(
          find.ancestor(of: find.text(t.label!), matching: find.byType(ElevatedButton)),
        );
        // Logical pixels, like the frame's tree: the view's own pixel ratio is left out.
        expect(
          [t.rect.left, t.rect.top, t.rect.width, t.rect.height],
          [
            closeTo(drawn.left, 0.01),
            closeTo(drawn.top, 0.01),
            closeTo(drawn.width, 0.01),
            closeTo(drawn.height, 0.01),
          ],
          reason: t.label,
        );
      }
      // Named by the button's own place in the app's source, and distinct.
      final ids = [for (final t in o.targets!) t.id];
      expect(ids.toSet(), hasLength(4));
      for (final id in ids) {
        expect(id, matches(RegExp(r'^test/support/toy_app\.dart:\d+:\d+#0$')));
      }
    });

    testWidgets('a row is one target with its switch, and rows out of view are none', (
      tester,
    ) async {
      final frame = toyFrame('/rows');
      final host = ToyHost(screens: {'/rows': (_) => const RowsScreen()});
      final o = await onFrame(tester, frame, () => rendererOf(host).render(tester, frame));

      final view = tester.getRect(find.byType(ListView));
      // The rows that are drawn, by the framework's own layout: at least one is laid out out of
      // view, in the cache extent, or this test would not test that.
      final rows = [
        for (var i = 0; i < 40; i++)
          if (find.text('Row $i', skipOffstage: false).evaluate().isNotEmpty) i,
      ];
      final drawn = [
        for (final i in rows)
          if (tester.getRect(find.text('Row $i', skipOffstage: false)).overlaps(view)) i,
      ];
      expect(rows.length, greaterThan(drawn.length));
      expect(drawn.length, greaterThan(3));
      // The population: exactly one target per row in view, labelled by the row. The switch
      // is merged into its row, so it is not a second target; a row out of view is none.
      final labels = [for (final t in o.targets!) t.label];
      expect(labels, [for (final i in drawn) 'Row $i']);
    });

    testWidgets('the same ids on another device and text scale, where the rects differ', (
      tester,
    ) async {
      Future<List<TapTarget>> on(GalleyFrame frame) async {
        final o = await onFrame(tester, frame, () => rendererOf(tapHost()).render(tester, frame));
        await FrameRenderer.unmount(tester);
        return o.targets!;
      }

      final phone = await on(toyFrame('/taps'));
      final big = await on(toyFrame('/taps', device: 'small-phone', scale: '2.0'));
      expect([for (final t in big) t.id], [for (final t in phone) t.id]);
      expect(big.first.rect.width, isNot(closeTo(phone.first.rect.width, 0.5)));
    });

    testWidgets('an erring render explores nothing: targets are null, not empty', (tester) async {
      final frame = toyFrame('/redirect');
      final o = await onFrame(tester, frame, () => rendererOf(tapHost()).render(tester, frame));
      expect(o.errors, isNotEmpty);
      expect(o.targets, isNull);
    });
  });

  group('FrameRenderer.follow', () {
    testWidgets('each button leads where its tap goes', (tester) async {
      final frame = toyFrame('/taps');
      final renderer = rendererOf(tapHost());
      final targets = (await onFrame(tester, frame, () => renderer.render(tester, frame))).targets!;
      await FrameRenderer.unmount(tester);

      final leads = <String, Lead>{};
      for (final t in targets) {
        leads[t.label!] = await onFrame(tester, frame, () => renderer.follow(tester, frame, t));
        await FrameRenderer.unmount(tester);
      }

      expect((leads['Next']! as LeadsTo).uri, Uri.parse('/home'));
      expect(leads['Count 0'], isA<ChangesHere>());
      expect(leads['Idle'], isA<StaysHere>());
      expect((leads['Throw']! as LeadUnknown).reason, contains('tapping it threw'));
      expect((leads['Throw']! as LeadUnknown).reason, contains('boom'));
    });

    // The widgets after it are the same: only its pixels say the screen changed (DESIGN D29).
    testWidgets('a tap that changes only a colour changes the screen', (tester) async {
      final frame = toyFrame('/shade');
      final renderer = rendererOf(ToyHost(screens: {'/shade': (_) => const ShadeScreen()}));
      final targets = (await onFrame(tester, frame, () => renderer.render(tester, frame))).targets!;
      await FrameRenderer.unmount(tester);
      expect([for (final t in targets) t.label], ['Shade']);
      final lead = await onFrame(
        tester,
        frame,
        () => renderer.follow(tester, frame, targets.single),
      );
      await FrameRenderer.unmount(tester);
      expect(lead, isA<ChangesHere>());
    });

    // Observed on the adopting app: a "Join" whose handler awaited a flow that then threw.
    // flutter_test's zone took the error, found its own error handler swapped for the follow's,
    // and failed the test on an assertion, while the round recorded nothing (DESIGN D31).
    testWidgets('a tap whose handler throws after an await is an unknown saying what threw', (
      tester,
    ) async {
      final frame = toyFrame('/await');
      final renderer = rendererOf(ToyHost(screens: {'/await': (_) => const AwaitScreen()}));
      final targets = (await onFrame(tester, frame, () => renderer.render(tester, frame))).targets!;
      await FrameRenderer.unmount(tester);
      expect([for (final t in targets) t.label], ['Join', 'Wait']);

      final leads = <String, Lead>{};
      for (final t in targets) {
        leads[t.label!] = await onFrame(tester, frame, () => renderer.follow(tester, frame, t));
        await FrameRenderer.unmount(tester);
      }
      final join = leads['Join']! as LeadUnknown;
      expect(join.reason, contains('tapping it threw'));
      expect(join.reason, contains('the join flow failed'));
      // The control: a handler that awaits and does nothing is followed as before.
      expect(leads['Wait'], isA<StaysHere>());
    });

    testWidgets('a screen after a tap whose handler throws after an await is an error', (
      tester,
    ) async {
      final frame = toyFrame('/await');
      final renderer = rendererOf(ToyHost(screens: {'/await': (_) => const AwaitScreen()}));
      final targets = (await onFrame(tester, frame, () => renderer.render(tester, frame))).targets!;
      await FrameRenderer.unmount(tester);

      Future<List<String>> after(String label) async {
        final id = targets.firstWhere((t) => t.label == label).id;
        final o = await onFrame(tester, frame, () => renderer.render(tester, frame, tapping: [id]));
        await FrameRenderer.unmount(tester);
        return o.errors;
      }

      expect(await after('Join'), [contains('the join flow failed')]);
      expect(await after('Wait'), isEmpty);
    });

    testWidgets('what a handler throws once its follow is over is a stray, taken once', (
      tester,
    ) async {
      final frame = toyFrame('/later');
      final renderer = rendererOf(ToyHost(screens: {'/later': (_) => const LateThrowScreen()}));
      final targets = (await onFrame(tester, frame, () => renderer.render(tester, frame))).targets!;
      await FrameRenderer.unmount(tester);

      final lead = await onFrame(
        tester,
        frame,
        () => renderer.follow(tester, frame, targets.single),
      );
      await FrameRenderer.unmount(tester);
      // Over before the handler threw: it saw nothing.
      expect(lead, isA<StaysHere>());
      expect(renderer.takeStrays(), isEmpty);

      // Time moves on in a later render, and the handler's timer fires.
      final later = await onFrame(tester, frame, () async {
        final o = await renderer.render(tester, frame);
        await tester.pump(const Duration(minutes: 2));
        return o;
      });
      await FrameRenderer.unmount(tester);
      // Not the later render's error, which did not cause it.
      expect(later.errors, isEmpty);
      expect(renderer.takeStrays(), [
        allOf(startsWith('thrown by the app after'), contains('the late flow failed')),
      ]);
      expect(renderer.takeStrays(), isEmpty);
    });

    // Observed on an adopting app: a card merging its text and a button into one node was
    // tapped in the card's middle, above the button, and every such button read "stays here".
    testWidgets('a button merged into a card is tapped, and shown, where the button is', (
      tester,
    ) async {
      final frame = toyFrame('/card');
      final renderer = rendererOf(ToyHost(screens: {'/card': (_) => const MergedCardScreen()}));
      final o = await onFrame(tester, frame, () => renderer.render(tester, frame));

      // The population: one target, the card's node, with the card's merged label.
      expect([for (final t in o.targets!) t.label], ['My code\nShow it']);
      final target = o.targets!.single;
      // The button as drawn, which carries the tap: inside the padding that makes up its
      // 48-pixel tap target.
      final button = tester.getRect(
        find.descendant(of: find.byType(OutlinedButton), matching: find.byType(InkWell)),
      );
      final card = tester.getRect(find.byType(MergeSemantics));
      // The precondition: the card's middle is not on the button.
      expect(button.contains(card.center), isFalse);
      expect(
        [target.rect.left, target.rect.top, target.rect.width, target.rect.height],
        [
          closeTo(button.left, 0.01),
          closeTo(button.top, 0.01),
          closeTo(button.width, 0.01),
          closeTo(button.height, 0.01),
        ],
      );
      await FrameRenderer.unmount(tester);

      final lead = await onFrame(tester, frame, () => renderer.follow(tester, frame, target));
      expect((lead as LeadsTo).uri, Uri.parse('/home'));
    });

    testWidgets('a merged card whose button is out of view is still a target, the card', (
      tester,
    ) async {
      final frame = toyFrame('/card');
      final host = ToyHost(screens: {'/card': (_) => const MergedCardScreen(gap: 5000)});
      final o = await onFrame(tester, frame, () => rendererOf(host).render(tester, frame));

      // The precondition: the button is laid out, and not in the view.
      final view = tester.getRect(find.byType(SingleChildScrollView));
      expect(
        tester.getRect(find.byType(OutlinedButton, skipOffstage: false)).overlaps(view),
        isFalse,
      );
      // Still one target, at the card's part in view: not left out, which would read as a
      // card with nothing to tap.
      expect([for (final t in o.targets!) t.label], ['My code\nShow it']);
      final rect = o.targets!.single.rect;
      expect(rect.height, greaterThan(100));
    });

    // Observed on an adopting app: a row at the foot of the view opened a part below it, out of
    // view, and the tap read "stays here" because no pixel in view changed.
    testWidgets('a tap that changes only what is out of view changes here', (tester) async {
      final frame = toyFrame('/reveal');
      final renderer = rendererOf(ToyHost(screens: {'/reveal': (_) => const RevealBelowScreen()}));
      final target = (await onFrame(
        tester,
        frame,
        () => renderer.render(tester, frame),
      )).targets!.single;
      expect(target.label, 'More');
      await FrameRenderer.unmount(tester);

      final lead = await onFrame(tester, frame, () async {
        final lead = await renderer.follow(tester, frame, target);
        // The precondition: the part it opened is laid out, and not in view.
        final view = tester.getRect(find.byType(ListView));
        final opened = tester.getRect(find.text('The part below', skipOffstage: false));
        expect(opened.overlaps(view), isFalse);
        return lead;
      });
      expect(lead, isA<ChangesHere>());
    });

    testWidgets('a target not there when the frame opens again is unknown, saying so', (
      tester,
    ) async {
      final frame = toyFrame('/taps');
      final lead = await onFrame(
        tester,
        frame,
        () => rendererOf(
          tapHost(),
        ).follow(tester, frame, const TapTarget(id: 'nowhere#0', rect: LogicalRect(0, 0, 10, 10))),
      );
      expect((lead as LeadUnknown).reason, contains('not there when the frame opened again'));
    });
  });

  // Observed on the first adopting app: every tap on a screen after a tap was left unknown,
  // so a flow ended one tap deep, and "Don't skip" in a "Skip this week" dialog said Galley did
  // not know what it did.
  group('FrameRenderer.follow, on the screen after a tap', () {
    ToyHost askingHost() => ToyHost(screens: {'/asking': (_) => const AskingScreen()});

    testWidgets('each of its taps leads where it goes, and one back to the screen before', (
      tester,
    ) async {
      final frame = toyFrame('/asking');
      final renderer = rendererOf(askingHost());
      final skip = (await onFrame(
        tester,
        frame,
        () => renderer.render(tester, frame),
      )).targets!.single;
      await FrameRenderer.unmount(tester);
      final targets = (await onFrame(
        tester,
        frame,
        () => renderer.render(tester, frame, tapping: [skip.id]),
      )).targets!;
      await FrameRenderer.unmount(tester);
      // The population: the barrier, the dialog's four, and not the button under the barrier.
      expect([for (final t in targets) t.label], ['Dismiss', "Don't skip", 'Skip', 'Help', 'Wait']);
      // The barrier is as large as the screen, and its middle is on the dialog: it is tapped
      // where nothing covers it, and the dialog's buttons at their middles.
      final barrier = targets.first;
      expect(barrier.at, isNotNull);
      final (r, p) = (barrier.rect, barrier.tapPoint);
      expect(p.dx >= r.left && p.dx < r.left + r.width, isTrue);
      expect(p.dy >= r.top && p.dy < r.top + r.height, isTrue);
      expect([for (final t in targets.skip(1)) t.at], everyElement(isNull));

      final leads = <String, Lead>{};
      for (final t in targets) {
        leads[t.label!] = await onFrame(
          tester,
          frame,
          () => renderer.follow(tester, frame, t, after: [skip.id]),
        );
        await FrameRenderer.unmount(tester);
      }
      expect(leads['Dismiss'], isA<GoesBack>(), reason: 'a tap outside the dialog closes it');
      expect(leads["Don't skip"], isA<GoesBack>());
      expect(leads['Skip'], isA<ChangesHere>(), reason: 'a third state, not the one before');
      expect((leads['Skip']! as ChangesHere).after, isNull);
      expect((leads['Help']! as LeadsTo).uri, Uri.parse('/home'));
      expect(leads['Wait'], isA<StaysHere>());
    });

    testWidgets('three taps deep, a tap goes back to the screen one tap back, not the first', (
      tester,
    ) async {
      final frame = toyFrame('/asking');
      final renderer = rendererOf(askingHost());
      Future<List<TapTarget>> targetsAfter(List<String> taps) async {
        final targets = (await onFrame(
          tester,
          frame,
          () => renderer.render(tester, frame, tapping: taps),
        )).targets!;
        await FrameRenderer.unmount(tester);
        return targets;
      }

      final ask = (await targetsAfter([])).single;
      final skip = (await targetsAfter([ask.id])).firstWhere((t) => t.label == 'Skip');
      // Skipped, and asked again: the dialog, now over "Skipped".
      final chain = [ask.id, skip.id, ask.id];
      final asked = await targetsAfter(chain);
      expect([for (final t in asked) t.label], ['Dismiss', "Don't skip", 'Skip', 'Help', 'Wait']);
      final leads = <String, Lead>{};
      for (final t in asked) {
        leads[t.label!] = await onFrame(
          tester,
          frame,
          () => renderer.follow(tester, frame, t, after: chain),
        );
        await FrameRenderer.unmount(tester);
      }
      // Back to "Skipped", the screen before the last tap. Read against the screen before the
      // first, it would be a change.
      expect(leads["Don't skip"], isA<GoesBack>());
      expect(leads['Dismiss'], isA<GoesBack>());
      // Skipping again, once skipped, closes the dialog on the same "Skipped": back too.
      expect(leads['Skip'], isA<GoesBack>());
      expect((leads['Help']! as LeadsTo).uri, Uri.parse('/home'));
      expect(leads['Wait'], isA<StaysHere>());
    });

    testWidgets('a tap on a screen as the app opens it never goes back: there is no tap before', (
      tester,
    ) async {
      final frame = toyFrame('/taps');
      final renderer = rendererOf(tapHost());
      final targets = (await onFrame(tester, frame, () => renderer.render(tester, frame))).targets!;
      await FrameRenderer.unmount(tester);
      final idle = targets.firstWhere((t) => t.label == 'Idle');
      expect(
        await onFrame(tester, frame, () => renderer.follow(tester, frame, idle)),
        isA<StaysHere>(),
      );
      await FrameRenderer.unmount(tester);
    });

    testWidgets('the tap before not there is unknown, saying so', (tester) async {
      final frame = toyFrame('/asking');
      final renderer = rendererOf(askingHost());
      final skip = (await onFrame(
        tester,
        frame,
        () => renderer.render(tester, frame),
      )).targets!.single;
      await FrameRenderer.unmount(tester);
      final lead = await onFrame(
        tester,
        frame,
        () => renderer.follow(tester, frame, skip, after: ['lib/nowhere.dart:1:1#0']),
      );
      expect((lead as LeadUnknown).reason, contains('lib/nowhere.dart:1:1#0'));
      await FrameRenderer.unmount(tester);
    });
  });

  group('FrameRenderer.render, after a tap (DESIGN D23)', () {
    testWidgets('captures the screen as the tap changed it, at the frame\'s own uri', (
      tester,
    ) async {
      final frame = toyFrame('/taps');
      final renderer = rendererOf(tapHost());
      final before = await onFrame(tester, frame, () => renderer.render(tester, frame));
      await FrameRenderer.unmount(tester);
      final count = before.targets!.firstWhere((t) => t.label == 'Count 0');

      final after = await onFrame(
        tester,
        frame,
        () => renderer.render(tester, frame, tapping: [count.id]),
      );
      expect(after.errors, isEmpty);
      expect((after.landing as LandedAt).uri, Uri.parse('/taps'));
      // The population after the tap: the same four, the one tapped now saying so.
      expect([for (final t in after.targets!) t.label], ['Next', 'Count 1', 'Idle', 'Throw']);
      expect(after.pixels!.digest, isNot(before.pixels!.digest));
      await FrameRenderer.unmount(tester);
    });

    testWidgets('captures it settled: an animation the tap starts has run', (tester) async {
      final frame = toyFrame('/opening');
      final renderer = rendererOf(ToyHost(screens: {'/opening': (_) => const OpeningScreen()}));
      final before = await onFrame(tester, frame, () => renderer.render(tester, frame));
      await FrameRenderer.unmount(tester);
      final open = before.targets!.single;

      final after = await onFrame(
        tester,
        frame,
        () => renderer.render(tester, frame, tapping: [open.id]),
      );
      expect(after.errors, isEmpty);
      expect(after.frozen, isFalse);
      final panel = after.tree!.nodes.singleWhere((n) => n.type == 'OpenedPanel');
      expect(panel.rect.height, 200, reason: 'opened all the way, not caught mid-animation');
      expect(after.pixels!.digest, isNot(before.pixels!.digest), reason: 'and drawn');
      await FrameRenderer.unmount(tester);
    });

    testWidgets('a tap that is not there, or throws, is an error saying so', (tester) async {
      final frame = toyFrame('/taps');
      final renderer = rendererOf(tapHost());
      final before = await onFrame(tester, frame, () => renderer.render(tester, frame));
      await FrameRenderer.unmount(tester);
      final thrower = before.targets!.firstWhere((t) => t.label == 'Throw');

      final missing = await onFrame(
        tester,
        frame,
        () => renderer.render(tester, frame, tapping: ['lib/nowhere.dart:1:1#0']),
      );
      expect(missing.errors.single, contains('lib/nowhere.dart:1:1#0'));
      expect(missing.errors.single, contains('was not there'));
      expect(missing.targets, isNull, reason: 'an erring render explores nothing');
      await FrameRenderer.unmount(tester);

      final threw = await onFrame(
        tester,
        frame,
        () => renderer.render(tester, frame, tapping: [thrower.id]),
      );
      expect(threw.errors, isNotEmpty);
      expect(threw.errors.join(), contains('boom'));
      await FrameRenderer.unmount(tester);
    });
  });

  group('FrameRenderer.unmount', () {
    testWidgets('returns what taking the app down threw, and nothing for an app that goes '
        'quietly', (tester) async {
      final renderer = rendererOf(ToyHost(screens: {'/leaving': (_) => const ThrowsOnLeaving()}));
      final quiet = toyFrame('/taps');
      await onFrame(tester, quiet, () => renderer.render(tester, quiet));
      expect(await FrameRenderer.unmount(tester), isEmpty);

      final leaving = toyFrame('/leaving');
      final rendered = await onFrame(tester, leaving, () => renderer.render(tester, leaving));
      expect(rendered.errors, isEmpty, reason: 'it renders; it throws only as it goes');
      final down = await FrameRenderer.unmount(tester);
      expect(down.single, contains('gone on leaving'));
      // Taken down all the same: the next render starts from nothing.
      expect(find.byType(ThrowsOnLeaving), findsNothing);
    });
  });

  group('FrameRenderer.unmount, pumping teardown time', () {
    testWidgets('lets a teardown that ends within the bound end, and no later', (tester) async {
      final ended = <String>[];
      final renderer = rendererOf(
        ToyHost(
          bare: MaterialApp(home: TeardownTimers(onEnded: ended.add)),
        ),
      );
      final frame = toyFrame('/x');
      await onFrame(tester, frame, () => renderer.render(tester, frame));
      expect(ended, isEmpty);
      await FrameRenderer.unmount(tester);
      expect(ended, ['next tick', 'within the bound']);
      // Not unbounded: a timer past the bound is left pending, so a leak still fails.
      await tester.pump(const Duration(seconds: 1));
      expect(ended, ['next tick', 'within the bound', 'past the bound']);
    });

    testWidgets('does not change what the next render of a ticking frame captures', (tester) async {
      final host = ToyHost(bare: const MaterialApp(home: TickerScreen(TimerEnding.inDispose)));
      final renderer = rendererOf(host);
      final frame = toyFrame('/x');
      final first = await onFrame(tester, frame, () => renderer.render(tester, frame));
      expect(await FrameRenderer.unmount(tester), isEmpty);
      final second = await onFrame(tester, frame, () => renderer.render(tester, frame));
      await FrameRenderer.unmount(tester);
      expect(second.pixels!.digest, first.pixels!.digest);
      expect(mismatchOf(first, second, 1.0), isNull);
    });
  });

  group('HotspotExplorer', () {
    testWidgets('a tap to a screen that throws as it goes is unknown, saying where it went', (
      tester,
    ) async {
      final renderer = rendererOf(
        ToyHost(
          screens: {'/door': (_) => const DoorScreen(), '/leaving': (_) => const ThrowsOnLeaving()},
        ),
      );
      final frame = toyFrame('/door');
      final hotspots = await onFrame(tester, frame, () async {
        final targets = (await renderer.render(tester, frame)).targets!;
        expect(await FrameRenderer.unmount(tester), isEmpty);
        return HotspotExplorer(renderer).explore(tester, frame, targets);
      });
      final reason = (hotspots.single.leads as LeadUnknown).reason;
      expect(reason, startsWith('it went to /leaving, and taking the app down after threw: '));
      expect(reason, contains('gone on leaving'));
    });

    testWidgets('a tap is followed once per screen, and again on another platform', (tester) async {
      final host = tapHost();
      final renderer = rendererOf(host);
      final explorer = HotspotExplorer(renderer);

      Future<List<Hotspot>> explore(GalleyFrame frame) => onFrame(tester, frame, () async {
        final targets = (await renderer.render(tester, frame)).targets!;
        await FrameRenderer.unmount(tester);
        return explorer.explore(tester, frame, targets);
      });

      final phone = await explore(toyFrame('/taps'));
      final afterPhone = host.mounts;
      final tablet = await explore(toyFrame('/taps', device: 'small-phone', scale: '2.0'));
      // One mount for the render, none for the taps: they were followed on the phone.
      expect(host.mounts - afterPhone, 1);
      expect([for (final h in tablet) '${h.leads}'], [for (final h in phone) '${h.leads}']);
      // The rect is the tablet's own, not the phone's.
      expect(tablet.first.rect.width, isNot(closeTo(phone.first.rect.width, 0.5)));

      final afterTablet = host.mounts;
      await explore(toyFrame('/taps', platform: 'iOS'));
      // The render, and each of the four taps again.
      expect(host.mounts - afterTablet, 5);
    });

    testWidgets('on a page, a tap is followed again on a view of another size, whose page shows '
        'other rows under the same ids', (tester) async {
      final host = ToyHost(screens: {'/doors': (_) => const DoorRowsScreen()});
      final renderer = rendererOf(host);
      final explorer = HotspotExplorer(renderer);

      Future<List<Hotspot>> explore(GalleyFrame frame) => onFrame(tester, frame, () async {
        final targets = (await renderer.render(tester, frame, page: 1)).targets!;
        await FrameRenderer.unmount(tester);
        return explorer.explore(tester, frame, targets, page: 1);
      });

      final phone = await explore(toyFrame('/doors'));
      final afterPhone = host.mounts;
      final small = await explore(toyFrame('/doors', device: 'small-phone', scale: '2.0'));
      // The premise: one id is another row on each view, so a lead kept by id would be wrong.
      final phoneRows = {for (final h in phone) h.id: h.label};
      expect([
        for (final h in small)
          if (phoneRows.containsKey(h.id) && phoneRows[h.id] != h.label) h,
      ], isNotEmpty);
      // Every row on both views goes to its own uri, the small one's followed on it.
      for (final h in [...phone, ...small]) {
        final row = h.label!.replaceFirst('Row ', '');
        expect('${h.leads}', '${LeadsTo(Uri.parse('/row/$row'))}', reason: '${h.label}');
      }
      expect(host.mounts - afterPhone, 1 + small.length);
    });

    testWidgets('a change in place names the frame it is captured in, unless the host turned '
        'that off', (tester) async {
      final frame = toyFrame('/taps');
      Future<List<Hotspot>> explore({required bool after}) => onFrame(tester, frame, () async {
        final renderer = rendererOf(tapHost());
        final targets = (await renderer.render(tester, frame)).targets!;
        await FrameRenderer.unmount(tester);
        return HotspotExplorer(renderer, depth: after ? 1 : 0).explore(tester, frame, targets);
      });
      final on = await explore(after: true);
      final count = on.firstWhere((h) => h.label == 'Count 0');
      expect((count.leads as ChangesHere).after, HotspotExplorer.afterOf(count.id));
      // Only a change in place: the others lead as they did.
      expect(
        [for (final h in on) h.leads.runtimeType],
        [LeadsTo, ChangesHere, StaysHere, LeadUnknown],
      );
      final off = await explore(after: false);
      expect((off.firstWhere((h) => h.label == 'Count 0').leads as ChangesHere).after, isNull);
    });

    group('per scenario', () {
      /// The hotspots of the shell screen in scenario [name], explored under [host].
      Future<Map<String, Lead>> shellLeads(
        WidgetTester tester,
        PerScenarioHost host,
        String name,
      ) async {
        final frame = shellFrame(name);
        final renderer = rendererOf(host);
        final hotspots = await onFrame(tester, frame, () async {
          final targets = (await renderer.render(tester, frame)).targets!;
          await FrameRenderer.unmount(tester);
          return HotspotExplorer(
            renderer,
            depth: host.afterTapDepth,
            depthFor: host.afterTapDepthFor,
          ).explore(tester, frame, targets);
        });
        return {for (final h in hotspots) h.label!.split(' ').first: h.leads};
      }

      testWidgets('a scenario at depth 0 captures none while another still does, and its taps '
          'are still recorded, saying they were not captured', (tester) async {
        final host = PerScenarioHost(depths: {'shell': 0});
        final shell = await shellLeads(tester, host, 'shell');
        final plain = await shellLeads(tester, host, 'plain');
        // The population: every tap of the other scenario is captured where it changes in place.
        expect((plain['Header'] as ChangesHere).after, isNotNull);
        expect((plain['Feature'] as ChangesHere).after, isNotNull);
        expect(plain['Tab'], isA<LeadsTo>());
        // None of this one's, though each is followed and still says what it did.
        expect(shell.keys, plain.keys, reason: 'no hotspot dropped');
        expect(shell['Header'], isA<ChangesHere>());
        expect((shell['Header'] as ChangesHere).after, isNull);
        expect((shell['Feature'] as ChangesHere).after, isNull);
        expect(shell['Tab'], isA<LeadsTo>(), reason: 'followed, not unknown or stays here');
      });

      testWidgets('a scenario with its own depth wins over a host that captures none', (
        tester,
      ) async {
        final host = PerScenarioHost(hostDepth: 0, depths: {'shell': 1});
        final shell = await shellLeads(tester, host, 'shell');
        final plain = await shellLeads(tester, host, 'plain');
        expect((shell['Feature'] as ChangesHere).after, isNotNull);
        expect((plain['Feature'] as ChangesHere).after, isNull);
      });

      testWidgets('a scope captures the taps inside it only, and the rest are followed', (
        tester,
      ) async {
        final host = PerScenarioHost(scopes: {'shell': ShellScreen.feature});
        final shell = await shellLeads(tester, host, 'shell');
        final plain = await shellLeads(tester, host, 'plain');
        expect((shell['Feature'] as ChangesHere).after, isNotNull, reason: 'inside the scope');
        expect(
          (shell['Header'] as ChangesHere).after,
          isNull,
          reason: 'outside it: changes the screen, not captured',
        );
        expect(shell['Tab'], isA<LeadsTo>(), reason: 'outside, and still followed');
        // Another scenario has no scope: all of them are captured.
        expect((plain['Header'] as ChangesHere).after, isNotNull);
        expect((plain['Feature'] as ChangesHere).after, isNotNull);
      });

      testWidgets('a scope whose key is nowhere in the frame captures none of its taps', (
        tester,
      ) async {
        final host = PerScenarioHost(scopes: {'shell': const ValueKey('misspelt')});
        final shell = await shellLeads(tester, host, 'shell');
        expect((shell['Feature'] as ChangesHere).after, isNull);
        expect((shell['Header'] as ChangesHere).after, isNull);
      });

      testWidgets('a negative depth for a scenario is an error', (tester) async {
        final host = PerScenarioHost(depths: {'shell': -1});
        await expectLater(shellLeads(tester, host, 'shell'), throwsArgumentError);
      });
    });

    testWidgets('the taps of a screen after a tap are followed from there, once per screen, and '
        'at the default depth none is captured again', (tester) async {
      final host = ToyHost(screens: {'/asking': (_) => const AskingScreen()});
      final renderer = rendererOf(host);
      final explorer = HotspotExplorer(renderer);
      final frame = toyFrame('/asking');
      final skip = (await onFrame(
        tester,
        frame,
        () => renderer.render(tester, frame),
      )).targets!.single;
      await FrameRenderer.unmount(tester);

      Future<List<Hotspot>> exploreAfter(GalleyFrame frame) => onFrame(tester, frame, () async {
        final targets = (await renderer.render(tester, frame, tapping: [skip.id])).targets!;
        await FrameRenderer.unmount(tester);
        return explorer.explore(tester, frame, targets, after: [skip.id]);
      });

      final phone = await exploreAfter(frame);
      expect(
        [for (final h in phone) h.leads.runtimeType],
        [GoesBack, GoesBack, ChangesHere, LeadsTo, StaysHere],
      );
      // A change in place there is said, and not named as captured: past the default depth.
      expect((phone[2].leads as ChangesHere).after, isNull);

      // Another device of the screen: the render only, the taps were followed on the phone.
      final before = host.mounts;
      await exploreAfter(toyFrame('/asking', device: 'small-phone', scale: '2.0'));
      expect(host.mounts - before, 1);

      // The screen as the app opens it is another screen to the explorer: its tap is followed
      // there, and leads to the screen after it, captured.
      final opened = await onFrame(tester, frame, () async {
        final targets = (await renderer.render(tester, frame)).targets!;
        await FrameRenderer.unmount(tester);
        return explorer.explore(tester, frame, targets);
      });
      expect((opened.single.leads as ChangesHere).after, HotspotExplorer.afterOf(skip.id));
    });

    testWidgets('a change in place is captured up to the host\'s depth, each value the chain of '
        'its taps, and said past it', (tester) async {
      final frame = toyFrame('/asking');
      Future<(List<Hotspot>, List<Hotspot>)> exploreAt(int depth) async {
        final renderer = rendererOf(ToyHost(screens: {'/asking': (_) => const AskingScreen()}));
        final explorer = HotspotExplorer(renderer, depth: depth);
        Future<List<Hotspot>> at(List<String> taps) => onFrame(tester, frame, () async {
          final targets = (await renderer.render(tester, frame, tapping: taps)).targets!;
          await FrameRenderer.unmount(tester);
          return explorer.explore(tester, frame, targets, after: taps);
        });
        final opened = await at([]);
        return (opened, await at([opened.single.id]));
      }

      Lead skipOf(List<Hotspot> dialog) => dialog.firstWhere((h) => h.label == 'Skip').leads;
      final ask = HotspotExplorer.afterOf;

      final (opened2, dialog2) = await exploreAt(2);
      final askId = opened2.single.id;
      final skipId = dialog2.firstWhere((h) => h.label == 'Skip').id;
      expect((opened2.single.leads as ChangesHere).after, ask(askId));
      expect(
        (skipOf(dialog2) as ChangesHere).after,
        '${ask(askId)}.${ask(skipId)}',
        reason: 'the chain: the frame after asking, then skipping',
      );
      expect(
        frame.key.afterTap(ask(askId)).afterTap(ask(skipId))[FrameKey.afterAxis],
        (skipOf(dialog2) as ChangesHere).after,
      );
      // Only the changes in place: the others lead as they did.
      expect(
        [for (final h in dialog2) h.leads.runtimeType],
        [GoesBack, GoesBack, ChangesHere, LeadsTo, StaysHere],
      );

      final (opened1, dialog1) = await exploreAt(1);
      expect((opened1.single.leads as ChangesHere).after, ask(askId));
      expect((skipOf(dialog1) as ChangesHere).after, isNull, reason: 'past the depth: said');

      final (opened0, _) = await exploreAt(0);
      expect((opened0.single.leads as ChangesHere).after, isNull, reason: 'none captured');

      expect(() => HotspotExplorer(rendererOf(tapHost()), depth: -1), throwsArgumentError);
    });

    test('a tap\'s after value is its id\'s, the same every round, and a key can hold it', () {
      const ids = [
        'lib/a.dart:1:2#0',
        'lib/a.dart:1:2#1',
        'packages/ui/lib/b.dart:30:4[<\'k\'>]#0',
      ];
      final values = [for (final id in ids) HotspotExplorer.afterOf(id)];
      expect(values.toSet(), hasLength(3));
      expect(values, everyElement(matches(RegExp(r'^[0-9a-f]{16}$'))));
      expect(values.every(FrameKey.isValidId), isTrue);
      expect(HotspotExplorer.afterOf(ids.first), values.first);
      // Pinned: a value that changed between releases would retire every mark on an after-state.
      expect(values.first, '4a6f8c26b4964616');
    });

    testWidgets('targets past the limit are recorded as not explored, never left out', (
      tester,
    ) async {
      final host = tapHost();
      final renderer = rendererOf(host);
      final frame = toyFrame('/taps');
      final hotspots = await onFrame(tester, frame, () async {
        final targets = (await renderer.render(tester, frame)).targets!;
        await FrameRenderer.unmount(tester);
        return HotspotExplorer(renderer, limit: 2).explore(tester, frame, targets);
      });
      expect(hotspots, hasLength(4));
      expect(hotspots[0].leads, isA<LeadsTo>());
      expect(hotspots[1].leads, isA<ChangesHere>());
      for (final h in hotspots.skip(2)) {
        expect((h.leads as LeadUnknown).reason, contains('first 2'));
      }
    });
  });

  // Observed on the first adopting app: its recipe review screen shows a draft the editor built
  // in memory, so mounted at its uri it showed an empty state, and the tap that reaches it led
  // to that empty frame.
  group('a screen only a tap opens (DESIGN D26)', () {
    final draft = toyFrame('/draft');
    ToyHost draftHost() => ToyHost(
      screens: {'/draft': (_) => const DraftScreen(), '/review': (_) => const ReviewScreen()},
    );
    bool review(Uri uri) => uri.path == '/review';

    Future<List<TapTarget>> targetsAfter(
      WidgetTester tester,
      FrameRenderer renderer,
      List<String> taps, {
      Uri? landsAt,
    }) async {
      final o = await onFrame(
        tester,
        draft,
        () => renderer.render(tester, draft, tapping: taps, landsAt: landsAt),
      );
      await FrameRenderer.unmount(tester);
      expect(o.errors, isEmpty);
      return o.targets!;
    }

    testWidgets('a tap to it names the frame it is captured in, within the depth, only for the '
        'screens the host names', (tester) async {
      Future<Map<String, Lead>> explore({int depth = 1, bool Function(Uri)? only}) =>
          onFrame(tester, draft, () async {
            final renderer = rendererOf(draftHost());
            final targets = (await renderer.render(tester, draft)).targets!;
            await FrameRenderer.unmount(tester);
            final explorer = only == null
                ? HotspotExplorer(renderer, depth: depth)
                : HotspotExplorer(renderer, depth: depth, opensByTapOnly: only);
            return {
              for (final h in await explorer.explore(tester, draft, targets)) h.label!: h.leads,
            };
          });

      final named = await explore(only: review);
      final ids = {
        for (final t in await targetsAfter(tester, rendererOf(draftHost()), [])) t.label!: t.id,
      };
      expect(named.keys, ['Strong', 'Review']);
      final toReview = named['Review']! as LeadsTo;
      expect(toReview.uri, Uri.parse('/review'));
      expect(toReview.after, HotspotExplorer.afterOf(ids['Review']!));
      expect((named['Strong']! as ChangesHere).after, HotspotExplorer.afterOf(ids['Strong']!));

      final unnamed = await explore();
      expect((unnamed['Review']! as LeadsTo).after, isNull, reason: 'the host names no screen');
      expect(unnamed['Strong']!.after, isNotNull);

      final shallow = await explore(depth: 0, only: review);
      expect([for (final l in shallow.values) l.after], [null, null], reason: 'none captured');
      expect(shallow['Review'], isA<LeadsTo>());

      // A screen the host does not name stays a tap to another screen, captured or not.
      final elsewhere = await explore(only: (uri) => uri.path == '/home');
      expect((elsewhere['Review']! as LeadsTo).after, isNull);
    });

    testWidgets('the screen after it renders where the tap went, and is an error anywhere else', (
      tester,
    ) async {
      final renderer = rendererOf(draftHost());
      final reviewId = (await targetsAfter(
        tester,
        renderer,
        [],
      )).firstWhere((t) => t.label == 'Review').id;
      final at = await targetsAfter(tester, renderer, [reviewId], landsAt: Uri.parse('/review'));
      expect([for (final t in at) t.label], ['Edit', 'Save', 'Start over', 'Done']);

      final unexpected = await onFrame(
        tester,
        draft,
        () => renderer.render(tester, draft, tapping: [reviewId]),
      );
      await FrameRenderer.unmount(tester);
      expect(unexpected.errors, ['expected /draft, landed at /review']);
      expect(unexpected.targets, isNull);
    });

    testWidgets('a tap back to the screen before, showing what it showed, goes back; one landing '
        'there showing anything else goes to it', (tester) async {
      final renderer = rendererOf(draftHost());
      final opened = {for (final t in await targetsAfter(tester, renderer, [])) t.label!: t.id};
      Future<Map<String, Lead>> leadsAfter(List<String> chain) async {
        final targets = await targetsAfter(tester, renderer, chain, landsAt: Uri.parse('/review'));
        final leads = <String, Lead>{};
        for (final t in targets) {
          leads[t.label!] = await onFrame(
            tester,
            draft,
            () => renderer.follow(tester, draft, t, after: chain),
          );
          await FrameRenderer.unmount(tester);
        }
        return leads;
      }

      final mild = await leadsAfter([opened['Review']!]);
      expect(mild.keys, ['Edit', 'Save', 'Start over', 'Done']);
      expect(mild['Edit'], isA<GoesBack>());
      expect(mild['Start over'], isA<GoesBack>(), reason: 'a fresh draft is the draft it left');
      expect(mild['Save'], isA<ChangesHere>());
      expect((mild['Done']! as LeadsTo).uri, Uri.parse('/home'));

      // Strong chosen first: the screen before the last tap is the draft made strong.
      final strong = await targetsAfter(tester, renderer, [opened['Strong']!]);
      final review = strong.firstWhere((t) => t.label == 'Review').id;
      final made = await leadsAfter([opened['Strong']!, review]);
      expect(made['Edit'], isA<GoesBack>());
      expect(
        (made['Start over']! as LeadsTo).uri,
        Uri.parse('/draft'),
        reason: 'back at its uri, but not at what it showed',
      );
      expect(made['Save'], isA<ChangesHere>());
    });
  });
}
