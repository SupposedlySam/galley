import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley_core/galley_core.dart';

import 'axes.dart';
import 'capture.dart';
import 'cost.dart';
import 'explore.dart';
import 'fonts.dart';
import 'frames.dart';
import 'host.dart';
import 'provenance_reader.dart';
import 'hotspots.dart';
import 'render.dart';

/// Declares one test per frame of [host], and writes the round when `GALLEY_OUT` is set.
///
/// ```sh
/// flutter test test/galley_test.dart --dart-define=GALLEY_OUT=build/galley/round-1
/// ```
///
/// Without `GALLEY_OUT` it writes nothing. It still renders every frame twice and fails the
/// test of each frame that errs, so the same file is a CI check.
///
/// **One test per frame**, so a failure names its frame, and `--plain-name` can rerun one.
///
/// **Twice per frame** (DESIGN D4). A frame that renders differently twice is an error, with
/// the widget that changed named. Otherwise the review would chase a difference between two
/// rounds that is really noise inside one.
///
/// **No time limit per frame's test** (DESIGN D28). flutter_test stops a test after ten minutes,
/// and a frame's test holds its taps' captures too, so on the first adopting app a frame with
/// 93 captures two taps deep (594 s) was stopped. The stopped test's pumps were still in
/// flight, so every test after it failed too ("Guarded function conflict"), and 317 frames went
/// unrecorded. The limit only measured volume: every wait in a frame has its own budget (a
/// mount's, a settle's), and the work is bounded by the taps per frame and the depth.
/// Rejected: a limit scaled to the frame's work, which is not known until its taps are found.
void galley(GalleyHost host) {
  final builtIn = BuiltInAxes(host.axes);
  final frames = deriveFrames(host, builtIn);
  final out = _outDir();
  final records = <FrameRecord>[];
  // What each frame cost, written beside the round and summed in its summary (DESIGN D27).
  final costs = <FrameCost>[];
  late FrameRenderer renderer;
  // Taps cost a mount each, so they are explored only for a round that is kept.
  HotspotExplorer? explorer;
  late RoundProvenance provenance;
  // Frames whose test began, plus the after-states and pages they captured (DESIGN D23, D25):
  // planned once their tap or what is below is found, so counted in the manifest's `planned`
  // with the frames, which a manifest refuses to be fewer than.
  final tally = FrameTally(hostPlanned: frames.length);

  setUpAll(() async {
    // Before anything is written (see readProvenance).
    provenance = readProvenance(
      dir: Directory.current.path,
      environment: Platform.environment,
      now: DateTime.now(),
      capabilities: flutterCapabilities(host),
    );
    final fonts = await GalleyFonts.load();
    final cwd = Directory.current.path;
    renderer = FrameRenderer(
      host: host,
      recorder: TreeRecorder(packageRoot: cwd, sourceRoots: host.sourceRoots),
      fonts: fonts,
    );
    if (out != null) {
      explorer = HotspotExplorer(
        renderer,
        depth: host.afterTapDepth,
        depthFor: host.afterTapDepthFor,
        opensByTapOnly: host.opensByTapOnly,
      );
    }
    if (out != null) {
      for (final d in ['frames', 'trees', 'records']) {
        Directory('${out.path}/$d').createSync(recursive: true);
      }
    }
  });

  for (final frame in frames) {
    testWidgets('$frame', timeout: Timeout.none, (tester) async {
      // Before anything can throw: a frame whose test started and wrote no record is missing,
      // not filtered out.
      tally.started();
      final device = builtIn.deviceOf(frame.key);
      final undo = builtIn.apply(tester, frame.key);
      final made = <FrameRecord>[];
      try {
        // The frame on [page] (DESIGN D25), or after [chain] on it, the last of them [tap]
        // (D23), landing at [at] (D26): only a screen as the app opens it has pages, so a frame
        // with taps names no next page captured.
        //
        // One that throws is an error frame saying so (D28), so the round shows it and the
        // frames after it are still captured: a frame without a record says nothing to a
        // reviewer, who sees only the frames there are.
        Future<FrameRecord> capture({
          int page = 0,
          Hotspot? tap,
          List<String> chain = const [],
          Uri? at,
        }) async {
          final after = tap == null ? null : (tap: tap, chain: chain);
          try {
            return await _renderTwice(
              tester,
              renderer,
              frame,
              device,
              out,
              page: page,
              after: after,
              landsAt: at,
              costed: costs.add,
              nextPage: chain.isEmpty && page < host.scrollPages,
              hotspotsOf: explorer == null
                  ? null
                  : (targets) =>
                        explorer!.explore(tester, frame, targets, page: page, after: chain),
            );
          } on Object catch (e) {
            final down = await FrameRenderer.unmount(tester);
            return _threw(frame, device, e, down, page: page, after: after, landsAt: at);
          }
        }

        // Each tap that changed the screen in place, captured as a frame of its own (DESIGN
        // D23), in the same test: its tap is known only once the frame is explored. Its own
        // taps are followed from it, and those it changes in place are captured in turn: the
        // explorer names one captured only within the host's depth, which bounds this. So is
        // each tap to a screen only a tap opens (D26), which lands at that screen's uri: the
        // screens after it land there too until a tap of theirs goes elsewhere.
        Future<void> captureAfter(FrameRecord tapped, int page, List<String> taps) async {
          for (final tap in [...?tapped.hotspots]) {
            if (tap.leads.after == null) continue;
            final chain = [...taps, tap.id];
            final at = switch (tap.leads) {
              LeadsTo(:final uri) => uri,
              _ => tapped.uri,
            };
            final next = await capture(page: page, tap: tap, chain: chain, at: at);
            made.add(next);
            await captureAfter(next, page, chain);
          }
        }

        // Each page down while there is more below and the host asks for it (D25), with the
        // screens its taps change: the record names its next page captured only then, which
        // bounds this.
        var shown = await capture();
        made.add(shown);
        for (var page = 0; ; page++) {
          await captureAfter(shown, page, const []);
          if (!(shown.below?.captured ?? false)) break;
          shown = await capture(page: page + 1);
          made.add(shown);
        }
      } finally {
        undo();
      }
      records.addAll(made);
      tally.captured(made.length - 1);
      if (out != null) {
        for (final r in made) {
          _writeJson('${out.path}/records/${fileName(r.key)}.json', r.toJson());
        }
      }
      final errors = made.where((r) => r.status == FrameStatus.error);
      // What the app threw after the render or follow that started it (DESIGN D31). No record
      // holds it, so the test fails saying it, and the CLI says a test failed that the round
      // does not record. Unsaid, it would be an error the round reads as none.
      final strays = renderer.takeStrays();
      if (errors.isNotEmpty || strays.isNotEmpty) {
        fail([...errors.map(headline), for (final s in strays) '${frame.key}: $s'].join('\n'));
      }
    });
  }

  tearDownAll(() {
    // Said either way. A round with no output directory looked like a bug to the first adopting
    // app: 155 renders, "All tests passed!", and no files.
    print(tally.summaryOf(out, records));
    final costed = RoundCosts(costs);
    costed.lines().forEach(print);
    if (out == null) return;
    _writeJson('${out.path}/round.json', provenance.toJson());
    _writeJson('${out.path}/costs.json', costed.toJson());
    _writeJson('${out.path}/index.json', tally.manifestOf(records).toJson());
  });
}

void _writeJson(String path, JsonMap json) =>
    File(path).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(json));

/// [frame] rendered twice and compared (DESIGN D4), with its hotspots from [hotspotsOf] when a
/// round is kept. With [page], scrolled that many pages down (DESIGN D25). With [after], the
/// screen after its [chain] of taps, the last of them [tap] (DESIGN D23), keyed with its
/// [FrameKey.afterAxis] value: rendered twice too, so an after-state that differs between runs
/// is an error with the widget named, not noise in the review. With [landsAt], the screen
/// the taps went to, only a tap opening it (D26): the uri the record says it was meant to
/// show, and the render checks it landed at. [nextPage] says whether the
/// page below is captured when there is more below: the record names it ([Below.captured]),
/// and the packer captures it.
Future<FrameRecord> _renderTwice(
  WidgetTester tester,
  FrameRenderer renderer,
  GalleyFrame frame,
  DeviceProfile device,
  Directory? out, {
  required Future<List<Hotspot>> Function(List<TapTarget> targets)? hotspotsOf,
  required void Function(FrameCost cost) costed,
  int page = 0,
  ({Hotspot tap, List<String> chain})? after,
  Uri? landsAt,
  bool nextPage = false,
}) async {
  final tapping = after?.chain ?? const <String>[];
  final key = HotspotExplorer.keyOf(frame.key, page: page, taps: tapping);
  final meter = renderer.meter;
  final watch = Stopwatch()..start();
  final atStart = meter.now;
  final first = await renderer.render(
    tester,
    frame,
    page: page,
    tapping: tapping,
    landsAt: landsAt,
  );
  final firstDown = await FrameRenderer.unmount(tester);
  final second = await renderer.render(
    tester,
    frame,
    page: page,
    tapping: tapping,
    landsAt: landsAt,
  );
  final secondDown = await FrameRenderer.unmount(tester);

  final errors = [
    ...first.errors,
    // Once, though both takedowns usually throw the same: the frame's screen throws as it goes.
    for (final e in {...firstDown, ...secondDown}) 'taking the frame down threw: $e',
  ];
  final mismatch = mismatchOf(first, second, device.pixelRatio);
  if (mismatch != null) errors.add(mismatch);

  final captureWall = watch.elapsed;
  final captured = meter.now;
  watch
    ..reset()
    ..start();
  // An error frame records none: its targets may be the error's.
  final hotspots = errors.isEmpty && hotspotsOf != null && first.targets != null
      ? await hotspotsOf(first.targets!)
      : null;
  costed(
    FrameCost(
      key: key,
      capture: captured - atStart,
      captureWall: captureWall,
      explore: meter.now - captured,
      exploreWall: watch.elapsed,
    ),
  );

  final name = fileName(key);
  String? image, tree;
  if (out != null && first.pixels != null) {
    image = 'frames/$name.png';
    File('${out.path}/$image').writeAsBytesSync(first.pixels!.png);
  }
  if (out != null && first.tree != null) {
    tree = 'trees/$name.json';
    File('${out.path}/$tree').writeAsStringSync(jsonEncode(first.tree!.toJson()));
  }
  return FrameRecord(
    key: key,
    scenario: frame.scenario.name,
    uri: landsAt ?? frame.uri,
    landing: first.landing,
    status: errors.isNotEmpty
        ? FrameStatus.error
        : (first.frozen ? FrameStatus.frozen : FrameStatus.rendered),
    device: device,
    essential: frame.essential,
    errors: errors,
    findings: first.findings,
    screenName: frame.screenName,
    image: image,
    pixels: image == null ? null : first.pixels!.digest,
    // Only when both renders read the same: a digest that differs between two renders of one
    // frame would read as a change between rounds that the app did not make. A label that
    // differs is an error already, the tree keeping it (mismatchOf); a value, a hint or an
    // action is not kept there (observed: a toy screen whose value counts its builds). Not made
    // an error: its pixels are the same twice, and the frame is what a reviewer looks at.
    semantics: errors.isEmpty && first.semantics == second.semantics ? first.semantics : null,
    tree: tree,
    hotspots: hotspots,
    after: after?.tap,
    below: switch (first.below) {
      final extent? when errors.isEmpty => Below(extent, captured: nextPage && extent > 0),
      _ => null,
    },
  );
}

/// The error frame for a capture of [frame] that threw [e] (DESIGN D28), with what taking it
/// down threw after, [down]: nothing of it is known but the frame it was meant to be.
FrameRecord _threw(
  GalleyFrame frame,
  DeviceProfile device,
  Object e,
  List<String> down, {
  required int page,
  required ({Hotspot tap, List<String> chain})? after,
  required Uri? landsAt,
}) => FrameRecord(
  key: HotspotExplorer.keyOf(frame.key, page: page, taps: after?.chain ?? const []),
  scenario: frame.scenario.name,
  uri: landsAt ?? frame.uri,
  landing: const LandingUnknown('capturing it threw'),
  status: FrameStatus.error,
  device: device,
  essential: frame.essential,
  errors: ['capturing it threw: $e', for (final d in down) 'taking the frame down threw: $d'],
  screenName: frame.screenName,
  after: after?.tap,
);

/// Why two renders of one frame differ, or null when they do not.
///
/// Pixels first, because a pixel difference has a place, and the place names a culprit: the
/// deepest recorded widget holding the whole changed region. When the pixels agree but the
/// trees differ, the first differing node is named instead.
@visibleForTesting
String? mismatchOf(RenderOutcome a, RenderOutcome b, double pixelRatio) {
  final pa = a.pixels, pb = b.pixels;
  if ((pa == null) != (pb == null)) {
    return 'rendered differently twice: one render captured nothing';
  }
  if (pa != null && pb != null) {
    if (pa.width != pb.width || pa.height != pb.height) {
      return 'rendered differently twice: ${pa.width}×${pa.height} then ${pb.width}×${pb.height}';
    }
    final region = pa.diffBounds(pb, pixelRatio);
    if (region != null) {
      final culprit = a.tree?.deepestContaining(region);
      return 'rendered differently twice in ${_rect(region)}; '
          'culprit: ${culprit == null ? 'no recorded widget holds it' : _node(culprit)}';
    }
  }
  final ta = a.tree, tb = b.tree;
  if (ta != null && tb != null) {
    final na = ta.nodes, nb = tb.nodes;
    for (var i = 0; i < na.length || i < nb.length; i++) {
      if (i >= na.length || i >= nb.length) {
        final extra = i < na.length ? na[i] : nb[i];
        return 'recorded different widgets twice: only one render has node $i, ${_node(extra)}';
      }
      final x = na[i].toJson(), y = nb[i].toJson();
      final fields = {...x.keys, ...y.keys}
          .where((f) => jsonEncode(x[f]) != jsonEncode(y[f]))
          .map((f) => '$f ${jsonEncode(x[f])} then ${jsonEncode(y[f])}')
          .toList();
      if (fields.isNotEmpty) {
        return 'recorded different widgets twice at ${_node(na[i])}: ${fields.join('; ')}';
      }
    }
  }
  // How far the content goes on below is what a next page is planned from (DESIGN D25): a
  // screen whose end moves between two renders would page differently each time.
  if (a.below != b.below) {
    return 'measured different content below the view twice: ${a.below} then ${b.below} '
        'logical pixels';
  }
  // What can be tapped comes from the semantics, not the widget tree, so a label or an action
  // that changes between builds shows in neither of the comparisons above. A tap is followed on
  // the first render's targets (DESIGN D21), so they must be the targets every render has.
  // Not compared: where each tap leads, which is followed once (HotspotExplorer).
  if ((a.targets, b.targets) case (final xa?, final xb?)) {
    for (var i = 0; i < xa.length || i < xb.length; i++) {
      if (i >= xa.length || i >= xb.length) {
        final extra = i < xa.length ? xa[i] : xb[i];
        return 'found different things to tap twice: only one render has ${_target(extra)}';
      }
      if (_target(xa[i]) != _target(xb[i])) {
        return 'found different things to tap twice: ${_target(xa[i])} then ${_target(xb[i])}';
      }
    }
  }
  return null;
}

String _target(TapTarget t) =>
    '${t.id} at ${_rect(t.rect)}${t.label == null ? '' : ' "${t.label}"'}';

/// What a round of [host] supplies, from the registry in `galley_core` (docs/proposals/
/// open-round-format.md § 3.2), for its `round.json`.
///
/// Every round has a tree with creation locations, keys, the semantics digest, its taps and a
/// fake clock. After-taps and scroll pages are named only when [host] asks for them, so a
/// canvas can tell "this round did not capture them" from "this app has none". Rejected:
/// naming them whenever the producer could, which says nothing about a round whose host turned
/// them off.
@visibleForTesting
Set<String> flutterCapabilities(GalleyHost host) => {
  Capability.tree,
  Capability.sourceLocation,
  Capability.keys,
  Capability.a11y,
  Capability.hotspots,
  Capability.fakeTime,
  // Claimed when any scenario captures them, not by the host's depth alone: a scenario's own
  // depth can be 0 under a host's 1, or 1 under a host's 0. A round some of whose scenarios
  // capture none still claims it, and `pack --check` only refuses a frame that shows an
  // after-state without the claim, never a claim on frames that have none.
  if (host.scenarios.any((s) => host.afterTapDepthFor(s) > 0)) Capability.afterTap,
  if (host.scrollPages > 0) Capability.scrollPages,
};

/// Which of the host's frames this run set out to render.
///
/// `flutter test --name` / `--plain-name` filters after `galley()` has declared every frame, so
/// the host's plan is not what a filtered run planned. Counting it as such made a run asked for
/// one scenario say "13 of 15 planned frames" and read as 2 frames lost, when nothing failed. A
/// frame is *selected* once its test body begins; one whose body never ran was left out by the
/// filter. Counting by start, not by record, keeps a frame that began and wrote nothing missing:
/// counting records would make `planned` equal `rendered` and hide it. The after-states and pages
/// are added only by the frames that ran, so a filtered frame's are not counted either.
@visibleForTesting
class FrameTally {
  /// A tally for a host that plans [hostPlanned] frames.
  FrameTally({required this.hostPlanned});

  /// Every frame the host plans, filtered or not.
  final int hostPlanned;

  int _selected = 0;
  int _captured = 0;

  /// The frames whose test began.
  int get selected => _selected;

  /// The frames the test filter left out.
  int get filteredOut => hostPlanned - _selected;

  /// The frames this run set out to render: those selected, and what they captured beyond them.
  int get planned => _selected + _captured;

  /// A frame's test began.
  void started() => _selected++;

  /// A started frame captured [n] after-states and pages beyond itself.
  void captured(int n) => _captured += n;

  /// The line closing the round, for the [records] written.
  String summaryOf(Directory? out, List<FrameRecord> records) => summary(
    out: out,
    planned: planned,
    filteredOut: filteredOut,
    hostPlanned: hostPlanned,
    rendered: records.length,
    errors: records.where((r) => r.status == FrameStatus.error).length,
  );

  /// The index of the round: [records] listed, and the frames this run set out to render.
  RoundManifest manifestOf(List<FrameRecord> records) => RoundManifest(
    frames: [for (final r in records) 'records/${fileName(r.key)}.json'],
    planned: planned,
  );
}

/// The line printed at the end of a round: how many frames rendered, and where they went.
///
/// [planned] is the frames whose tests began and what they captured (see [FrameTally]);
/// [rendered] is below it only for frames that began and wrote no record. A positive
/// [filteredOut] says how many of the [hostPlanned] frames the test filter left out, so a
/// filtered run does not read as one that lost frames.
@visibleForTesting
String summary({
  required Directory? out,
  required int planned,
  int filteredOut = 0,
  int? hostPlanned,
  required int rendered,
  required int errors,
}) {
  final counts = '$rendered of $planned planned frames ($errors errors)';
  final filter = filteredOut > 0
      ? "; $filteredOut of the host's $hostPlanned were left out by the test filter"
      : '';
  if (out == null) {
    return 'Galley: rendered $counts twice and wrote nothing: GALLEY_OUT is not set. '
        'Add --dart-define=GALLEY_OUT=<dir> to keep the round$filter.';
  }
  return 'Galley: wrote $counts to ${out.path}$filter';
}

/// The failure message of an error frame: every fact a reader needs to find it, in one place.
@visibleForTesting
String headline(FrameRecord r) => [
  'Galley frame ${r.key} is an error',
  '  scenario: ${r.scenario}',
  '  expected: ${r.uri}',
  '  landed:   ${r.landing}',
  '  device:   ${r.device.name} (${r.device.provenance.name})',
  for (final e in r.errors) '  error: ${e.replaceAll('\n', '\n         ')}',
].join('\n');

/// The file name of [key]'s files: its canonical form with `;` as `,`. A `;` is safe in a file
/// name but not in a shell or a uri. Ids never hold a `,`, so this is reversible.
@visibleForTesting
String fileName(FrameKey key) => key.toString().replaceAll(';', ',');

String _rect(LogicalRect r) =>
    '(${r.left.toStringAsFixed(1)}, ${r.top.toStringAsFixed(1)}) '
    '${r.width.toStringAsFixed(1)}×${r.height.toStringAsFixed(1)}';

String _node(WidgetNode n) => '$n${n.location == null ? '' : ' (${n.location})'}';

Directory? _outDir() {
  const path = String.fromEnvironment('GALLEY_OUT');
  return path.isEmpty ? null : Directory(path);
}
