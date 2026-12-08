import 'package:galley_core/galley_core.dart';

import 'axes.dart';
import 'host.dart';

/// The frames a round of [host] renders: its scenarios × screens as subjects, planned across the
/// built-in axes and the variant axis (DESIGN D2′, D9).
List<GalleyFrame> deriveFrames(GalleyHost host, BuiltInAxes builtIn) {
  final scenarios = host.scenarios;
  final shown = {for (final s in scenarios) ...s.screens};
  final names = host.screenNames;
  for (final MapEntry(key: uri, value: name) in names.entries) {
    if (!shown.contains(uri)) {
      throw ArgumentError('screenNames names $uri, which no scenario shows');
    }
    if (name.trim().isEmpty) throw ArgumentError('screenNames gives $uri a blank name');
  }
  return [
    for (final f in planScreens(
      scenarios: scenarios,
      axes: builtIn.frameAxes,
      variants: host.variants,
    ))
      GalleyFrame(
        key: f.key,
        scenario: f.scenario,
        uri: f.uri,
        variant: f.key['variant'],
        essential: f.essential,
        screenName: names[f.uri],
      ),
  ];
}
