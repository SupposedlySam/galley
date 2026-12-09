import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley/src/axes.dart';
import 'package:galley_core/galley_core.dart';

import 'support/toy_app.dart';

// Outside test/support on purpose: the toy app's source roots are test/support, and the host is
// not the app. ToyApp, constructed here, must not be recorded as an app widget.

/// A host whose mount is the toy app, with screens a test adds.
class ToyHost extends GalleyHost {
  ToyHost({this.screens = const {}, this.arrival, this.bare});

  final Map<String, WidgetBuilder> screens;
  final Future<void> Function(WidgetTester tester)? arrival;

  /// When set, mount this instead of the router app.
  final Widget? bare;

  int mounts = 0;

  @override
  List<GalleyScenario> get scenarios => [
    GalleyScenario('base', screens: [Uri.parse('/home')]),
  ];

  @override
  List<String> get sourceRoots => const ['test/support'];

  @override
  Future<Widget> mount(GalleyFrame frame) async {
    mounts++;
    return bare ?? ToyApp(opening: frame.uri, screens: screens);
  }

  @override
  Future<void> arrive(WidgetTester tester, GalleyFrame frame) async => arrival?.call(tester);
}

// iOS as well as Android, so a test can change platform.
final toyAxes = BuiltInAxes(
  GalleyAxes(platforms: const [TargetPlatform.android, TargetPlatform.iOS]),
);

GalleyFrame toyFrame(
  String path, {
  String device = 'pixel-7',
  String scale = '1.0',
  String platform = 'android',
}) => GalleyFrame(
  key: FrameKey({
    'scenario': 'base',
    'screen': 'x',
    'device': device,
    'text-scale': scale,
    'brightness': 'light',
    'platform': platform,
    'locale': 'en',
  }),
  scenario: GalleyScenario('base', screens: [Uri.parse(path)]),
  uri: Uri.parse(path),
  essential: true,
);

/// This package's root: where `flutter test` runs.
String packageRoot() => Uri.base.toFilePath().replaceAll(RegExp(r'/$'), '');

/// A host with two scenarios on the shell screen, "shell" and "plain", that differ in what their
/// taps capture, by name.
class PerScenarioHost extends ToyHost {
  PerScenarioHost({this.hostDepth = 1, this.depths = const {}, this.scopes = const {}})
    : super(screens: {'/shell': (_) => const ShellScreen()});

  final int hostDepth;
  final Map<String, int> depths;

  @override
  int get afterTapDepth => hostDepth;
  final Map<String, Key> scopes;

  @override
  List<GalleyScenario> get scenarios => [
    GalleyScenario('shell', screens: [Uri.parse('/shell')]),
    GalleyScenario('plain', screens: [Uri.parse('/shell')]),
  ];

  @override
  int afterTapDepthFor(GalleyScenario scenario) => depths[scenario.name] ?? afterTapDepth;

  @override
  Key? afterTapScopeFor(GalleyScenario scenario) => scopes[scenario.name];
}

/// [toyFrame] in the scenario [name], on the shell screen.
GalleyFrame shellFrame(String name) {
  final base = toyFrame('/shell');
  return GalleyFrame(
    key: FrameKey({...base.key.values, 'scenario': name}),
    scenario: GalleyScenario(name, screens: [Uri.parse('/shell')]),
    uri: base.uri,
    essential: true,
  );
}
