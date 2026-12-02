// Not a `_test.dart` file: packer_test.dart runs it as a child process with GALLEY_OUT set, and
// reads what it wrote (DESIGN D28).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:galley/galley.dart';

import '../support/toy_app.dart';

/// A host whose own code throws while the draft's taps are followed, an app that throws after a
/// follow is over, and a round whose tests flutter_test would stop after a millisecond.
class ThrewRoundHost extends GalleyHost {
  const ThrewRoundHost();

  // The draft first, so the frames after the one that throws show the round goes on.
  @override
  List<GalleyScenario> get scenarios => [
    GalleyScenario('draft', screens: [Uri.parse('/draft')]),
    GalleyScenario('opening', screens: [Uri.parse('/opening')]),
    GalleyScenario('late', screens: [Uri.parse('/late')]),
  ];

  @override
  GalleyAxes get axes => GalleyAxes(textScales: [1.0], brightness: [Brightness.light]);

  @override
  List<String> get sourceRoots => const ['test/support'];

  // Asked of the draft's "Review" as its taps are followed, outside anything Galley catches.
  @override
  bool opensByTapOnly(Uri uri) =>
      uri.path == '/review' ? throw StateError('the host could not say') : false;

  @override
  Future<Widget> mount(GalleyFrame frame) async => ToyApp(
    opening: frame.uri,
    screens: {
      '/opening': (_) => const OpeningScreen(),
      '/draft': (_) => const DraftScreen(),
      '/review': (_) => const ReviewScreen(),
      // Its "Later" throws five seconds after its tap: once its follow is over, in the settle
      // of the next follow, which runs out a ten-second budget on the spinner (DESIGN D31).
      '/late': (_) => const LateThrowScreen(after: Duration(seconds: 5), spinning: true),
    },
  );
}

void main() {
  // Every frame's test takes longer than this: a test that kept flutter_test's limit would be
  // stopped, and would stop the ones after it.
  (TestWidgetsFlutterBinding.ensureInitialized() as AutomatedTestWidgetsFlutterBinding)
      .defaultTestTimeout = const Timeout(
    Duration(milliseconds: 1),
  );
  galley(const ThrewRoundHost());
}
