import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley_core/galley_core.dart';

import 'host.dart';
import 'hotspots.dart';
import 'render.dart';

/// Taps every target of a frame and records where each tap went (DESIGN D21).
///
/// **Once per screen, not once per frame.** A screen has a frame for each device, text scale,
/// theme and language the planner chose, and each tap costs a fresh mount of the app. So a
/// target's lead is kept by its screen (scenario, screen, variant, platform) and its
/// [TapTarget.id], and every other frame of that screen reuses it. Platform is part of the
/// screen because it changes what a tap does: page transitions and adaptive widgets differ.
/// Device, text scale, theme and language are assumed not to. Not checked: a screen whose
/// button leads elsewhere only in one language would show the first lead found.
///
/// **At most [limit] per frame.** A long list of tappable rows costs one mount each. The rest
/// are recorded as [LeadUnknown] saying so, never left out: a reviewer must see that the
/// preview stops there, not that the rows do nothing.
///
/// **A change in place names where it is captured** (DESIGN D23), up to [depth] taps deep:
/// each [ChangesHere] on a screen fewer than [depth] taps deep is [ChangesHere.captured] with
/// the key of the screen after it ([FrameKey.afterTap] of [afterOf] its id), and the packer
/// renders that frame. Deeper, it is a [ChangesHere] not captured, which the canvas says.
/// The depth is the scenario's own ([depthFor]) when the host sets one, else [depth]. A tap
/// outside the scenario's [GalleyHost.afterTapScopeFor] is followed and is a lead not captured, as one deeper is, so
/// a tap left alone is never read as a tap that does nothing.
///
/// **So does a tap to a screen only a tap opens** (DESIGN D26): a [LeadsTo] whose uri
/// [opensByTapOnly] says no uri opens with its state, within the same [depth], is
/// [LeadsTo.captured] with the key of the screen after it, as a change in place is.
final class HotspotExplorer {
  /// An explorer that follows targets with [renderer], at most [limit] per frame, naming
  /// after-states up to [depth] taps deep, and the screens [opensByTapOnly] names among them.
  /// Throws an [ArgumentError] for a negative [depth].
  HotspotExplorer(
    this.renderer, {
    this.limit = defaultLimit,
    this.depth = 1,
    this.depthFor,
    this.opensByTapOnly = _noUri,
  }) {
    if (depth < 0) throw ArgumentError.value(depth, 'depth', 'must not be negative');
  }

  /// How many taps deep a change in place names the frame it is captured in: 0 for none, 1 for
  /// the changes of a screen as the app opens it ([GalleyHost.afterTapDepth]).
  ///
  /// The bound on a round: a chain of taps that each change the screen (a form's choices one
  /// after another) runs on for as many taps as it has, and each frame of it costs two renders
  /// and a follow of each of its taps. Rejected: a budget of frames per round, which would
  /// capture the first screens in the planner's order deeply and the last not at all, and
  /// change which with every screen added.
  final int depth;

  /// How many taps deep a scenario captures, when it is not [depth] for every scenario
  /// ([GalleyHost.afterTapDepthFor]).
  final int Function(GalleyScenario scenario)? depthFor;

  /// How many taps deep [frame]'s scenario captures: [depthFor] its scenario, else [depth].
  int depthOf(GalleyFrame frame) {
    final own = depthFor?.call(frame.scenario) ?? depth;
    if (own < 0) throw ArgumentError.value(own, 'depth', 'must not be negative');
    return own;
  }

  /// Whether a screen is one only a tap opens ([GalleyHost.opensByTapOnly]).
  final bool Function(Uri uri) opensByTapOnly;

  static bool _noUri(Uri uri) => false;

  /// What a tap on the target [id] adds to a chain of taps ([FrameKey.afterTap]): the first 16
  /// hex digits of the SHA-256 of [id]. One tap deep, it is the [FrameKey.afterAxis] value.
  ///
  /// Of the id, so it is the same on every frame of the screen and in every round the id is,
  /// and a mark on an after-state carries forward as any mark does. Hashed, because an id is a
  /// source location (`lib/home.dart:40:12#0`) whose `:`, `/` and `#` a key cannot hold.
  /// Rejected: escaping those characters, whose result can collide with another path spelt
  /// with the escape, and runs to a hundred characters in every file name of the round.
  /// Sixty-four bits: two of a screen's taps sharing one is not a chance worth a check.
  static String afterOf(String id) => '${sha256.convert(utf8.encode(id))}'.substring(0, 16);

  /// Forty: a screen's buttons, tabs and the first rows of a list.
  static const defaultLimit = 40;

  /// Opens frames and taps.
  final FrameRenderer renderer;

  /// How many targets of one frame are followed.
  final int limit;

  final _leads = <String, Lead>{};

  /// The hotspots of [frame], whose [targets] a render found: each with where its tap leads.
  ///
  /// With [after], the ids of taps in order, the targets are of the screen after those taps
  /// (DESIGN D23), and are followed from there ([FrameRenderer.follow]). Its screen is another
  /// than the frame's, so a tap is followed once for each, and a change in place there is named
  /// as captured while [after] is shorter than [depth].
  ///
  /// With [page], the screen is scrolled that many pages down first (DESIGN D25), and is
  /// another screen to explore once, as a screen after a tap is.
  ///
  /// Leaves nothing mounted.
  Future<List<Hotspot>> explore(
    WidgetTester tester,
    GalleyFrame frame,
    List<TapTarget> targets, {
    int page = 0,
    List<String> after = const [],
  }) async {
    final here = keyOf(frame.key, page: page, taps: after);
    final screen = screenOf(here);
    final hotspots = <Hotspot>[];
    for (final (i, target) in targets.indexed) {
      if (i >= limit) {
        hotspots.add(
          target.leading(LeadUnknown('not explored: a frame explores its first $limit targets')),
        );
        continue;
      }
      final cached = '$screen|${target.id}';
      var lead = _leads[cached];
      if (lead == null) {
        lead = await renderer.follow(tester, frame, target, page: page, after: after);
        final down = await FrameRenderer.unmount(tester);
        // Where the tap went is not known to be a place the app can be left: a reviewer who
        // follows it would land on a screen that throws as it goes. Said, with where it went.
        if (down.isNotEmpty) {
          lead = LeadUnknown('${_reached(lead)}taking the app down after threw: ${down.first}');
        }
        // Followed whatever the scope, so a tap left alone says where it went; only the frame
        // after it is not planned. Rejected: not following it, which would say "unknown" of
        // every tab a reviewer can see leads somewhere.
        if (after.length < depthOf(frame) && target.inScope) {
          lead = _captured(lead, here.afterTap(afterOf(target.id)));
        }
        _leads[cached] = lead;
      }
      hotspots.add(target.leading(lead));
    }
    return hotspots;
  }

  /// The key of [frame]'s screen scrolled [page] pages down, then after [taps], the ids of
  /// targets tapped in order: what the packer keys that capture by, and what the explorer
  /// names a change in place on it from. A page before any tap (DESIGN D25).
  static FrameKey keyOf(FrameKey frame, {int page = 0, List<String> taps = const []}) =>
      taps.fold(frame.onPage(page), (key, id) => key.afterTap(afterOf(id)));

  /// [lead] naming the frame [next] it is captured in, when it is a lead whose screen after is
  /// captured: a change in place (D23), or a tap to a screen only a tap opens (D26).
  Lead _captured(Lead lead, FrameKey next) {
    final after = next[FrameKey.afterAxis]!;
    return switch (lead) {
      ChangesHere() => ChangesHere.captured(after),
      LeadsTo(:final uri) when opensByTapOnly(uri) => LeadsTo.captured(uri, after),
      _ => lead,
    };
  }

  static String _reached(Lead lead) => switch (lead) {
    LeadsTo(:final uri) => 'it went to $uri, and ',
    ChangesHere() => 'it changed the screen, and ',
    StaysHere() => 'it changed nothing, and ',
    GoesBack() => 'it went back to the screen before the tap, and ',
    LeadUnknown(:final reason) => '$reason; and ',
  };

  /// What a tap is explored once for: [key] without the axes a tap is assumed not to depend on.
  ///
  /// **On a page, only without brightness** (DESIGN D30). A target's id numbers the targets
  /// from one place in the source that are in view ([HotspotFinder.find]). As the app opens, the
  /// view starts at the top on every device, so `#1` is the same row on each. A page is scrolled
  /// by a share of the view's own height, and how far down that reaches depends on the device,
  /// the text scale and the language. There, one id is another row on each, and a lead kept by
  /// id was another row's. Observed on the first adopting app: 37 frames after a tap on a page,
  /// all on its smallest phone at its largest text, each captured as a change in place and each
  /// landing at its row's own screen when rendered.
  ///
  /// Rejected: keying a lead by the target's label as well. Two rows can share a label ("Edit"
  /// on each card) and lead to different places, so a label does not name a row either.
  /// Rejected: numbering targets from the top of the list rather than of the view. A lazy list
  /// has not built the rows above the view, so there is no top to count from.
  static FrameKey screenOf(FrameKey key) {
    final shared = key.page == 0 ? _tapIndependent : _pageTapIndependent;
    return FrameKey({
      for (final MapEntry(:key, :value) in key.values.entries)
        if (!shared.contains(key)) key: value,
    });
  }

  static const _tapIndependent = {'device', 'text-scale', 'brightness', 'locale'};

  /// The axes that change only colours, not what a page has in view.
  static const _pageTapIndependent = {'brightness'};
}
