import 'package:flutter/services.dart';
import 'package:galley_core/galley_core.dart';
import 'package:material_ui/material_ui.dart';

import 'board_view.dart';
import 'canvas_model.dart';
import 'canvas_view.dart';
import 'page_address.dart';
import 'preview.dart';
import 'preview_model.dart';
import 'side_panel.dart';
import 'toolbar.dart';

/// The canvas: the latest round on a board, and a panel for comments and their threads.
class GalleyCanvasApp extends StatelessWidget {
  /// The canvas of [model], at [address].
  const GalleyCanvasApp({super.key, required this.model, required this.address});

  /// What it shows.
  final CanvasModel model;

  /// The page's address, which a link to the preview is read from and kept in.
  final PageAddress address;

  @override
  Widget build(BuildContext context) => galleyApp(CanvasPage(model: model, address: address));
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
  // Page Down and Page Up are the canvas's: in the preview they move a page below the fold
  // (DESIGN D25, [_CanvasPageState._key]). Flutter's own binding for them scrolls the
  // primary scroll view as well, and the preview has several: it threw, and on the web it
  // would have scrolled the side panel under the reviewer as the page moved.
  shortcuts: {
    ...WidgetsApp.defaultShortcuts,
    const SingleActivator(LogicalKeyboardKey.pageDown): const DoNothingAndStopPropagationIntent(),
    const SingleActivator(LogicalKeyboardKey.pageUp): const DoNothingAndStopPropagationIntent(),
  },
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
  /// The page for [model], at [address].
  const CanvasPage({super.key, required this.model, required this.address});

  /// What it shows.
  final CanvasModel model;

  /// The page's address. The preview open is kept in it, so the address is a link to what is
  /// shown, and a link to a preview opens it (DESIGN D21).
  final PageAddress address;

  @override
  State<CanvasPage> createState() => _CanvasPageState();
}

class _CanvasPageState extends State<CanvasPage> {
  final _board = GlobalKey<BoardViewState>();
  final _view = CanvasView();
  final _transform = TransformationController();

  /// The preview open (DESIGN D21), or null for the board.
  PreviewSession? _preview;

  /// Whether the address's link has been followed: once, when the first round is shown. After
  /// that the address follows the page.
  bool _followed = false;

  /// On a screen too narrow for both, whether the panel is shown in place of the board.
  bool _panelShown = false;

  /// [CanvasModel.opened] when the model last changed, so that each comment opened, the one
  /// open included, shows the panel.
  int _openedWas = 0;

  /// The narrowest screen the board and the panel are both shown on. The panel is 360 wide,
  /// and a board narrower than 360 shows too little of a phone's frame to place a pin on.
  static const narrow = 720.0;

  @override
  void initState() {
    super.initState();
    widget.model.addListener(_modelChanged);
    widget.model.load();
    // On the keyboard itself, not a Focus widget: once a field lets go of focus, the primary
    // focus is the route's scope, above any Focus this page could put round the board, so a
    // Focus here missed every key after the first comment was posted.
    HardwareKeyboard.instance.addHandler(_key);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    widget.model.removeListener(_modelChanged);
    _preview?.dispose();
    _view.dispose();
    _transform.dispose();
    super.dispose();
  }

  /// Where the toolbar's Preview and `P` open: the open comment's frame, else the frame the
  /// reviewer is looking at ([BoardViewState.frameLookedAt]), else where the app starts
  /// ([Board.start]).
  FrameKey? _previewFrom(Shown shown) =>
      widget.model.selectedMark?.carried.frame ??
      _board.currentState?.frameLookedAt() ??
      shown.board.start;

  /// Opens the preview on [frame], with the Interact tool in hand: a reviewer opens it to click
  /// through, and a comment half placed on the board stays on the board.
  void _openPreview(FrameKey frame) {
    if (widget.model.state case final Shown shown) {
      _view.tool = CanvasTool.move;
      _view.cancelDraft();
      setState(() {
        // On a phone, the preview opens on the frame, not on the panel the board was behind.
        _panelShown = false;
        _preview?.dispose();
        // A comment half placed belongs to the frame it was placed on: moving drops it.
        _preview = PreviewSession(shown.n, shown.round.frames, frame)
          ..addListener(_view.cancelDraft)
          ..addListener(_keepAddress);
      });
      _keepAddress();
    }
  }

  /// Closes the preview, and shows the board at the frame the preview was on, so the way back
  /// lands where the reviewer was.
  void _closePreview() {
    final preview = _preview;
    if (preview == null) return;
    final at = preview.current.record.key;
    _view.cancelDraft();
    // On a phone, back to the board itself, where the frame is shown.
    setState(() {
      _preview = null;
      _panelShown = false;
    });
    preview.dispose();
    _keepAddress();
    // The board is built afresh, and fits itself as it is laid out: show the frame after that.
    WidgetsBinding.instance.addPostFrameCallback((_) => _board.currentState?.showFrame(at));
  }

  void _modelChanged() {
    // On a narrow screen, a comment opened (on the board, or just posted) is read in the panel.
    final opened = widget.model.opened;
    if (opened != _openedWas && widget.model.selected != null && !_panelShown) {
      setState(() => _panelShown = true);
    }
    _openedWas = opened;
    final state = widget.model.state;
    // Loading: the address keeps the link until there is a round to follow it in.
    if (state is! Shown) return;
    if (!_followed) {
      _followed = true;
      _follow(state);
    }
    // A new round shown drops a preview of the last one (_previewOf), and the address with it.
    _keepAddress();
  }

  /// Opens the preview the address links to, in [shown]; or says why it cannot.
  ///
  /// A frame key names the same frame in every round (DESIGN D5), so a link made in an earlier
  /// round opens that frame in this one, and says so. A frame this round does not have stays
  /// on the board, and says so: not opening it in silence, which would read as a link to the
  /// board.
  void _follow(Shown shown) {
    final String? said;
    switch (PreviewLink.of(widget.address.uri)) {
      case NoPreviewLink():
        said = null;
      case UnreadableLink(:final reason):
        said = 'This link\'s preview could not be read: $reason';
      case LinkedFrame(:final round, :final frame):
        if (!shown.round.frames.any((f) => f.record.key == frame)) {
          said = 'This link is to a frame round ${shown.n} does not have: $frame';
        } else {
          _openPreview(frame);
          said = round == shown.n
              ? null
              : 'This link was made in round $round. This is the same frame in round '
                    '${shown.n}, the latest.';
        }
    }
    if (said != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(said), duration: const Duration(seconds: 8)));
    }
  }

  /// Puts the preview open, or none, in the page's address, keeping every other parameter.
  void _keepAddress() {
    if (widget.model.state case final Shown shown) {
      final now = widget.address.uri;
      final next = switch (_previewOf(shown)) {
        final p? => PreviewLink.to(now, n: p.n, frame: p.current.record.key),
        null => PreviewLink.without(now),
      };
      if (next != now) widget.address.replace(next);
    }
  }

  /// The preview of [shown], when one is open on it. One opened on an earlier round is not:
  /// its frames are not the ones shown.
  PreviewSession? _previewOf(Shown shown) => switch (_preview) {
    final p? when p.n == shown.n => p,
    _ => null,
  };

  /// The canvas's shortcuts (DESIGN D20), Figma's where Figma has one: `V` and `C` for the
  /// tools, `Shift+C` for the pins, `Shift+1` to fit, `Shift+0` for 100%, `+` and `-` to zoom,
  /// `P` to preview the frame in the middle of the view (or the comment's open), and `Esc` to
  /// back out one step. In the preview, `Page Down` and `Page Up` move a page below the fold
  /// (DESIGN D25). Returns whether the key was the canvas's.
  bool _key(KeyEvent event) {
    if (!mounted) return false;
    // Space is a hold, not a press: let go is always the canvas's to see, wherever the focus
    // went while it was held, or the hand would stay.
    if (event.logicalKey == LogicalKeyboardKey.space) return _space(event);
    if (event is! KeyDownEvent) return false;
    final state = widget.model.state;
    if (state is! Shown || _typing()) return false;
    final previewing = _previewOf(state) != null;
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
    } else if (physical == PhysicalKeyboardKey.keyP && !shift && !previewing) {
      final at = _previewFrom(state);
      act = at == null ? null : () => _openPreview(at);
    } else if (key == LogicalKeyboardKey.pageDown && previewing) {
      act = () => _previewOf(state)!.nextPage();
    } else if (key == LogicalKeyboardKey.pageUp && previewing) {
      act = () => _previewOf(state)!.previousPage();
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

  /// Space held pans on drag with any tool (DESIGN D20, as Figma's). Taken only when no field
  /// has the keyboard, so a space typed into a note is a space; and not when Cmd, Ctrl or Alt
  /// is held, which are the browser's. Returns whether the key was the canvas's.
  bool _space(KeyEvent event) {
    if (event is KeyUpEvent) {
      _view.panHeld = false;
      return false;
    }
    final keys = HardwareKeyboard.instance;
    if (widget.model.state is! Shown ||
        _previewOf(widget.model.state as Shown) != null ||
        _typing() ||
        keys.isControlPressed ||
        keys.isMetaPressed ||
        keys.isAltPressed) {
      return false;
    }
    _view.panHeld = true;
    return true;
  }

  /// Whether a field has the keyboard: then a `C` is a letter, not the Comment tool.
  static bool _typing() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return false;
    return context.widget is EditableText ||
        context.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  /// `Esc`: drops the comment being written, else stops pinning one again, else closes the
  /// thread open, else puts the Comment tool down, else leaves the preview.
  void _back() {
    if (_view.draft != null) {
      _view.cancelDraft();
    } else if (_view.pinning != null) {
      _view.stopPinning();
    } else if (widget.model.selected != null) {
      widget.model.select(null);
    } else if (_view.tool != CanvasTool.move) {
      _view.tool = CanvasTool.move;
    } else {
      _closePreview();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: ListenableBuilder(
      listenable: widget.model,
      builder: (context, _) => switch (widget.model.state) {
        Loading() => const Center(child: CircularProgressIndicator()),
        Unavailable(:final message) => _Unavailable(message, onRetry: widget.model.load),
        final Shown shown => switch (_previewOf(shown)) {
          final preview? => LayoutBuilder(
            builder: (context, constraints) => PreviewView(
              model: widget.model,
              view: _view,
              shown: shown,
              session: preview,
              onClose: _closePreview,
              panelShown: constraints.maxWidth < narrow ? _panelShown : null,
              togglePanel: () => setState(() => _panelShown = !_panelShown),
            ),
          ),
          null => _canvas(shown),
        },
      },
    ),
  );

  /// Shows [frame] on the board, switching to it from the panel on a narrow screen.
  ///
  /// A frame the board leaves out while it shows only a feature's frames (DESIGN D37) brings
  /// the whole round back first: a comment's "Show on board" that did nothing would read as a
  /// frame that is not there.
  void _showFrame(FrameKey frame) {
    if (_panelShown) setState(() => _panelShown = false);
    final model = widget.model;
    if (model.onlyFeature && model.board?.tileOf(frame) == null) {
      model.onlyFeature = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => _board.currentState?.showFrame(frame));
      return;
    }
    _board.currentState?.showFrame(frame);
  }

  /// Shows only the frames the round's feature touched, or every frame again, and fits the
  /// board that is drawn then, which is another size.
  void _onlyFeature(bool only) {
    widget.model.onlyFeature = only;
    WidgetsBinding.instance.addPostFrameCallback((_) => _board.currentState?.fit());
  }

  /// The toolbar over the board beside the panel; or, under [narrow], over one of the two, the
  /// toolbar switching between them.
  ///
  /// The board is kept while the panel is shown, only not painted, so what it was zoomed to is
  /// where the reviewer comes back to. Rejected on a phone: the panel over the board, which
  /// covered all of it (observed on 0.5.24), and the panel under the board, which leaves each
  /// half too short to use.
  Widget _canvas(Shown shown) => LayoutBuilder(
    builder: (context, constraints) {
      final compact = constraints.maxWidth < narrow;
      final board = BoardView(
        key: _board,
        model: widget.model,
        shown: shown,
        view: _view,
        transform: _transform,
        onPreview: _openPreview,
      );
      final panel = SidePanel(
        model: widget.model,
        view: _view,
        shown: shown,
        onShow: _showFrame,
        openApart: widget.address.openApart,
        onPreview: _openPreview,
        onOnlyFeature: _onlyFeature,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _toolbar(shown, compact: compact),
          Expanded(
            child: compact
                ? Stack(
                    fit: StackFit.expand,
                    children: [
                      Offstage(offstage: _panelShown, child: board),
                      Offstage(offstage: !_panelShown, child: panel),
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: board),
                      const VerticalDivider(width: 1),
                      SizedBox(width: 360, child: panel),
                    ],
                  ),
          ),
        ],
      );
    },
  );

  Widget _toolbar(Shown shown, {required bool compact}) => CanvasToolbar(
    model: widget.model,
    view: _view,
    transform: _transform,
    zoomBy: (f) => _board.currentState?.zoomBy(f),
    zoomTo: (s) => _board.currentState?.zoomTo(s),
    fit: () => _board.currentState?.fit(),
    preview: () {
      if (_previewFrom(shown) case final at?) _openPreview(at);
    },
    compact: compact,
    panelShown: compact ? _panelShown : null,
    togglePanel: () => setState(() => _panelShown = !_panelShown),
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
