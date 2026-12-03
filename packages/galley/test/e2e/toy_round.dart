// Not a `_test.dart` file: `flutter test` does not pick it up on its own. packer_test.dart runs
// it as a child process with GALLEY_OUT set, and reads what it wrote.
import 'package:material_ui/material_ui.dart';
import 'package:galley/galley.dart';

import '../support/toy_app.dart';

class ToyRoundHost extends GalleyHost {
  const ToyRoundHost();

  @override
  List<GalleyScenario> get scenarios => [
    GalleyScenario('base', screens: [Uri.parse('/home'), Uri.parse('/img')]),
    GalleyScenario('drifty', screens: [Uri.parse('/drift')]),
    GalleyScenario('murmuring', screens: [Uri.parse('/murmur')]),
    GalleyScenario('leaving', screens: [Uri.parse('/leaving')]),
    GalleyScenario('opening', screens: [Uri.parse('/opening')]),
    GalleyScenario('long', screens: [Uri.parse('/long')]),
    // Its review screen is in no scenario: only the draft's "Review" opens it (DESIGN D26).
    GalleyScenario('draft', screens: [Uri.parse('/draft')]),
  ];

  @override
  Map<Uri, String> get screenNames => {Uri.parse('/home'): 'Home'};

  @override
  GalleyAxes get axes => GalleyAxes(textScales: [1.0], brightness: [Brightness.light]);

  @override
  List<String> get sourceRoots => const ['test/support'];

  // Two taps deep: the opening panel's pick is captured once, and its next pick only said.
  @override
  int get afterTapDepth => 2;

  // One page below the fold (DESIGN D25): the long list's foot, where its "Open" button is.
  @override
  int get scrollPages => 1;

  // The review shows a draft built in memory, which no uri carries (DESIGN D26).
  @override
  bool opensByTapOnly(Uri uri) => uri.path == '/review';

  @override
  Future<Widget> mount(GalleyFrame frame) async => ToyApp(
    opening: frame.uri,
    screens: {
      '/img': (_) => Image.network('https://example.invalid/item.jpg', width: 80, height: 80),
      '/drift': (_) => const DriftingLabel(),
      '/murmur': (_) => const MurmuringLabel(),
      '/leaving': (_) => const ThrowsOnLeaving(),
      '/opening': (_) => const OpeningScreen(),
      '/long': (_) => const LongScreen(rows: 20, ask: false, tail: 20),
      '/draft': (_) => const DraftScreen(),
      '/review': (_) => const ReviewScreen(),
    },
  );
}

void main() => galley(const ToyRoundHost());
