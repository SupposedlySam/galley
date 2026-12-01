import 'package:material_ui/material_ui.dart';

/// A tiny router app for Galley's own tests: a uri in, a screen out, and a router Galley can
/// read the landing from. It is built the way a typical router app is: `MaterialApp.router`
/// over a delegate whose configuration is a [Uri].
class ToyApp extends StatefulWidget {
  const ToyApp({required this.opening, this.screens = const {}, super.key});

  final Uri opening;

  /// Extra screens by path, for tests that need a misbehaving one.
  final Map<String, WidgetBuilder> screens;

  @override
  State<ToyApp> createState() => _ToyAppState();
}

class _ToyAppState extends State<ToyApp> {
  late final _delegate = ToyDelegate(widget.screens);
  late final _provider = PlatformRouteInformationProvider(
    initialRouteInformation: RouteInformation(uri: widget.opening),
  );

  @override
  void dispose() {
    _delegate.dispose();
    _provider.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    debugShowCheckedModeBanner: false,
    routerDelegate: _delegate,
    routeInformationParser: const ToyParser(),
    routeInformationProvider: _provider,
  );
}

class ToyParser extends RouteInformationParser<Uri> {
  const ToyParser();

  @override
  Future<Uri> parseRouteInformation(RouteInformation routeInformation) async =>
      routeInformation.uri;

  @override
  RouteInformation restoreRouteInformation(Uri configuration) =>
      RouteInformation(uri: configuration);
}

class ToyDelegate extends RouterDelegate<Uri> with ChangeNotifier {
  ToyDelegate(this._extra);

  final Map<String, WidgetBuilder> _extra;
  Uri _current = Uri.parse('/');

  @override
  Uri get currentConfiguration => _current;

  /// Goes to [uri], as a tap in the app would.
  void go(Uri uri) {
    _current = uri;
    notifyListeners();
  }

  @override
  Future<void> setNewRoutePath(Uri configuration) async {
    // `/redirect` lands somewhere else, like an auth guard would.
    _current = configuration.path == '/redirect' ? Uri.parse('/home') : configuration;
    notifyListeners();
  }

  @override
  Future<bool> popRoute() async => false;

  @override
  Widget build(BuildContext context) {
    final extra = _extra[_current.path];
    return Navigator(
      pages: [
        MaterialPage<void>(
          key: ValueKey(_current.toString()),
          child: extra != null ? Builder(builder: extra) : HomeScreen(uri: _current),
        ),
      ],
      onDidRemovePage: (_) {},
    );
  }
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({required this.uri, super.key});

  final Uri uri;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          Text('at ${uri.path}', key: const ValueKey('where')),
          const SizedBox(height: 8),
          ElevatedButton(onPressed: () {}, child: const Text('Go')),
        ],
      ),
    ),
  );
}

/// Shows how many times it has been built in this process. A fake shared between mounts, on
/// purpose: two renders of one frame show different numbers.
class DriftingLabel extends StatelessWidget {
  const DriftingLabel({super.key});

  static int _builds = 0;

  @override
  Widget build(BuildContext context) {
    _builds++;
    return Scaffold(
      body: Center(child: Text('build $_builds', key: const ValueKey('drift'))),
    );
  }
}

/// A screen of buttons, one for each thing a tap can do: go elsewhere, change this screen, do
/// nothing visible, throw, and one disabled.
class TapScreen extends StatefulWidget {
  const TapScreen({super.key});

  @override
  State<TapScreen> createState() => _TapScreenState();
}

class _TapScreenState extends State<TapScreen> {
  var _count = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          ElevatedButton(
            onPressed: () =>
                (Router.of(context).routerDelegate as ToyDelegate).go(Uri.parse('/home')),
            child: const Text('Next'),
          ),
          ElevatedButton(onPressed: () => setState(() => _count++), child: Text('Count $_count')),
          ElevatedButton(onPressed: () {}, child: const Text('Idle')),
          ElevatedButton(onPressed: () => throw StateError('boom'), child: const Text('Throw')),
          const ElevatedButton(onPressed: null, child: Text('Off')),
        ],
      ),
    ),
  );
}

/// A long list of tappable rows, each with a switch merged into it: more rows than the view
/// holds, so some are laid out in the list's cache extent, out of view.
class RowsScreen extends StatelessWidget {
  const RowsScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: ListView(
      children: [
        for (var i = 0; i < 40; i++)
          // A SwitchListTile merges its switch into the row, where a ListTile with a trailing
          // Switch does not: there the switch is a second target, as it is to a screen reader.
          SwitchListTile(title: Text('Row $i'), value: false, onChanged: (_) {}),
      ],
    ),
  );
}

/// A screen that throws as it is taken down, as one whose `dispose` touches something already
/// gone does. Flutter reports it while it finalizes the tree, after the frame has rendered.
class ThrowsOnLeaving extends StatefulWidget {
  const ThrowsOnLeaving({super.key});

  @override
  State<ThrowsOnLeaving> createState() => _ThrowsOnLeavingState();
}

class _ThrowsOnLeavingState extends State<ThrowsOnLeaving> {
  @override
  void dispose() {
    super.dispose();
    throw StateError('gone on leaving');
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: Text('leaving throws')));
}

/// A screen with one button, to [ThrowsOnLeaving] at `/leaving`.
class DoorScreen extends StatelessWidget {
  const DoorScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ElevatedButton(
        onPressed: () =>
            (Router.of(context).routerDelegate as ToyDelegate).go(Uri.parse('/leaving')),
        child: const Text('Leave'),
      ),
    ),
  );
}

/// A card whose text and button are merged into one node, as a card does that is not itself
/// tappable but holds a button: the node is the whole card, and the button, which carries its
/// tap, is low in it, away from the card's middle.
///
/// With a [gap] taller than the view, the card is in a scroll view and its button is out of
/// view.
class MergedCardScreen extends StatelessWidget {
  const MergedCardScreen({this.gap = 200, super.key});

  final double gap;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SingleChildScrollView(
      child: MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('My code'),
            SizedBox(height: gap),
            OutlinedButton(
              onPressed: () =>
                  (Router.of(context).routerDelegate as ToyDelegate).go(Uri.parse('/home')),
              child: const Text('Show it'),
            ),
          ],
        ),
      ),
    ),
  );
}

/// A button at the foot of the view that opens a part below it, out of view: what the first
/// adopting app's "Change the roast" row does.
class RevealBelowScreen extends StatefulWidget {
  const RevealBelowScreen({super.key});

  @override
  State<RevealBelowScreen> createState() => _RevealBelowScreenState();
}

class _RevealBelowScreenState extends State<RevealBelowScreen> {
  var _open = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: LayoutBuilder(
      builder: (context, view) => ListView(
        // No safe-area padding, so the button is where the spacer puts it: at the view's foot.
        padding: EdgeInsets.zero,
        children: [
          SizedBox(height: view.maxHeight - 48),
          TextButton(onPressed: () => setState(() => _open = !_open), child: const Text('More')),
          if (_open) const SizedBox(height: 100, child: Text('The part below')),
        ],
      ),
    ),
  );
}

/// A button that opens a panel as an animation, as the first adopting app's reveals do: what a
/// tap changes the screen to is only there once the animation has run. Opened, it offers a
/// pick that changes the screen again on every tap, as a form's choices do: a chain of taps
/// with no end, which only a depth bounds.
class OpeningScreen extends StatefulWidget {
  const OpeningScreen({super.key});

  @override
  State<OpeningScreen> createState() => _OpeningScreenState();
}

class _OpeningScreenState extends State<OpeningScreen> {
  var _open = false;
  var _picks = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          TextButton(onPressed: () => setState(() => _open = true), child: const Text('Open')),
          AnimatedContainer(
            duration: const Duration(milliseconds: 600),
            height: _open ? 200 : 0,
            width: double.infinity,
            child: const OpenedPanel(),
          ),
          if (_open)
            TextButton(onPressed: () => setState(() => _picks++), child: Text('Pick ($_picks)')),
        ],
      ),
    ),
  );
}

/// What [OpeningScreen] opens.
class OpenedPanel extends StatelessWidget {
  const OpenedPanel({super.key});

  @override
  Widget build(BuildContext context) => const ColoredBox(color: Color(0xFF3366CC));
}

/// A scroll view whose content runs on under a bar pinned below it, as on the first adopting
/// app's brew screen, so the view clips the content where the bar is. A child of the bar pokes
/// up out of it through a stack that does not clip, and is seen where it pokes.
class ClippedScreen extends StatelessWidget {
  const ClippedScreen({super.key});

  @override
  Widget build(BuildContext context) => const Directionality(
    textDirection: TextDirection.ltr,
    child: Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(key: ValueKey('top'), height: 100),
                SizedBox(key: ValueKey('runs under'), height: 2000),
                SizedBox(key: ValueKey('below'), height: 50),
              ],
            ),
          ),
        ),
        SizedBox(
          key: ValueKey('bar'),
          height: 60,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                top: -20,
                left: 0,
                child: SizedBox(key: ValueKey('pokes up'), width: 50, height: 40),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// A button that asks before it acts, in a dialog, as the first adopting app's "Skip this week"
/// does. The dialog's buttons are the taps of the screen after the first: one goes back to the
/// screen before it, one changes the screen to a third state, one leads elsewhere, and one
/// does nothing.
class AskingScreen extends StatefulWidget {
  const AskingScreen({super.key});

  @override
  State<AskingScreen> createState() => _AskingScreenState();
}

class _AskingScreenState extends State<AskingScreen> {
  var _skipped = false;

  void _ask() => showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Skip this week?'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog), child: const Text("Don't skip")),
        TextButton(
          onPressed: () {
            setState(() => _skipped = true);
            Navigator.pop(dialog);
          },
          child: const Text('Skip'),
        ),
        TextButton(
          onPressed: () =>
              (Router.of(context).routerDelegate as ToyDelegate).go(Uri.parse('/home')),
          child: const Text('Help'),
        ),
        TextButton(onPressed: () {}, child: const Text('Wait')),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          ElevatedButton(onPressed: _ask, child: const Text('Skip this week')),
          Text(_skipped ? 'Skipped' : 'Coming this week'),
        ],
      ),
    ),
  );
}
