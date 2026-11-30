import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'canvas_model.dart';
import 'canvas_view.dart';
import 'marks.dart';

/// A comment being written, beside its pin on the board: what it is on, the field, and Post.
///
/// Placed by the board at the pin, not in a dialog: a reviewer writing about a widget keeps
/// the widget in view, as Figma's and Webflow's composers do (DESIGN D20). Rejected: the modal
/// dialog it replaced, which covered the frame being commented on.
///
/// The comment is on the deepest widget at the click, as a click on one widget means the
/// smallest thing under it; [CanvasView.stepOut] and [CanvasView.stepIn] move it to the widget
/// around or inside, for a comment on a card's padding rather than the text in it. The board
/// outlines the widget chosen, so the reviewer sees what they are commenting on.
///
/// `Enter` posts, `Shift+Enter` starts a line, and `Esc` drops the comment.
class Composer extends StatefulWidget {
  /// A composer for [draft].
  const Composer({super.key, required this.model, required this.view, required this.draft});

  /// Raises the comment.
  final CanvasModel model;

  /// Holds the draft.
  final CanvasView view;

  /// What is being written, and on what.
  final Draft draft;

  /// Its width on screen.
  static const width = 320.0;

  /// The height it is kept clear of a view's bottom edge by: about its height with a short
  /// list of widgets to choose from.
  static const height = 230.0;

  /// Where its top left goes for a comment pinned at [pin] in a [view]: to the pin's right, or
  /// its left where the right has no room, and inside the view either way.
  static Offset beside(Offset pin, Size view) {
    const gap = 18.0, margin = 8.0;
    final right = pin.dx + gap;
    final left = right + width + margin <= view.width ? right : pin.dx - gap - width;
    return Offset(
      left.clamp(margin, math.max(margin, view.width - width - margin)),
      (pin.dy - 24).clamp(margin, math.max(margin, view.height - height)),
    );
  }

  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  final _note = TextEditingController();
  final _name = TextEditingController();
  String? _error;
  bool _sending = false;

  CanvasModel get _model => widget.model;

  /// The comment this places again (DESIGN D24), or null when it raises a new one.
  String? get _pinning => widget.view.pinning;

  /// Whether the reviewer must say who they are here: on a galley on one machine, before they
  /// have. A member on a server is who they signed in as. Never when pinning a comment again,
  /// which is offered only to a reviewer who has ([CanvasModel.offersPin]).
  bool get _asksName => _pinning == null && _model.signedIn == null && _model.reviewer.isEmpty;

  @override
  void initState() {
    super.initState();
    _note.addListener(() => setState(() {}));
    _name.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _note.dispose();
    _name.dispose();
    super.dispose();
  }

  bool get _ready =>
      !_sending &&
      (_pinning != null ||
          _note.text.trim().isNotEmpty && (!_asksName || _name.text.trim().isNotEmpty));

  Future<void> _post() async {
    if (!_ready) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    if (_asksName) {
      _model.reviewer = _name.text;
      // The name is given, so the visit is recorded now, as the toolbar's field does on Enter.
      unawaited(_model.visit());
    }
    final d = widget.draft;
    final pinning = _pinning;
    final error = pinning == null
        ? await _model.raise(frame: d.frame, node: d.chosen.node, at: d.at, note: _note.text)
        : await _model.repin(pinning, frame: d.frame, node: d.chosen.node, at: d.at);
    if (!mounted) return;
    if (error == null) {
      if (pinning == null) {
        widget.view.cancelDraft();
      } else {
        widget.view.stopPinning();
      }
    } else {
      setState(() {
        _sending = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final d = widget.draft;
    final keys = <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.enter): _post,
      const SingleActivator(LogicalKeyboardKey.numpadEnter): _post,
      const SingleActivator(LogicalKeyboardKey.escape): widget.view.cancelDraft,
    };
    return Material(
      elevation: 8,
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        width: Composer.width,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Tooltip(
                      // The types, for the app's developer: the designer reads the title.
                      message: d.chosen.detail,
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(text: 'On ', style: theme.textTheme.bodySmall),
                            TextSpan(
                              text: d.chosen.title,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        key: const ValueKey('composer on'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  _Step(
                    icon: Icons.unfold_more,
                    tooltip: 'Select what is around it',
                    onPressed: d.canStepOut ? widget.view.stepOut : null,
                  ),
                  _Step(
                    icon: Icons.unfold_less,
                    tooltip: 'Select what is inside it',
                    onPressed: d.canStepIn ? widget.view.stepIn : null,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              if (_asksName) ...[
                CallbackShortcuts(
                  bindings: keys,
                  child: TextField(
                    controller: _name,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'Your name',
                      helperText: 'Shown on every comment you leave',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (_pinning case final id?)
                // No field to take the keys: the composer itself does, so Enter pins and Esc
                // drops the pin as they post and drop a comment.
                CallbackShortcuts(
                  bindings: keys,
                  child: Focus(
                    autofocus: true,
                    child: Text(
                      'Pin comment $id here: its thread and status stay as they are.',
                      key: const ValueKey('composer pins'),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                )
              else
                CallbackShortcuts(
                  bindings: keys,
                  child: TextField(
                    controller: _note,
                    autofocus: !_asksName,
                    minLines: 2,
                    maxLines: 6,
                    keyboardType: TextInputType.multiline,
                    decoration: const InputDecoration(
                      hintText: 'Add a comment',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              if (_error case final e?)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    e,
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
                  ),
                ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    // Short, so it stays on one line beside the buttons: the whole sentence
                    // wrapped to two (observed). Rejected: the keys' signs (⏎ ⇧), which the
                    // canvas's font does not draw, so they showed as empty boxes (observed).
                    child: Text(
                      _pinning == null ? 'Enter to post · Shift+Enter: line' : 'Enter to pin',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  TextButton(onPressed: widget.view.cancelDraft, child: const Text('Cancel')),
                  const SizedBox(width: 4),
                  FilledButton(
                    onPressed: _ready ? _post : null,
                    child: Text(_pinning == null ? 'Post' : 'Pin here'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.icon, required this.tooltip, required this.onPressed});

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    icon: Icon(icon, size: 18),
    tooltip: tooltip,
    visualDensity: VisualDensity.compact,
    onPressed: onPressed,
  );
}

/// Tells the reviewer [why] a click placed no comment, so a click that did nothing is never
/// left to be guessed at.
void sayNothingThere(BuildContext context, String why) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(why)));

/// A dot standing for the comment being written, where it will be pinned.
Widget draftPin(String reviewer, double scale) =>
    PinDot(letter: initialOf(reviewer), color: const Color(0xFF0D99FF), scale: scale);
