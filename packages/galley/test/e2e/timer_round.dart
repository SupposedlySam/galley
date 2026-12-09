// Not a `_test.dart` file: timers_test.dart runs it as a child process, because a pending timer
// fails the test that leaves it, and a test cannot observe its own failure. GALLEY_TIMER names
// the TimerEnding of the one screen it renders.
import 'package:material_ui/material_ui.dart';
import 'package:galley/galley.dart';

import '../support/ticker_screen.dart';
import '../support/toy_app.dart';

class TimerRoundHost extends GalleyHost {
  const TimerRoundHost();

  @override
  List<GalleyScenario> get scenarios => [
    GalleyScenario('base', screens: [Uri.parse('/ticker')]),
  ];

  @override
  GalleyAxes get axes => GalleyAxes(textScales: [1.0], brightness: [Brightness.light]);

  @override
  List<String> get sourceRoots => const ['test/support'];

  @override
  Future<Widget> mount(GalleyFrame frame) async {
    const name = String.fromEnvironment('GALLEY_TIMER');
    final ending = TimerEnding.values.byName(name);
    return ToyApp(opening: frame.uri, screens: {'/ticker': (_) => TickerScreen(ending)});
  }
}

void main() => galley(const TimerRoundHost());
