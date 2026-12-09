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

  /// What a tap carried to the screen it went to, in memory: no uri holds it (DESIGN D26).
  Object? carried;

  /// Goes to [uri], as a tap in the app would, carrying [carried] there.
  void go(Uri uri, {Object? carried}) {
    _current = uri;
    this.carried = carried;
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

/// Draws the same pixels every time, and tells a screen reader how many times it has been
/// built in this process: two renders of one frame read differently where no pixel shows, so
/// the frame keeps no digest of its semantics (DESIGN D37).
class MurmuringLabel extends StatelessWidget {
  const MurmuringLabel({super.key});

  static int _builds = 0;

  @override
  Widget build(BuildContext context) {
    _builds++;
    return Scaffold(
      body: Center(
        child: Semantics(value: 'built $_builds times', child: const Text('Murmur')),
      ),
    );
  }
}

/// A feature inside an app shell: the shell's chrome (a header button that changes the screen
/// in place, a tab that goes elsewhere) outside [feature], and the feature's own button inside.
class ShellScreen extends StatefulWidget {
  const ShellScreen({super.key});

  /// What a host names as the subtree whose taps are captured.
  static const feature = ValueKey('feature');

  @override
  State<ShellScreen> createState() => _ShellScreenState();
}

class _ShellScreenState extends State<ShellScreen> {
  var _header = 0;
  var _count = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          ElevatedButton(
            onPressed: () => setState(() => _header++),
            child: Text('Header $_header'),
          ),
          KeyedSubtree(
            key: ShellScreen.feature,
            child: ElevatedButton(
              onPressed: () => setState(() => _count++),
              child: Text('Feature $_count'),
            ),
          ),
          ElevatedButton(
            onPressed: () =>
                (Router.of(context).routerDelegate as ToyDelegate).go(Uri.parse('/home')),
            child: const Text('Tab'),
          ),
        ],
      ),
    ),
  );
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

/// Buttons whose handlers await, as one that starts a flow does: "Join" throws once its await
/// is over, out of the tap's own call, and "Wait" does nothing after its own.
class AwaitScreen extends StatelessWidget {
  const AwaitScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          ElevatedButton(
            onPressed: () async {
              await Future<void>.delayed(const Duration(milliseconds: 20));
              throw StateError('the join flow failed');
            },
            child: const Text('Join'),
          ),
          ElevatedButton(
            onPressed: () async => Future<void>.delayed(const Duration(milliseconds: 20)),
            child: const Text('Wait'),
          ),
        ],
      ),
    ),
  );
}

/// A button whose handler throws [after] its tap: after a follow of it has settled and ended.
///
/// [spinning] adds a spinner, so every settle runs out its budget, and a second button,
/// "Idle", followed after "Later": its settle moves time on past [after], and the handler's
/// timer fires there, in a follow it is not part of.
class LateThrowScreen extends StatelessWidget {
  const LateThrowScreen({
    super.key,
    this.after = const Duration(minutes: 1),
    this.spinning = false,
  });

  final Duration after;
  final bool spinning;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          ElevatedButton(
            onPressed: () async {
              await Future<void>.delayed(after);
              throw StateError('the late flow failed');
            },
            child: const Text('Later'),
          ),
          if (spinning) ...[
            ElevatedButton(onPressed: () {}, child: const Text('Idle')),
            const CircularProgressIndicator(),
          ],
        ],
      ),
    ),
  );
}

/// A button that changes only a colour: the app's widgets are the same after its tap, and only
/// the pixels say it changed the screen.
class ShadeScreen extends StatefulWidget {
  const ShadeScreen({super.key});

  @override
  State<ShadeScreen> createState() => _ShadeScreenState();
}

class _ShadeScreenState extends State<ShadeScreen> {
  var _dark = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          TextButton(onPressed: () => setState(() => _dark = !_dark), child: const Text('Shade')),
          SizedBox(
            width: 80,
            height: 80,
            child: ColoredBox(color: _dark ? const Color(0xFF222222) : const Color(0xFFDDDDDD)),
          ),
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
/// adopting app's "Change the plan" row does.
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
/// app's screens, so the view clips the content where the bar is. A child of the bar pokes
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

/// A screen longer than its view (DESIGN D25): an app bar over a list of 30 rows, 56 logical
/// pixels each, and at the foot a button that opens a panel in place, out of view until the
/// list is scrolled to its end.
class LongScreen extends StatefulWidget {
  const LongScreen({this.rows = 30, this.ask = true, this.tail = 0, super.key});

  final int rows;

  /// Rows after the "Open" button, so that a page can show it with more below still.
  final int tail;

  /// Whether an "Ask" button at the head opens a dialog.
  final bool ask;

  @override
  State<LongScreen> createState() => _LongScreenState();
}

class _LongScreenState extends State<LongScreen> {
  var _open = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Long')),
    body: ListView(
      children: [
        if (widget.ask)
          ElevatedButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => const AlertDialog(content: Text('Sure?')),
            ),
            child: const Text('Ask'),
          ),
        for (var i = 0; i < widget.rows; i++) SizedBox(height: 56, child: Text('Item $i')),
        ElevatedButton(onPressed: () => setState(() => _open = true), child: const Text('Open')),
        if (_open) const SizedBox(height: 56, child: Text('Opened at the foot')),
        for (var i = 0; i < widget.tail; i++) SizedBox(height: 56, child: Text('Tail $i')),
      ],
    ),
  );
}

/// A long list of rows, each a button from one place in the source that goes to a uri of its
/// own. A target's id numbers the buttons from that place that are in view, so on a page
/// (DESIGN D25) the same id is another row on a view of another height.
class DoorRowsScreen extends StatelessWidget {
  const DoorRowsScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: ListView(
      children: [
        for (var i = 0; i < 60; i++)
          SizedBox(
            height: 56,
            child: TextButton(
              onPressed: () =>
                  (Router.of(context).routerDelegate as ToyDelegate).go(Uri.parse('/row/$i')),
              child: Text('Row $i'),
            ),
          ),
      ],
    ),
  );
}

/// A short list over a long one, side by side in a column (DESIGN D25): the short one is first
/// in the tree and can scroll too, and the long one is the screen's main scroll view.
class SplitScreen extends StatelessWidget {
  const SplitScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        SizedBox(
          height: 112,
          child: ListView(
            children: [for (var i = 0; i < 10; i++) SizedBox(height: 56, child: Text('Chip $i'))],
          ),
        ),
        Expanded(
          child: ListView(
            children: [for (var i = 0; i < 40; i++) SizedBox(height: 56, child: Text('Row $i'))],
          ),
        ),
      ],
    ),
  );
}

/// A draft built in memory, as the first adopting app's recipe editor builds one: a strength
/// chosen in place, and "Review" taking the draft to [ReviewScreen], which only that tap opens
/// (DESIGN D26). Opened again with a draft carried back, it shows that draft.
class DraftScreen extends StatefulWidget {
  const DraftScreen({super.key});

  @override
  State<DraftScreen> createState() => _DraftScreenState();
}

class _DraftScreenState extends State<DraftScreen> {
  late var _strength =
      (Router.of(context).routerDelegate as ToyDelegate).carried as String? ?? 'Mild';

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          Text('Draft: $_strength'),
          TextButton(
            onPressed: () => setState(() => _strength = 'Strong'),
            child: const Text('Strong'),
          ),
          ElevatedButton(
            onPressed: () => (Router.of(context).routerDelegate as ToyDelegate).go(
              Uri.parse('/review'),
              carried: _strength,
            ),
            child: const Text('Review'),
          ),
        ],
      ),
    ),
  );
}

/// The draft [DraftScreen] carried here, with a way back to it ("Edit"), one to a fresh draft
/// ("Start over"), a change in place ("Save") and a way out ("Done"). Opened at its uri, with nothing carried, it throws, as
/// a screen that reads state no uri holds does.
class ReviewScreen extends StatefulWidget {
  const ReviewScreen({super.key});

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  var _saved = false;

  @override
  Widget build(BuildContext context) {
    final delegate = Router.of(context).routerDelegate as ToyDelegate;
    final draft = delegate.carried as String? ?? (throw StateError('nothing to review'));
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Text(_saved ? 'Saved: $draft' : 'Review: $draft'),
            TextButton(
              onPressed: () => delegate.go(Uri.parse('/draft'), carried: draft),
              child: const Text('Edit'),
            ),
            TextButton(onPressed: () => setState(() => _saved = true), child: const Text('Save')),
            // To the draft screen with nothing carried: a fresh draft, not the one reviewed.
            TextButton(
              onPressed: () => delegate.go(Uri.parse('/draft')),
              child: const Text('Start over'),
            ),
            TextButton(onPressed: () => delegate.go(Uri.parse('/home')), child: const Text('Done')),
          ],
        ),
      ),
    );
  }
}
