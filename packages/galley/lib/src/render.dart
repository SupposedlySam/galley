import 'dart:convert';
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley_core/galley_core.dart';

import 'capture.dart';
import 'cost.dart';
import 'fold.dart';
import 'fonts.dart';
import 'host.dart';
import 'hotspots.dart';
import 'network.dart';
import 'semantics_digest.dart';
import 'words.dart';

/// One render of one frame: what was on screen and what went wrong on the way.
final class RenderOutcome {
  /// An outcome. [errors] is empty when nothing threw.
  const RenderOutcome({
    required this.errors,
    required this.frozen,
    required this.landing,
    required this.findings,
    this.tree,
    this.pixels,
    this.targets,
    this.semantics,
    this.below,
  });

  /// Everything thrown or reported to `FlutterError`, one message each.
  final List<String> errors;

  /// Whether the frame was still animating when the settle budget ran out.
  final bool frozen;

  /// Where the app was at capture.
  final Landing landing;

  /// What a reviewer should know: placeholders, fonts, frozen.
  final List<Finding> findings;

  /// The recorded widgets, or null when the render failed before it got there.
  final FrameTree? tree;

  /// The pixels, or null when the render failed before it got there.
  final FramePixels? pixels;

  /// What can be tapped, or null when the render erred: a broken screen's targets are not
  /// explored.
  final List<TapTarget>? targets;

  /// What a screen reader and a tap find ([semanticsDigest]), or null when the render erred or
  /// semantics are off.
  final String? semantics;

  /// Logical pixels below the view in its main scroll view ([MainScroll.below], DESIGN D25):
  /// 0 when it has none, or is at its end. Null when the render erred.
  final double? below;
}

/// Mounts, settles, arrives and captures one frame (DESIGN D2′, D4).
final class FrameRenderer {
  /// A renderer for [host], recording widgets with [recorder] and checking text against
  /// [fonts].
  FrameRenderer({
    required this.host,
    required this.recorder,
    required this.fonts,
    this.mountBudget = defaultMountBudget,
  }) : finder = HotspotFinder(recorder);

  /// How long, in real time, [GalleyHost.mount] may take.
  final Duration mountBudget;

  /// Thirty seconds. Seeding fakes takes milliseconds, so a mount still running at thirty is
  /// waiting on something that will not come, such as a real backend or a completer nobody
  /// completes. The budget turns that into an error card naming the frame. Without it the run
  /// stalls with no output.
  static const defaultMountBudget = Duration(seconds: 30);

  /// The app.
  final GalleyHost host;

  /// What its renders and follows cost so far (DESIGN D27).
  final meter = CostMeter();

  /// What the app threw out of a render or follow after it ended (DESIGN D31), each saying
  /// which: a timer the app started there that fired once Galley had moved on.
  final _strays = <String>[];

  /// Takes what the app threw after its render or follow had ended, since the last take.
  ///
  /// The packer names these and fails the frame's test: no record can hold them, because the
  /// render or follow they came from had already been recorded.
  List<String> takeStrays() {
    final taken = List<String>.unmodifiable(_strays);
    _strays.clear();
    return taken;
  }

  /// Which widgets count as the app's.
  final TreeRecorder recorder;

  /// What can be tapped.
  final HotspotFinder finder;

  /// The fonts that were loaded.
  final GalleyFonts fonts;

  /// How long, in fake time, a frame may animate before it is frozen.
  ///
  /// Ten seconds: a screen's entrance is under one. A frame still busy at ten has a repeating
  /// animation (a spinner, a shimmer), which never settles at any budget.
  static const settleBudget = Duration(seconds: 10);

  /// Renders [frame] in [tester]'s view, which the axes have already set up.
  ///
  /// With [tapping], the ids of taps in order, it renders the screen after them instead (DESIGN
  /// D23): the frame opened as for itself, and each target found again by its id on the screen
  /// the taps before it left, tapped where [follow] taps it, and settled, before the next tap
  /// and before the capture, as the frame itself is. Settled, because a tap that opens a panel
  /// animates it open, and a capture mid-animation is a frame that renders differently twice.
  ///
  /// With [page], it scrolls the screen's main scroll view that many pages down first (DESIGN
  /// D25), settling after each, before any of [tapping]: a page is a screen as the app opens
  /// it, scrolled, and its taps are made there.
  ///
  /// It checks that the app landed at [landsAt], or at the frame's uri when that is null: a
  /// chain of taps that went to a screen only a tap opens (DESIGN D26) lands at that screen's
  /// uri, which the packer knows from the tap's lead.
  ///
  /// It never throws for something the app did. A throw from `mount`, a build error, an
  /// `arrive` that fails, a page with nothing to scroll to, a tap not there or one that throws: each becomes an error in the
  /// outcome, and the frame becomes an error card. It does throw for Galley's own misuse, such
  /// as creation tracking being off.
  Future<RenderOutcome> render(
    WidgetTester tester,
    GalleyFrame frame, {
    int page = 0,
    List<String> tapping = const [],
    Uri? landsAt,
  }) => _scoped(tester, (scope) async {
    meter.rendered();
    final expected = landsAt ?? frame.uri;
    final errors = scope.errors;
    final placeholder = scope.placeholder;
    final findings = <Finding>[];
    var frozen = false;
    try {
      frozen = await _open(tester, frame, scope.tickers);
      for (var p = 1; p <= page && errors.isEmpty; p++) {
        frozen = await _pageDown(tester, p, scope.tickers) || frozen;
      }
      for (final id in tapping) {
        if (errors.isNotEmpty) break;
        frozen = await _tap(tester, id, scope.tickers) || frozen;
      }
    } on Object catch (e, stack) {
      errors.add('$e\n${_firstFrames(stack)}');
    }

    final landing = readLanding(tester);
    if (landing case LandedAt() when !landing.isAt(expected)) {
      errors.add('expected $expected, landed at ${landing.uri}');
    } else if (landing case LandingUnknown(:final reason)) {
      findings.add(
        Finding(
          kind: 'landing-unknown',
          message: 'Galley could not check that this is $expected: $reason',
        ),
      );
    }
    if (frozen) {
      findings.add(
        Finding(
          kind: 'frozen',
          message:
              'still animating after ${settleBudget.inSeconds} s; captured with tickers '
              'stopped',
        ),
      );
    }

    final tree = recorder.record(tester);
    final targets = errors.isEmpty
        ? finder.find(tester, scope: host.afterTapScopeFor(frame.scenario))
        : null;
    final semantics = errors.isEmpty ? semanticsDigest(tester) : null;
    final pixels = await _capture(tester);
    final view = tester.binding.renderViews.single;
    findings
      ..addAll(fonts.missingIn(view))
      ..addAll(brokenWordsIn(view));
    final unpainted = pixels.unpainted;
    if (unpainted > 0) {
      findings.add(
        Finding(
          kind: 'unpainted',
          message:
              '$unpainted of ${pixels.width * pixels.height} pixels are not opaque; a device '
              'shows its window background there',
        ),
      );
    }
    final urls = placeholder.requested.toSet();
    if (urls.isNotEmpty) {
      findings.add(
        Finding(
          kind: 'network-image',
          message: '${urls.length} image(s) drawn as gray placeholders: ${urls.join(', ')}',
        ),
      );
    }
    return RenderOutcome(
      errors: errors,
      frozen: frozen,
      landing: landing,
      findings: findings,
      tree: tree,
      pixels: pixels,
      targets: targets,
      semantics: semantics,
      below: errors.isEmpty ? (MainScroll.of(tester)?.below ?? 0) : null,
    );
  });

  /// What tapping [target] does on [frame]: the frame opened afresh, as [render] opens it, the
  /// target found again by its id, and tapped in its middle (DESIGN D21).
  ///
  /// Afresh, not on the frame just captured: a tap changes the app, and the next target must
  /// be tapped on the screen as reviewers see it. Like [render], it never throws for something
  /// the app did. A tap that throws, a frame that does not open again, a target that is not
  /// there the second time: each is a [LeadUnknown] saying so.
  ///
  /// The router says where the tap went. When it stays put, the pixels and the app's widgets
  /// say whether anything changed in place (a dialog, a sheet, the screen's own state). The
  /// widgets too, since 0.5.6: a row at the foot of an adopting app's view opened a part below
  /// it, out of view, and read "stays here" because no pixel in view changed. The recorded
  /// widgets include those laid out past the view, so the part shows there. Measured on that
  /// app's 182 taps: that one lead changed, and every "stays here" else (a tab already
  /// current, a chip already chosen) stayed. Rejected: dropping a target mostly out of view,
  /// which hides a row a reviewer can see, and is still wrong for one fully in view whose
  /// change is below it. Rejected: reading the
  /// `Navigator`'s routes, which a page pushed outside the router changes and a dialog does
  /// too, so a dialog would read as another screen.
  ///
  /// With [after], the ids of taps in order, [target] is a target of the screen after them
  /// (DESIGN D23), and is tapped there: the frame opened, each of [after] tapped and settled as
  /// [render] does, and then [target]. A screen that comes back to what it showed before the
  /// last of [after] [GoesBack]; one that changes to anything else [ChangesHere], which the
  /// explorer names as captured while the chain is within its depth. Since 0.5.15: before,
  /// these taps were not followed, and every flow on the first adopting app ended one tap deep.
  ///
  /// The screen before the last of [after] can be at another uri, when that tap went to a
  /// screen only a tap opens (DESIGN D26). A tap there that lands back at that uri, showing what
  /// it showed, [GoesBack] too: an "Edit" on a review screen that returns to the draft. Landing
  /// there showing anything else, it [LeadsTo] the uri, as any tap to another screen does.
  ///
  /// With [page], [target] is on the screen scrolled that many pages down (DESIGN D25), and
  /// the frame is scrolled there, as [render] scrolls it, before any of [after].
  ///
  /// Back is one tap back. A tap that brings back the screen two taps back (a sheet's "Done"
  /// after a choice made in it) is a change: no lead names a screen further back, and the
  /// canvas would have no one frame to go to were the chain reached another way.
  Future<Lead> follow(
    WidgetTester tester,
    GalleyFrame frame,
    TapTarget target, {
    int page = 0,
    List<String> after = const [],
  }) => _scoped(tester, (scope) async {
    meter.followed();
    try {
      await _open(tester, frame, scope.tickers);
    } on Object catch (e) {
      return LeadUnknown('the frame did not open again to tap it: $e');
    }
    if (scope.errors.isNotEmpty) {
      return LeadUnknown('the frame did not open again to tap it: ${scope.errors.first}');
    }
    for (var p = 1; p <= page; p++) {
      try {
        await _pageDown(tester, p, scope.tickers);
      } on Object catch (e) {
        return LeadUnknown('the page it is on did not open again: $e');
      }
      if (scope.errors.isNotEmpty) {
        return LeadUnknown('the page it is on did not open again: ${scope.errors.first}');
      }
    }
    // The screen before the last of [after], to tell a tap that goes back to it.
    _Look? opened;
    Landing? openedAt;
    for (final (i, id) in after.indexed) {
      // By place, not id: a chain can tap one target twice (ask, skip, ask again).
      if (i == after.length - 1) (opened, openedAt) = (await _look(tester), readLanding(tester));
      try {
        await _tap(tester, id, scope.tickers);
      } on Object catch (e) {
        return LeadUnknown('the screen it is on did not open again: $e');
      }
      if (scope.errors.isNotEmpty) {
        return LeadUnknown('the screen it is on did not open again: ${scope.errors.first}');
      }
    }
    final before = readLanding(tester);
    if (before case LandingUnknown(:final reason)) return LeadUnknown(reason);
    final again = finder.find(tester).where((t) => t.id == target.id).firstOrNull;
    if (again == null) return const LeadUnknown('it was not there when the frame opened again');
    final here = await _look(tester);
    try {
      await tester.tapAt(again.tapPoint);
      await _settle(tester, scope.tickers);
    } on Object catch (e) {
      return LeadUnknown('tapping it threw: $e');
    }
    if (scope.errors.isNotEmpty) return LeadUnknown('tapping it threw: ${scope.errors.first}');
    switch (readLanding(tester)) {
      case LandingUnknown(:final reason):
        return LeadUnknown(reason);
      case final LandedAt landed when !landed.isAt((before as LandedAt).uri):
        final back = openedAt is LandedAt && landed.isAt(openedAt.uri);
        if (back && (await _look(tester)).sameAs(opened)) return const GoesBack();
        return LeadsTo(landed.uri);
      case LandedAt():
        final now = await _look(tester);
        if (now.sameAs(here)) return const StaysHere();
        if (now.sameAs(opened)) return const GoesBack();
        return const ChangesHere();
    }
  });

  /// What the screen shows now, as [follow] compares it.
  Future<_Look> _look(WidgetTester tester) async {
    final watch = Stopwatch()..start();
    final pixels = await ScreenPixels.capture(tester);
    final look = _Look(pixels, _shape(recorder.record(tester)));
    meter.looked(watch.elapsed);
    return look;
  }

  /// The screen's pixels, metered as a look.
  Future<FramePixels> _capture(WidgetTester tester) async {
    final watch = Stopwatch()..start();
    final pixels = await FramePixels.capture(tester);
    meter.looked(watch.elapsed);
    return pixels;
  }

  /// [tree] as one string, to tell whether a tap changed the app's widgets.
  static String _shape(FrameTree tree) => jsonEncode([for (final n in tree.nodes) n.toJson()]);

  /// Fake time pumped after the app is taken down; see [unmount].
  static const teardownTime = Duration(milliseconds: 200);

  /// Takes the app down and forgets its images, so the next render starts where the last did.
  ///
  /// Returns what taking it down threw: a `dispose` that throws is reported by Flutter while it
  /// finalizes the tree, which is after the render's scope has put flutter_test's handler back.
  /// Left there, it failed the frame's test after its record was written as rendered, so a
  /// round said "0 errors" while its test exited 1. Collected here instead, it is the caller's
  /// to record: the packer makes it the frame's error, the explorer the tap's unknown.
  ///
  /// Then pumps [teardownTime] so teardown that ends on a later tick can end.
  static Future<List<String>> unmount(WidgetTester tester) async {
    final errors = <String>[];
    final previousOnError = FlutterError.onError;
    FlutterError.onError = (details) => errors.add(_describe(details));
    try {
      await tester.pumpWidget(const SizedBox.shrink());
      // Fake time for teardown that finishes after `dispose` returns: a controller that cancels
      // its timer on the next tick, or from an async stop, leaves that timer pending, and
      // flutter_test fails the test that ends with one ("A Timer is still pending even after the
      // widget tree was disposed"). Observed with a 16 ms position ticker. Bounded, not a
      // pumpAndSettle: a timer that is never cancelled is still pending after it, so a real
      // leak fails as before, and a periodic one cannot make this wait. A pump of fake time
      // costs no real time, and it runs after the frame is captured, so it cannot change a
      // render (D4). Rejected: a host hook for app teardown. It would put the app's knowledge of
      // its own timers into the host, and the pump covers every teardown that ends soon.
      await tester.pump(teardownTime);
    } on Object catch (e, stack) {
      errors.add('$e\n${_firstFrames(stack)}');
    } finally {
      FlutterError.onError = previousOnError;
    }
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    return errors;
  }

  /// Runs [body] with Flutter's errors collected instead of failing the test, network images
  /// drawn as placeholders, and the tickers on; and puts all three back after.
  ///
  /// [body] runs in a zone of its own, whose uncaught errors are the scope's too (DESIGN D31). A
  /// tap's handler that awaits and then throws (a flow started by "Join" that fails) throws
  /// out of no call Galley made, so no `catch` sees it: it is uncaught in the zone the handler
  /// was called in. In the test's zone, flutter_test reports it to `FlutterError.onError`,
  /// asserts that its own handler took it, and fails the test. Here the handler was this
  /// scope's, so the assertion failed, the test failed, and the round recorded nothing.
  /// Observed on the adopting app. Rejected: putting flutter_test's handler back while the app
  /// runs. Its handler fails the test at the first error, which is what this scope exists to
  /// prevent.
  ///
  /// An error from the zone once the scope is over is a stray ([takeStrays]): a timer the app
  /// started here that fired in a later render. It is not this scope's, which is recorded, nor
  /// the later one's, which did not cause it.
  Future<T> _scoped<T>(WidgetTester tester, Future<T> Function(_Scope scope) body) async {
    final scope = _Scope();
    final previousOnError = FlutterError.onError;
    // Scoped to this render, and put back in `finally`. flutter_test's own handler would fail the
    // test at the first error. Galley wants every error, so it can draw the error card.
    FlutterError.onError = (details) => scope.errors.add(_describe(details));
    final uninstall = scope.placeholder.install();
    var open = true;
    late T value;
    (Object, StackTrace)? threw;
    try {
      // Caught inside the zone and carried out: an error does not cross out of a zone that
      // handles its own, so a future failing in it would never complete out here.
      await runZonedGuarded(
        () async {
          try {
            value = await body(scope);
          } on Object catch (e, stack) {
            threw = (e, stack);
          }
        },
        (e, stack) {
          final error = '$e\n${_firstFrames(stack)}';
          if (open) {
            scope.errors.add(error);
          } else {
            _strays.add('thrown by the app after the render or follow that started it: $error');
          }
        },
      );
    } finally {
      open = false;
      FlutterError.onError = previousOnError;
      uninstall();
      scope.tickers.dispose();
    }
    if (threw case (final e, final stack)) Error.throwWithStackTrace(e, stack);
    return value;
  }

  /// Taps the target [id] of the screen open, and settles. Returns whether it had to freeze.
  /// Throws when the target is not there, and what the tap threw.
  Future<bool> _tap(WidgetTester tester, String id, ValueNotifier<bool> tickers) async {
    final target = finder.find(tester).where((t) => t.id == id).firstOrNull;
    if (target == null) {
      throw StateError('the tap $id, which this frame shows the screen after, was not there');
    }
    await tester.tapAt(target.tapPoint);
    return _settle(tester, tickers);
  }

  /// Scrolls the main scroll view to [page], one page below where it is, and settles. Returns
  /// whether it had to freeze. Throws when there is nothing below to scroll to: the page was
  /// planned from a render that had more, so a second that has none differs from it.
  Future<bool> _pageDown(WidgetTester tester, int page, ValueNotifier<bool> tickers) async {
    final main = MainScroll.of(tester);
    if (main == null || main.below == 0) {
      throw StateError(
        'page $page: the screen has ${main == null ? 'no scroll view' : 'nothing more below'} '
        'to scroll to',
      );
    }
    main.pageDown();
    return _settle(tester, tickers);
  }

  /// Mounts [frame], settles, arrives and settles again. Returns whether it had to freeze.
  /// Throws what the mount or the arrival threw.
  Future<bool> _open(WidgetTester tester, GalleyFrame frame, ValueNotifier<bool> tickers) async {
    final app = await _mount(tester, frame);
    await tester.pumpWidget(
      ValueListenableBuilder<bool>(
        valueListenable: tickers,
        builder: (_, on, child) => TickerMode(enabled: on, child: child!),
        // A new key on every render. Without it, a second render of the same app type
        // into the same slot keeps the first render's State: its router, its controllers.
        // It then shows the first render's end state, and the determinism check compares
        // a frame with itself. Observed in Galley's own test of `arrive`.
        child: KeyedSubtree(key: UniqueKey(), child: app),
      ),
    );
    var frozen = await _settle(tester, tickers);
    await host.arrive(tester, frame);
    frozen = await _settle(tester, tickers) || frozen;
    return frozen;
  }

  /// Runs [GalleyHost.mount] in real time, within [mountBudget].
  ///
  /// A testWidgets body runs on a fake clock, and only a pump moves it. Nothing pumps while the
  /// body awaits `mount`. So a mount that awaits real work, such as a file write or a database
  /// opened by a fake, never finishes, and the run stalls with no output. Observed in the first
  /// adopting app: its scenario seeding hung, and a timeout inside the mount never fired
  /// because fake time stood still. `tester.runAsync` runs the mount on the real clock.
  ///
  /// Galley owns this, not the host. The host has no tester in `mount`, and an async mount is
  /// the norm for an app that seeds fakes. Rejected: passing the tester to `mount`. Every host
  /// would then have to learn the trap.
  ///
  /// Errors are caught inside, not left to `runAsync`. `runAsync` reports an error to
  /// `FlutterError` and completes with null (flutter_test binding.dart, `runAsync`), which
  /// would lose the stack's link to the mount.
  ///
  /// What a mount starts also runs in real time: a timer it starts ticks on the wall clock, not
  /// the fake one. Timers that belong to the app start in its widgets, which are built after
  /// the mount, on the fake clock.
  Future<Widget> _mount(WidgetTester tester, GalleyFrame frame) async {
    final watch = Stopwatch()..start();
    final result = await tester.runAsync<_Mounted>(() async {
      try {
        return _Mounted.app(await host.mount(frame).timeout(mountBudget));
      } on TimeoutException {
        return _Mounted.failed(
          StateError(
            'mount did not finish within ${mountBudget.inMilliseconds / 1000} s of real time; '
            'it is waiting on something a fake never answers',
          ),
          StackTrace.current,
        );
      } on Object catch (e, stack) {
        return _Mounted.failed(e, stack);
      }
    });
    meter.mounted(watch.elapsed);
    final mounted = result!;
    if (mounted.app case final app?) return app;
    Error.throwWithStackTrace(mounted.error!, mounted.stack!);
  }

  /// Settles, and freezes on timeout, metered (DESIGN D27). Returns whether it had to freeze.
  Future<bool> _settle(WidgetTester tester, ValueNotifier<bool> tickers) async {
    final watch = Stopwatch()..start();
    final wasOn = tickers.value;
    final frozen = await _settleUnmetered(tester, tickers);
    // A freeze is a settle that ran out the budget, not one with tickers already stopped,
    // which pumps once.
    meter.settled(watch.elapsed, froze: wasOn && frozen);
    return frozen;
  }

  /// Settles, and freezes on timeout. Returns whether it had to freeze.
  ///
  /// flutter_test signals the timeout only as `FlutterError('pumpAndSettle timed out')`
  /// (widget_tester.dart, `pumpAndSettle`), with no type of its own. So the message is matched,
  /// and any other error is rethrown.
  static Future<bool> _settleUnmetered(WidgetTester tester, ValueNotifier<bool> tickers) async {
    if (!tickers.value) {
      await tester.pump();
      return true;
    }
    try {
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        settleBudget,
      );
      return false;
    } on FlutterError catch (e) {
      if (!e.message.startsWith('pumpAndSettle timed out')) rethrow;
      tickers.value = false;
      await tester.pump();
      return true;
    }
  }

  /// Where the app's router says it is.
  ///
  /// It reads the outermost `Router` that has a parser, which is the app's own:
  /// `delegate.currentConfiguration`, restored by the parser to a `RouteInformation`. That is the
  /// uri the platform would show in its address bar. Nested routers have no parser.
  ///
  /// Rejected: matching the screen's widget type. It would make the app declare a widget per
  /// uri, which is a second, drifting copy of its router.
  static Landing readLanding(WidgetTester tester) {
    for (final element in tester.allElements) {
      final widget = element.widget;
      if (widget is! Router<Object?>) continue;
      final parser = widget.routeInformationParser;
      if (parser == null) continue;
      final config = widget.routerDelegate.currentConfiguration;
      if (config == null) return const LandingUnknown('the router has no current configuration');
      final info = parser.restoreRouteInformation(config);
      if (info == null) return const LandingUnknown('the parser restores no route information');
      return LandedAt(info.uri);
    }
    return const LandingUnknown('the app has no Router with a route information parser');
  }

  static String _describe(FlutterErrorDetails details) {
    final context = details.context?.toDescription();
    return '${details.exceptionAsString()}${context == null ? '' : ' ($context)'}';
  }

  static String _firstFrames(StackTrace stack) =>
      stack.toString().split('\n').where((l) => l.trim().isNotEmpty).take(6).join('\n');
}

/// What a mount produced: the app, or what it threw and where.
final class _Mounted {
  const _Mounted.app(Widget this.app) : error = null, stack = null;
  const _Mounted.failed(Object this.error, StackTrace this.stack) : app = null;

  final Widget? app;
  final Object? error;
  final StackTrace? stack;
}

/// What one render or follow puts in place and takes back: the errors Flutter reports, the
/// network images asked for, and whether tickers run.
final class _Scope {
  final errors = <String>[];
  final placeholder = NetworkPlaceholder();
  final tickers = ValueNotifier(true);
}

/// A screen as [FrameRenderer.follow] compares it: its pixels, and the app's widgets, for a
/// change out of view (since 0.5.6).
final class _Look {
  const _Look(this.pixels, this.widgets);

  final ScreenPixels pixels;
  final String widgets;

  /// Whether [other] shows the same: false for none.
  bool sameAs(_Look? other) =>
      other != null && widgets == other.widgets && pixels.sameAs(other.pixels);
}
