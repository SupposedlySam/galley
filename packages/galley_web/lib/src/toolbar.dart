import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'canvas_model.dart';
import 'canvas_view.dart';
import 'marks.dart';
import 'side_panel.dart';

/// Across the top of the canvas: the round, the tools, the zoom, the pins, and who is reviewing.
///
/// Every control names its shortcut in its tooltip, as Figma's toolbar does, so the keys are
/// found by using the mouse (DESIGN D20). Rejected: a help page of shortcuts, which nobody opens
/// before they need it.
class CanvasToolbar extends StatelessWidget {
  /// The toolbar of [shown].
  const CanvasToolbar({
    super.key,
    required this.model,
    required this.view,
    required this.shown,
    required this.transform,
    required this.zoomBy,
    required this.zoomTo,
    required this.fit,
    required this.preview,
  });

  /// Who is reviewing.
  final CanvasModel model;

  /// The tool and the pins.
  final CanvasView view;

  /// The round shown.
  final Shown shown;

  /// The board's zoom, read for the percentage shown.
  final TransformationController transform;

  /// Zooms the board by a factor.
  final void Function(double factor) zoomBy;

  /// Zooms the board to a scale.
  final void Function(double scale) zoomTo;

  /// Fits the board in the view.
  final VoidCallback fit;

  /// Opens the preview on the frame in the middle of the view (DESIGN D21).
  final VoidCallback preview;

  /// Its height.
  static const height = 48.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(bottom: BorderSide(color: theme.dividerColor)),
      ),
      child: ListenableBuilder(
        listenable: view,
        builder: (context, _) => Row(
          children: [
            Text('Galley', style: theme.textTheme.titleSmall),
            const SizedBox(width: 12),
            Flexible(
              child: Text(
                roundSummary(shown),
                key: const ValueKey('round summary'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 16),
            ToolButton(
              key: const ValueKey('tool move'),
              icon: Icons.near_me_outlined,
              tooltip: 'Move: click a frame to open it (V)',
              on: view.tool == CanvasTool.move,
              onPressed: () => view.tool = CanvasTool.move,
            ),
            ToolButton(
              key: const ValueKey('tool comment'),
              icon: Icons.add_comment_outlined,
              tooltip: 'Comment: click anything in a frame (C)',
              on: view.tool == CanvasTool.comment,
              onPressed: () => view.tool = CanvasTool.comment,
            ),
            const ToolbarGap(),
            ToolButton(
              key: const ValueKey('pins'),
              icon: view.showPins ? Icons.chat_bubble_outline : Icons.speaker_notes_off_outlined,
              tooltip: view.showPins ? 'Hide comments (Shift+C)' : 'Show comments (Shift+C)',
              on: false,
              onPressed: () => view.showPins = !view.showPins,
            ),
            const ToolbarGap(),
            IconButton(
              tooltip: 'Zoom out (−)',
              icon: const Icon(Icons.remove, size: 18),
              onPressed: () => zoomBy(1 / 1.25),
            ),
            Tooltip(
              message: 'Zoom to 100% (Shift+0)',
              child: TextButton(
                key: const ValueKey('zoom'),
                onPressed: () => zoomTo(1),
                child: ZoomReadout(transform),
              ),
            ),
            IconButton(
              tooltip: 'Zoom in (+)',
              icon: const Icon(Icons.add, size: 18),
              onPressed: () => zoomBy(1.25),
            ),
            IconButton(
              tooltip: 'Zoom to fit (Shift+1)',
              icon: const Icon(Icons.fit_screen_outlined, size: 18),
              onPressed: fit,
            ),
            const ToolbarGap(),
            TextButton.icon(
              key: const ValueKey('preview'),
              onPressed: preview,
              icon: const Icon(Icons.play_circle_outline, size: 18),
              label: const Tooltip(
                message: 'Click through the app from the frame in view, or the comment open (P)',
                child: Text('Preview'),
              ),
            ),
            const Spacer(),
            Identity(model: model),
          ],
        ),
      ),
    );
  }
}

/// The board's zoom as a percentage, kept current.
///
/// Not a [ListenableBuilder]: the board fits itself to the view while it is laid out, which
/// changes the zoom in the middle of a frame, and the toolbar is not below the board, so it
/// cannot be rebuilt then (observed: "setState() or markNeedsBuild() called during build" on
/// every first frame). A change made during a frame is shown after it instead, one frame late,
/// which no one sees.
class ZoomReadout extends StatefulWidget {
  /// The zoom of [transform].
  const ZoomReadout(this.transform, {super.key});

  /// The board's pan and zoom.
  final TransformationController transform;

  @override
  State<ZoomReadout> createState() => _ZoomReadoutState();
}

class _ZoomReadoutState extends State<ZoomReadout> {
  @override
  void initState() {
    super.initState();
    widget.transform.addListener(_changed);
  }

  @override
  void didUpdateWidget(ZoomReadout old) {
    super.didUpdateWidget(old);
    if (old.transform == widget.transform) return;
    old.transform.removeListener(_changed);
    widget.transform.addListener(_changed);
  }

  @override
  void dispose() {
    widget.transform.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (SchedulerBinding.instance.schedulerPhase != SchedulerPhase.persistentCallbacks) {
      setState(() {});
      return;
    }
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) =>
      Text('${(widget.transform.value.getMaxScaleOnAxis() * 100).round()}%');
}

/// A rule between groups of a toolbar's controls.
class ToolbarGap extends StatelessWidget {
  /// A rule.
  const ToolbarGap({super.key});

  @override
  Widget build(BuildContext context) =>
      const SizedBox(height: 24, child: VerticalDivider(width: 17));
}

/// A toolbar's button for a tool or a switch, filled in the accent while [on].
class ToolButton extends StatelessWidget {
  /// A button showing [icon], saying [tooltip].
  const ToolButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.on,
    required this.onPressed,
  });

  /// What it shows.
  final IconData icon;

  /// What it does, with its shortcut.
  final String tooltip;

  /// Whether it is in hand.
  final bool on;

  /// What a press does.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tooltip,
      isSelected: on,
      onPressed: onPressed,
      icon: Icon(icon, size: 20),
      style: IconButton.styleFrom(
        backgroundColor: on ? scheme.primary : null,
        foregroundColor: on ? scheme.onPrimary : null,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
    );
  }
}

/// Who is reviewing: a member's alias and the way out, on a server; on one machine, a name the
/// reviewer gives, and can change.
///
/// The name is taken when it is given (Enter, or leaving the field), not on every keystroke:
/// that is when the visit is recorded, so a name half typed is not recorded as a reviewer who
/// opened the round (D17).
class Identity extends StatefulWidget {
  /// Who reviews on [model].
  const Identity({super.key, required this.model});

  /// The canvas.
  final CanvasModel model;

  @override
  State<Identity> createState() => _IdentityState();
}

class _IdentityState extends State<Identity> {
  late final _name = TextEditingController(text: widget.model.reviewer);
  final _focus = FocusNode();
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus && _name.text.trim().isNotEmpty) _give();
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _give() {
    final model = widget.model;
    final name = _name.text.trim();
    if (name.isEmpty) return;
    setState(() => _editing = false);
    if (name == model.reviewer) return;
    model.reviewer = name;
    model.visit();
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    final theme = Theme.of(context);
    if (model.signedIn case final s?) {
      return PopupMenuButton<void>(
        tooltip: 'Signed in as ${s.email}',
        itemBuilder: (_) => [
          PopupMenuItem(enabled: false, child: Text(s.email)),
          PopupMenuItem(onTap: s.signOut, child: const Text('Sign out')),
        ],
        child: _Who(s.alias),
      );
    }
    if (_editing || model.reviewer.isEmpty) {
      return SizedBox(
        width: 200,
        child: TextField(
          controller: _name,
          focusNode: _focus,
          autofocus: _editing,
          onSubmitted: (_) => _give(),
          style: theme.textTheme.bodyMedium,
          decoration: const InputDecoration(
            labelText: 'Your name',
            hintText: 'Shown on your comments',
            isDense: true,
            border: OutlineInputBorder(),
          ),
        ),
      );
    }
    return Tooltip(
      message: 'Reviewing as ${model.reviewer}. Click to change.',
      child: InkWell(
        key: const ValueKey('reviewer'),
        borderRadius: BorderRadius.circular(16),
        onTap: () => setState(() {
          _name.text = model.reviewer;
          _editing = true;
        }),
        child: _Who(model.reviewer),
      ),
    );
  }
}

class _Who extends StatelessWidget {
  const _Who(this.name);

  final String name;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Avatar(name, size: 28),
        const SizedBox(width: 8),
        Text(name, style: Theme.of(context).textTheme.labelLarge),
      ],
    ),
  );
}
