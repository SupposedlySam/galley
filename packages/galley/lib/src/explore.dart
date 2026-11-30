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
final class HotspotExplorer {
  /// An explorer that follows targets with [renderer], at most [limit] per frame.
  HotspotExplorer(this.renderer, {this.limit = defaultLimit});

  /// Forty: a screen's buttons, tabs and the first rows of a list.
  static const defaultLimit = 40;

  /// Opens frames and taps.
  final FrameRenderer renderer;

  /// How many targets of one frame are followed.
  final int limit;

  final _leads = <String, Lead>{};

  /// The hotspots of [frame], whose [targets] a render found: each with where its tap leads.
  ///
  /// Leaves nothing mounted.
  Future<List<Hotspot>> explore(
    WidgetTester tester,
    GalleyFrame frame,
    List<TapTarget> targets,
  ) async {
    final screen = screenOf(frame.key);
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
        lead = await renderer.follow(tester, frame, target);
        final down = await FrameRenderer.unmount(tester);
        // Where the tap went is not known to be a place the app can be left: a reviewer who
        // follows it would land on a screen that throws as it goes. Said, with where it went.
        if (down.isNotEmpty) {
          lead = LeadUnknown('${_reached(lead)}taking the app down after threw: ${down.first}');
        }
        _leads[cached] = lead;
      }
      hotspots.add(target.leading(lead));
    }
    return hotspots;
  }

  static String _reached(Lead lead) => switch (lead) {
    LeadsTo(:final uri) => 'it went to $uri, and ',
    ChangesHere() => 'it changed the screen, and ',
    StaysHere() => 'it changed nothing, and ',
    LeadUnknown(:final reason) => '$reason; and ',
  };

  /// What a tap is explored once for: [key] without the axes a tap is assumed not to depend on.
  static FrameKey screenOf(FrameKey key) => FrameKey({
    for (final MapEntry(:key, :value) in key.values.entries)
      if (!_tapIndependent.contains(key)) key: value,
  });

  static const _tapIndependent = {'device', 'text-scale', 'brightness', 'locale'};
}
