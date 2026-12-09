import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley_core/galley_core.dart';

import 'axes.dart';

/// The app's whole integration with Galley: one class, in the app's own `test/` (DESIGN D2′).
///
/// Galley never imports the app, and the app's `lib/` never imports Galley. The host is where the
/// two meet. It says which states exist and which screens each one shows, and it knows how to
/// mount the app on its fakes. Galley derives the frames, applies the axes, settles, captures,
/// checks determinism and reports. An app's entry is one line:
///
/// ```dart
/// void main() => galley(MyAppHost());
/// ```
abstract class GalleyHost {
  /// A const constructor, so a host can be const.
  const GalleyHost();

  /// The app's states, each with the screens it shows.
  List<GalleyScenario> get scenarios;

  /// Designs under decision. Each is a value on the `variant` axis, crossed pairwise with the
  /// others. Empty means the app has no variant axis.
  List<String> get variants => const [];

  /// What reviewers call the app's screens, by the uri a scenario lists: `{Uri.parse('/bloom'):
  /// 'The Batch'}`. A screen left out is shown by its id, and `/` as `home`.
  ///
  /// A name is shown, never matched on. A frame is known across rounds by its screen's id,
  /// which comes from the uri (`screenId`), so a screen can be named, or renamed, without a
  /// mark on it losing its frame. A screen whose id is its area's (`/bloom` for `bloom`) names
  /// the area too. Rejected: renaming the app's routes for reviewers, which changes every id.
  ///
  /// Each uri must be one a scenario lists, and each name must not be blank; otherwise the
  /// round is refused, naming the uri, since a misspelt uri would name nothing.
  Map<Uri, String> get screenNames => const {};

  /// The built-in axes and the values this app declares for them.
  GalleyAxes get axes => GalleyAxes();

  /// The directories, relative to the package root `flutter test` runs in, whose widgets are
  /// the app's: they make up the frame tree that marks anchor to (TreeRecorder).
  ///
  /// The default is `lib`. An app whose widgets also live in local packages names those
  /// packages too, such as `['lib', 'packages/ui']`.
  List<String> get sourceRoots => const ['lib'];

  /// Whether a kept round captures the screen after each tap that changes it in place, as a
  /// frame of its own (DESIGN D23): a dialog, a sheet, a panel opened. On by default.
  ///
  /// Each costs a frame for every frame with such a tap: two renders and the tap. Measured on
  /// the first adopting app: 114 after-states on 155 frames. An app whose rounds that makes too
  /// slow turns it off, and its canvas then says of each such tap that it was not captured.
  bool get captureAfterTaps => true;

  /// How many taps deep a kept round captures the screens taps change in place (DESIGN D23):
  /// 1, the default, captures the screen after each such tap on a screen as the app opens it,
  /// and follows that screen's own taps without capturing what they change; 2 captures those
  /// too, the screen after a choice made in a sheet; and so on. 0 captures none.
  ///
  /// Each level costs a frame for every change in place on the level before, and an app's
  /// forms change in place on every choice. Measured on the first adopting app at 1: 132
  /// after-states on 175 frames, and 339 changes in place on those after-states left uncaptured.
  ///
  /// Defaults to 1 with [captureAfterTaps] and 0 without, so a host that turned that off keeps
  /// its rounds as they were. Rejected: a deeper default before its cost is measured on an app.
  int get afterTapDepth => captureAfterTaps ? 1 : 0;

  /// How many taps deep a kept round captures [scenario]'s screens: [afterTapDepth] unless a
  /// scenario is to differ. 0 captures none of its taps, while other scenarios keep theirs.
  ///
  /// Observed on the first adopting app: a scenario that mounts the whole app shell, so its
  /// frame looks like the real screen, had every tab and header control tapped and captured.
  /// 89 of a round's 102 frames were after-states, mostly of the shell, and buried the 13 the
  /// reviewer had to judge. [afterTapDepth] is one setting for every scenario, so turning it off
  /// for that one turned it off for all.
  ///
  /// A method on the host and not a field of [GalleyScenario], which is core's `ScreenScenario`
  /// so that a producer that is not Flutter derives the same frames; a capture depth is not part
  /// of what a scenario plans. An app overrides it by name: `scenario.name == 'shell' ? 0 :
  /// afterTapDepth`. It wins over [captureAfterTaps], so a host that turned after-taps off can
  /// ask for them on the one scenario reviewed for them. A negative depth is an error.
  int afterTapDepthFor(GalleyScenario scenario) => afterTapDepth;

  /// The widget key of a subtree of [scenario]'s frames whose taps are captured, or null, the
  /// default, for every tap on screen.
  ///
  /// A tap outside it is still followed and recorded as a hotspot, so a reviewer sees where the
  /// shell's tab leads. It is only not captured as a frame of its own: its lead is a change in
  /// place that was not captured, which the canvas says, as for a tap deeper than
  /// [afterTapDepth], and never a tap that changes nothing. A tap is in the subtree when the
  /// app widget that builds it is under a widget with this key (`==`), so a `GlobalKey` or a
  /// `ValueKey` on the feature's own body both do. It applies at every depth, so the taps of a
  /// dialog the feature opens, which sit in the app's overlay and not under the key, are not
  /// captured; to capture them too, key a widget above both. A key found nowhere in a frame
  /// leaves that frame's taps all uncaptured.
  ///
  /// Rejected: a predicate over the tap, which cannot see the widget tree its id is made from;
  /// a list of excluded keys, which grows with every control the shell gains.
  Key? afterTapScopeFor(GalleyScenario scenario) => null;

  /// How many pages below the fold a kept round captures of each screen as the app opens it
  /// (DESIGN D25): each page the screen's main scroll view scrolled seven eighths of its height
  /// further, as a frame of its own, while there is more below. 0, the default, captures none.
  ///
  /// Each page costs what a frame costs: two renders, and a follow of each of its taps. Every
  /// frame records how far its content goes on below its view whatever this is, and the canvas
  /// says so on a frame whose next page was not captured.
  ///
  /// Rejected: a default above 0 before its cost is measured on an app, as with
  /// [afterTapDepth].
  int get scrollPages => 0;

  /// Whether the screen at [uri] is one only a tap opens (DESIGN D26): one that shows state
  /// the screen before it built in memory, a draft or a plan, which no uri carries. False, the
  /// default, for every uri.
  ///
  /// A tap that goes to such a screen, on a screen fewer than [afterTapDepth] taps deep, is
  /// captured as a change in place is: the screen after the tap, as a frame of its own, with its
  /// own taps followed. Galley then expects the app to land at the tap's uri, not the frame's.
  /// Such a uri belongs in no scenario's screens: mounted there, the screen has nothing to show.
  ///
  /// A question and not a list of uris, so a screen whose uri carries an id (`/plans/42/review`)
  /// is named once by its path. Rejected: Galley refusing a uri a scenario declares when this
  /// says only a tap opens it, which would make an app's two declarations a conflict to settle
  /// where one of them is enough.
  bool opensByTapOnly(Uri uri) => false;

  /// The app, mounted on fakes in [frame]'s scenario, opening at [frame]'s uri.
  ///
  /// Called once per render, and every frame renders twice (DESIGN D4). So build fresh fakes on
  /// every call. A fake shared between calls lets the second render see the first one's changes,
  /// and the frame becomes a determinism error that is really a test-setup bug.
  ///
  /// Galley pumps each app under a new key. A test of your own that pumps one mounted app after
  /// another into the same tester needs one too, such as `KeyedSubtree(key: UniqueKey(), …)`.
  /// Otherwise the second app keeps the first one's State (its router, its controllers) and
  /// shows where the first one ended.
  ///
  /// It runs on the real clock, so it may await real work: a file a fake writes, a database it
  /// opens. It has 30 s of real time to finish (`FrameRenderer.mountBudget`); a mount that never
  /// does is an error card. A timer started here ticks in real time too, so start timers in the
  /// app's widgets, which run on the fake clock.
  Future<Widget> mount(GalleyFrame frame);

  /// Gets from where [mount] opened to [frame]'s screen, when no uri reaches it.
  ///
  /// The exception, not the rule. A screen that holds in-memory state (a plan built on the
  /// screen before, a running timer) is reached by scripted taps from the scenario. Galley
  /// settles before and after. It then checks where the app landed against [GalleyFrame.uri],
  /// so an arrival that stops short is an error card, not a frame of the wrong screen.
  ///
  /// Unlike [mount], it runs on the fake clock, because taps and pumps need it. To await real
  /// work here, wrap it in `tester.runAsync`.
  Future<void> arrive(WidgetTester tester, GalleyFrame frame) async {}
}

/// One of the app's states, and the screens it is reviewed on: `GalleyScenario('signed-in',
/// screens: [Uri.parse('/orders')])`.
///
/// Its name becomes the `scenario` value of every frame key. Each uri is a screen, opened by
/// [GalleyHost.mount] and, when no uri reaches it, finished by [GalleyHost.arrive].
///
/// It is core's [ScreenScenario], so that a producer that is not Flutter, planning through
/// `galley plan`, derives the same subjects and the same screen ids (open round format § 4).
typedef GalleyScenario = ScreenScenario;

/// The frame being rendered: a scenario, a screen, and its value on every axis.
final class GalleyFrame {
  /// A frame. Built by Galley from the plan, not by the app.
  const GalleyFrame({
    required this.key,
    required this.scenario,
    required this.uri,
    required this.essential,
    this.variant,
    this.screenName,
  });

  /// Its identity across rounds (DESIGN D5).
  final FrameKey key;

  /// The state it shows.
  final GalleyScenario scenario;

  /// The screen it shows.
  final Uri uri;

  /// What reviewers call its screen ([GalleyHost.screenNames]), or null when it is not named.
  final String? screenName;

  /// The variant, or null when the app has none.
  final String? variant;

  /// Whether it is in the essential set (DESIGN D9).
  final bool essential;

  @override
  String toString() => '$key';
}
