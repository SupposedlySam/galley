import 'package:galley_core/galley_core.dart';
import 'package:material_ui/material_ui.dart';

import 'widget_choice.dart';

/// How the canvas is being looked at, apart from what it shows ([CanvasModel]): the tool in
/// hand, which pins are drawn, the panel's tab and filter, and the comment being written.
///
/// None of it is the galley's, so none of it is sent anywhere or kept past the page. Kept out of
/// [CanvasModel], which holds what the galley says and what a reviewer records; rejected: one
/// notifier for both, which rebuilt every listener of the marks on every key press of a tool.
final class CanvasView extends ChangeNotifier {
  /// What a click on a frame does (DESIGN D20).
  CanvasTool get tool => _tool;
  CanvasTool _tool = CanvasTool.move;
  set tool(CanvasTool tool) {
    if (tool == _tool) return;
    _tool = tool;
    // A comment half placed belongs to the Comment tool: leaving it leaves the comment, as
    // Esc does in Figma's comment mode. A pin being placed again is placed with it too.
    if (tool != CanvasTool.comment) {
      _draft = null;
      _pinning = null;
    }
    notifyListeners();
  }

  /// Whether Space is held for panning: a drag pans, and a click does nothing, whatever tool is
  /// in hand (DESIGN D20). Not the tool: the tool is what comes back when Space is let go.
  bool get panHeld => _panHeld;
  bool _panHeld = false;
  set panHeld(bool held) => _set(() => _panHeld = held);

  /// Whether pins are drawn on the frames at all (`Shift+C`).
  bool get showPins => _showPins;
  bool _showPins = true;
  set showPins(bool show) => _set(() => _showPins = show);

  /// Whether the preview outlines everything that can be tapped, rather than only what is under
  /// the cursor and, for a moment, everything after a click that hit nothing (DESIGN D21).
  bool get showHotspots => _showHotspots;
  bool _showHotspots = false;
  set showHotspots(bool show) => _set(() => _showHotspots = show);

  /// Whether the pins of closed comments (resolved or withdrawn) are drawn. Their comments stay
  /// listed either way: hiding a pin erases nothing.
  bool get showResolved => _showResolved;
  bool _showResolved = false;
  set showResolved(bool show) => _set(() => _showResolved = show);

  /// Whether [status]'s pin is drawn, unless it is the one selected, which always is.
  bool drawsPin(MarkStatus status) => _showPins && (_showResolved || !status.isFinal);

  /// Which of the panel's tabs is open.
  PanelTab get tab => _tab;
  PanelTab _tab = PanelTab.comments;
  set tab(PanelTab tab) => _set(() => _tab = tab);

  /// The filter the reviewer chose, or null for the one [filterFor] picks.
  CommentFilter? get chosenFilter => _filter;
  CommentFilter? _filter;
  set filter(CommentFilter filter) => _set(() => _filter = filter);

  /// The filter in force: the one chosen, or else For you when something waits there, and Open
  /// when nothing does. Picked, not stored, so a queue that empties does not leave the reviewer
  /// on an empty list they never chose.
  CommentFilter filterFor({required bool somethingForYou}) =>
      _filter ?? (somethingForYou ? CommentFilter.forYou : CommentFilter.open);

  /// The comment being pinned again (DESIGN D24), by id, or null. While it is set, a click on
  /// a frame places its pin, not a new comment: the same draft, so the reviewer chooses the
  /// widget as they would for a comment, around it or inside it.
  ///
  /// Rejected: a tool of its own, which would be a third thing in the toolbar for an act a
  /// reviewer starts from one comment's thread, and rarely.
  String? get pinning => _pinning;
  String? _pinning;

  /// Starts pinning comment [id] again, with the Comment tool in hand.
  void startPinning(String id) {
    _pinning = id;
    _tool = CanvasTool.comment;
    _draft = null;
    notifyListeners();
  }

  /// Stops pinning a comment again, and drops the pin half placed.
  void stopPinning() {
    if (_pinning == null) return;
    _pinning = null;
    _draft = null;
    notifyListeners();
  }

  /// The comment being written, or null.
  Draft? get draft => _draft;
  Draft? _draft;

  /// Starts a comment on [frame] at [at], on one of [candidates] (deepest first), and returns
  /// whether it started: not when nothing was captured there.
  bool startDraft(FrameKey frame, ({double x, double y}) at, List<WidgetNode> candidates) {
    if (candidates.isEmpty) return false;
    _draft = Draft._(frame, at, WidgetChoice.of(candidates), 0);
    notifyListeners();
    return true;
  }

  /// Moves the draft to the widget around the one chosen, if there is one.
  void stepOut() => _step(1);

  /// Moves the draft to the widget inside the one chosen, if there is one.
  void stepIn() => _step(-1);

  void _step(int by) {
    final d = _draft;
    if (d == null) return;
    final next = d.index + by;
    if (next < 0 || next >= d.choices.length) return;
    _draft = Draft._(d.frame, d.at, d.choices, next);
    notifyListeners();
  }

  /// Drops the comment being written.
  void cancelDraft() {
    if (_draft == null) return;
    _draft = null;
    notifyListeners();
  }

  void _set(void Function() change) {
    change();
    notifyListeners();
  }
}

/// What a click on a frame does.
enum CanvasTool {
  /// Opens a frame that is too small to see, and otherwise does nothing: a reviewer can click
  /// to look without leaving a comment. The default, as in Figma.
  move,

  /// Places a comment where it lands, on a frame large enough to see.
  comment,
}

/// The panel's tabs.
enum PanelTab {
  /// Every comment, filtered.
  comments,

  /// What changed since the reviewer's last visit (DESIGN D17).
  changes,
}

/// Which comments the panel lists.
enum CommentFilter {
  /// The answers to the reviewer's own comments, waiting for them to check.
  forYou('For you'),

  /// Every comment not closed: open, answered or reopened.
  open('Open'),

  /// Every comment closed: resolved or withdrawn.
  resolved('Resolved'),

  /// Every comment.
  all('All');

  const CommentFilter(this.label);

  /// What its chip says.
  final String label;
}

/// A comment being written: where it is pinned, and which of the widgets there it is on.
final class Draft {
  Draft._(this.frame, this.at, this.choices, this.index);

  /// The frame clicked.
  final FrameKey frame;

  /// The point, in the frame's logical pixels.
  final ({double x, double y}) at;

  /// Every choice at the point, deepest first.
  final List<WidgetChoice> choices;

  /// Which of [choices] the comment is on.
  final int index;

  /// The choice the comment is on.
  WidgetChoice get chosen => choices[index];

  /// Whether there is a widget around the one chosen.
  bool get canStepOut => index < choices.length - 1;

  /// Whether there is a widget inside the one chosen.
  bool get canStepIn => index > 0;
}
