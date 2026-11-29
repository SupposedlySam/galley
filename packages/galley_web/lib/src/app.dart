import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'board_view.dart';
import 'canvas_model.dart';
import 'canvas_view.dart';
import 'side_panel.dart';
import 'toolbar.dart';

/// The canvas: the latest round on a board, and a panel for comments and their threads.
class GalleyCanvasApp extends StatelessWidget {
  /// The canvas of [model].
  const GalleyCanvasApp({super.key, required this.model});

  /// What it shows.
  final CanvasModel model;

  @override
  Widget build(BuildContext context) => galleyApp(CanvasPage(model: model));
}

/// The canvas's app around [home]: its title and theme, the same for a galley on this machine
/// and one on a server.
///
/// Light, with white panels on a grey board and one blue for what is selected, as the design
/// tools reviewers work in are (DESIGN D20). Rejected: the dark theme it had, which put a
/// light app's screenshots on a near-black board and changed how their colours read.
Widget galleyApp(Widget home) => MaterialApp(
  title: 'Galley',
  debugShowCheckedModeBanner: false,
  // Roboto is bundled (fonts/), not fetched: the canvas loads nothing from outside the
  // machine it is served from (DESIGN D14), and on the web Flutter otherwise fetches Roboto
  // from Google's font CDN when a page first draws text.
  theme: ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: accent, primary: accent, surface: Colors.white),
    scaffoldBackgroundColor: Colors.white,
    dividerColor: const Color(0xFFE6E6E6),
    fontFamily: 'Roboto',
  ),
  home: home,
);

/// The one colour for what is selected, being written, or in hand.
const accent = Color(0xFF0D99FF);

/// The toolbar over the board beside the panel, or why there is nothing to show.
class CanvasPage extends StatefulWidget {
  /// The page for [model].
  const CanvasPage({super.key, required this.model});

  /// What it shows.
  final CanvasModel model;

  @override
  State<CanvasPage> createState() => _CanvasPageState();
}

class _CanvasPageState extends State<CanvasPage> {
  final _board = GlobalKey<BoardViewState>();
  final _view = CanvasView();
  final _transform = TransformationController();

  @override
  void initState() {
    super.initState();
    widget.model.load();
    // On the keyboard itself, not a Focus widget: once a field lets go of focus, the primary
    // focus is the route's scope, above any Focus this page could put round the board, so a
    // Focus here missed every key after the first comment was posted.
    HardwareKeyboard.instance.addHandler(_key);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    _view.dispose();
    _transform.dispose();
    super.dispose();
  }

  /// The canvas's shortcuts (DESIGN D20), Figma's where Figma has one: `V` and `C` for the
  /// tools, `Shift+C` for the pins, `Shift+1` to fit, `Shift+0` for 100%, `+` and `-` to zoom,
  /// and `Esc` to back out one step. Returns whether the key was the canvas's.
  bool _key(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted) return false;
    if (widget.model.state is! Shown || _typing()) return false;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed) return false;
    final shift = keys.isShiftPressed;
    final board = _board.currentState;
    final key = event.logicalKey;
    final physical = event.physicalKey;
    void Function()? act;
    if (key == LogicalKeyboardKey.escape) {
      act = _back;
    } else if (physical == PhysicalKeyboardKey.keyV && !shift) {
      act = () => _view.tool = CanvasTool.move;
    } else if (physical == PhysicalKeyboardKey.keyC) {
      act = shift ? () => _view.showPins = !_view.showPins : () => _view.tool = CanvasTool.comment;
    } else if (physical == PhysicalKeyboardKey.digit1 && shift) {
      act = board?.fit;
    } else if (physical == PhysicalKeyboardKey.digit0 && shift) {
      act = board == null ? null : () => board.zoomTo(1);
    } else if (physical == PhysicalKeyboardKey.equal || physical == PhysicalKeyboardKey.numpadAdd) {
      act = board == null ? null : () => board.zoomBy(1.25);
    } else if (physical == PhysicalKeyboardKey.minus ||
        physical == PhysicalKeyboardKey.numpadSubtract) {
      act = board == null ? null : () => board.zoomBy(1 / 1.25);
    }
    if (act == null) return false;
    act();
    return true;
  }

  /// Whether a field has the keyboard: then a `C` is a letter, not the Comment tool.
  static bool _typing() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return false;
    return context.widget is EditableText ||
        context.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  /// `Esc`: drops the comment being written, else closes the thread open, else puts the
  /// Comment tool down.
  void _back() {
    if (_view.draft != null) {
      _view.cancelDraft();
    } else if (widget.model.selected != null) {
      widget.model.select(null);
    } else {
      _view.tool = CanvasTool.move;
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: ListenableBuilder(
      listenable: widget.model,
      builder: (context, _) => switch (widget.model.state) {
        Loading() => const Center(child: CircularProgressIndicator()),
        Unavailable(:final message) => _Unavailable(message, onRetry: widget.model.load),
        final Shown shown => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CanvasToolbar(
              model: widget.model,
              view: _view,
              shown: shown,
              transform: _transform,
              zoomBy: (f) => _board.currentState?.zoomBy(f),
              zoomTo: (s) => _board.currentState?.zoomTo(s),
              fit: () => _board.currentState?.fit(),
            ),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: BoardView(
                      key: _board,
                      model: widget.model,
                      shown: shown,
                      view: _view,
                      transform: _transform,
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  SizedBox(
                    width: 360,
                    child: SidePanel(
                      model: widget.model,
                      view: _view,
                      shown: shown,
                      onShow: (frame) => _board.currentState?.showFrame(frame),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      },
    ),
  );
}

class _Unavailable extends StatelessWidget {
  const _Unavailable(this.message, {required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Nothing to show', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 12),
          SelectableText(message, textAlign: TextAlign.center),
          const SizedBox(height: 20),
          FilledButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    ),
  );
}
