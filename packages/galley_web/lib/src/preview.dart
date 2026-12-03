import 'dart:math' as math;

import 'package:galley_core/galley_core.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'board.dart';
import 'canvas_model.dart';
import 'canvas_view.dart';
import 'composer.dart';
import 'frame_tile.dart';
import 'hotspot_layer.dart';
import 'preview_model.dart';
import 'side_panel.dart';
import 'toolbar.dart';
import 'wheel_pager.dart';

/// The preview: one frame at a time, as large as fits, clicked through as the app is used, with
/// its variations beside it (DESIGN D21).
///
/// Two tools, the canvas's own: with Move in hand (here called Interact) a click is a tap on
/// the app, and with Comment it places a comment, as on the board. So a reviewer who finds
/// something while clicking through comments on it where it is, without going back to the
/// board, and the comment is the board's: the same frame, widget and thread.
///
/// On a screen too narrow for the frame and the panel beside it ([panelShown] not null), one is
/// shown at a time, as on the canvas, and the bar switches between them. The panel there also
/// holds the switches for the hotspots' outlines and the comments, so the bar keeps the
/// screen's name: at 360 px the bar has 344, and seven controls of 48 px left the name none.
/// Observed on 0.5.29: the panel was 360 px beside the frame on every screen, so on a phone the
/// frame had no room and the bar ran 75 px past the edge.
class PreviewView extends StatelessWidget {
  /// The preview [session] of [shown].
  const PreviewView({
    super.key,
    required this.model,
    required this.view,
    required this.shown,
    required this.session,
    required this.onClose,
    this.panelShown,
    this.togglePanel,
  });

  /// What a reviewer does.
  final CanvasModel model;

  /// The tool in hand, the pins drawn, and the comment being written.
  final CanvasView view;

  /// The round.
  final Shown shown;

  /// Where the preview is.
  final PreviewSession session;

  /// Goes back to the board, at the frame shown.
  final VoidCallback onClose;

  /// Whether the panel is shown in place of the frame, on a screen with room for only one; null
  /// when both are shown.
  final bool? panelShown;

  /// Switches between the frame and the panel.
  final VoidCallback? togglePanel;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([session, view]),
    builder: (context, _) {
      final stage = _WheelPaging(
        session: session,
        child: _Stage(model: model, view: view, shown: shown, session: session),
      );
      final side = ListenableBuilder(
        listenable: model,
        builder: (context, _) => switch (model.selectedMark) {
          final m? => Thread(
            model: model,
            shown: shown,
            mark: m,
            onShow: (frame) {
              session.show(frame);
              // Shown here means the frame: on a phone, it is behind the panel.
              if (panelShown == true) togglePanel?.call();
            },
            showLabel: 'Show here',
          ),
          null => Variations(session: session, keyboard: panelShown == null),
        },
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Bar(
            view: view,
            shown: shown,
            session: session,
            onClose: onClose,
            panelShown: panelShown,
            togglePanel: togglePanel,
          ),
          Expanded(
            child: switch (panelShown) {
              null => Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: stage),
                  const VerticalDivider(width: 1),
                  SizedBox(width: 360, child: side),
                ],
              ),
              final shown => Stack(
                fit: StackFit.expand,
                children: [
                  Offstage(offstage: shown, child: stage),
                  Offstage(
                    offstage: !shown,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _Shows(view: view),
                        const Divider(height: 1),
                        Expanded(child: side),
                      ],
                    ),
                  ),
                ],
              ),
            },
          ),
        ],
      );
    },
  );
}

/// What the frame is drawn with: every hotspot outlined, and the comments' pins. In the bar on
/// a wide screen; at the head of the panel on a narrow one ([PreviewView]).
class _Shows extends StatelessWidget {
  const _Shows({required this.view});

  final CanvasView view;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      // Headed as the panel's sections below are. Observed on 0.5.31 on a phone: without one,
      // the two switches read as part of "This screen", under them.
      Padding(
        key: const ValueKey('shows heading'),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Row(
          children: [
            const Icon(Icons.visibility_outlined, size: 18),
            const SizedBox(width: 6),
            Text('On the frame', style: Theme.of(context).textTheme.titleSmall),
          ],
        ),
      ),
      SwitchListTile(
        key: const ValueKey('hotspots'),
        dense: true,
        title: const Text('Outline everything that can be tapped'),
        value: view.showHotspots,
        onChanged: (on) => view.showHotspots = on,
      ),
      SwitchListTile(
        key: const ValueKey('pins'),
        dense: true,
        title: const Text('Show comments'),
        value: view.showPins,
        onChanged: (on) => view.showPins = on,
      ),
    ],
  );
}

/// Across the top of the preview: the way back to the board, the step back, where it is, and
/// the tools.
class _Bar extends StatelessWidget {
  const _Bar({
    required this.view,
    required this.shown,
    required this.session,
    required this.onClose,
    required this.panelShown,
    required this.togglePanel,
  });

  final CanvasView view;
  final Shown shown;
  final PreviewSession session;
  final VoidCallback onClose;
  final bool? panelShown;
  final VoidCallback? togglePanel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final compact = panelShown != null;
    return Container(
      height: CanvasToolbar.height,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(bottom: BorderSide(color: theme.dividerColor)),
      ),
      child: Row(
        children: [
          if (compact)
            IconButton(
              key: const ValueKey('preview close'),
              tooltip: 'Back to the board, at this frame (Esc)',
              onPressed: onClose,
              icon: const Icon(Icons.grid_view, size: 20),
            )
          else ...[
            Tooltip(
              message: 'Back to the board, at this frame (Esc)',
              child: TextButton.icon(
                key: const ValueKey('preview close'),
                onPressed: onClose,
                icon: const Icon(Icons.grid_view, size: 18),
                label: const Text('Board'),
              ),
            ),
            const ToolbarGap(),
          ],
          IconButton(
            key: const ValueKey('preview back'),
            tooltip: 'Back to the screen before',
            onPressed: session.canGoBack ? session.back : null,
            icon: const Icon(Icons.arrow_back, size: 20),
          ),
          const SizedBox(width: 4),
          // On a phone the name takes all the room the controls leave; beside a Spacer it had half.
          Flexible(
            fit: compact ? FlexFit.tight : FlexFit.loose,
            child: Text(
              shown.board.nameOf(session.current.record.key),
              key: const ValueKey('preview name'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall,
            ),
          ),
          SizedBox(width: compact ? 4 : 16),
          ToolButton(
            key: const ValueKey('tool move'),
            icon: Icons.touch_app_outlined,
            tooltip: 'Interact: click the app as a user would (V)',
            on: view.tool == CanvasTool.move,
            onPressed: () => view.tool = CanvasTool.move,
          ),
          ToolButton(
            key: const ValueKey('tool comment'),
            icon: Icons.add_comment_outlined,
            tooltip: 'Comment: click anything in the frame (C)',
            on: view.tool == CanvasTool.comment,
            onPressed: () => view.tool = CanvasTool.comment,
          ),
          if (!compact) ...[
            const ToolbarGap(),
            ToolButton(
              key: const ValueKey('hotspots'),
              icon: Icons.highlight_alt,
              tooltip: view.showHotspots
                  ? 'Outline what can be tapped only under the cursor'
                  : 'Outline everything that can be tapped',
              on: view.showHotspots,
              onPressed: () => view.showHotspots = !view.showHotspots,
            ),
            ToolButton(
              key: const ValueKey('pins'),
              icon: view.showPins ? Icons.chat_bubble_outline : Icons.speaker_notes_off_outlined,
              tooltip: view.showPins ? 'Hide comments (Shift+C)' : 'Show comments (Shift+C)',
              on: false,
              onPressed: () => view.showPins = !view.showPins,
            ),
          ],
          if (!compact) const Spacer(),
          if (panelShown case final shown?)
            IconButton(
              key: const ValueKey('panel'),
              tooltip: shown ? 'Show the frame' : 'Show the variations and the comment open',
              isSelected: shown,
              icon: const Icon(Icons.tune, size: 20),
              selectedIcon: const Icon(Icons.phone_android, size: 20),
              onPressed: togglePanel,
            ),
        ],
      ),
    );
  }
}

/// The frame shown, as large as fits, with what is not as asked said above it, and the
/// composer beside a comment being placed.
class _Stage extends StatelessWidget {
  const _Stage({
    required this.model,
    required this.view,
    required this.shown,
    required this.session,
  });

  final CanvasModel model;
  final CanvasView view;
  final Shown shown;
  final PreviewSession session;

  static const _margin = 24.0;

  /// The room kept above the frame and below it for the fold's strips ([_FoldStrip]), whether a
  /// frame has one or not: kept, as the notes' band is, so the phone does not jump between pages.
  static const _strip = 36.0;

  @override
  Widget build(BuildContext context) {
    final frame = session.current;
    final record = frame.record;
    final said = switch (session.stayed) {
      (:final hotspot, :final result) => _saidOf(hotspot, result),
      null => null,
    };
    final notes = [
      if (record.key.taps.isNotEmpty)
        // Said: a screen a tap changed must not pass for the screen as the app opens it. Every
        // tap, in order: a sheet a menu opened must not pass for one the screen opens itself.
        'This is the screen after tapping ${tapsName(record.key, session.recordOf)}, as Galley '
            'captured it once it settled.',
      for (final MapEntry(key: axis, value: asked) in session.differs.entries)
        // Said, not left to be noticed: the reviewer asked for this everywhere, and a
        // screen seen otherwise must not pass for one seen as asked.
        'This screen was not rendered with ${Variations.axisName(axis).toLowerCase()} '
            '${Variations.valueName(session, axis, asked)}: shown with '
            '${Variations.valueName(session, axis, record.key.values[axis] ?? 'none')}.',
      for (final MapEntry(key: axis, value: left) in session.notKept.entries)
        // Said: the tap took the reviewer out of the state they were in, and the next
        // screen's own state is not to be taken for theirs.
        'This screen has no ${Variations.axisName(axis).toLowerCase()} '
            '${Variations.valueName(session, axis, left)}: shown in '
            '${Variations.axisName(axis).toLowerCase()} '
            '${Variations.valueName(session, axis, record.key.values[axis] ?? 'none')}.',
      if (record.status != FrameStatus.error && record.hotspots == null)
        'Nothing on this frame can be clicked through: its round was packed before Galley '
            '0.5.3 found what a tap does. Pack the round again to click through it.',
      if (record.hotspots case [] when view.tool == CanvasTool.move)
        'Galley found nothing on this frame that a tap acts on.',
    ];
    // The notes are laid over a band the frame never takes, not above the frame: stacked
    // above it, a note pushed the frame down and shrank it as it came and went, so the phone
    // jumped between two clicks and the second landed somewhere else (observed on the first
    // adopting app). More notes than the band holds scroll inside it, over the margin.
    return ColoredBox(
      color: const Color(0xFFE9E9E9),
      child: Stack(
        children: [
          Positioned.fill(
            top: notesBand,
            child: LayoutBuilder(builder: (context, c) => _frame(context, c.biggest)),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: notesBand + _margin),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // What the last tap did instead, first: the reviewer just did it.
                    if (said != null) _Note(said, key: const ValueKey('preview said')),
                    for (final (i, n) in notes.indexed) _Note(n, key: ValueKey('preview note $i')),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The height kept above the frame for notes, whether there are any or not: two notes of a
  /// line each.
  static const notesBand = 72.0;

  Widget _frame(BuildContext context, Size size) {
    final frame = session.current;
    final record = frame.record;
    final device = record.device;
    final w = device.logicalWidth, h = device.logicalHeight;
    final tileW = w + 2 * Board.bezel, tileH = Board.tileLabel + h + 2 * Board.bezel;
    final s = math.max(
      0.05,
      math.min(
        1.0,
        math.min(
          (size.width - 2 * _margin) / tileW,
          (size.height - 2 * (_margin + _strip)) / tileH,
        ),
      ),
    );
    final left = (size.width - tileW * s) / 2, top = (size.height - tileH * s) / 2;
    final hotspots = record.hotspots;
    final draft = view.draft;
    return Stack(
      children: [
        Positioned(
          left: left,
          top: top,
          width: tileW * s,
          height: tileH * s,
          child: FittedBox(
            child: FrameTile(
              key: ValueKey(('preview', record.key)),
              tile: BoardTile(
                frame,
                LogicalRect(Board.bezel, Board.tileLabel + Board.bezel, w, h),
                shown.board.tileOf(record.key)?.caption ?? '',
              ),
              model: model,
              shown: shown,
              view: view,
              scale: s,
              thumbnail: false,
              markable: true,
              onOpen: () {},
              overlay: view.tool == CanvasTool.move && hotspots != null
                  ? HotspotLayer(
                      hotspots: hotspots,
                      scale: s,
                      outlined: view.showHotspots,
                      onTap: _tap,
                      onMiss: (x, y) =>
                          model.tried(record.key, TriedWidget.at(frame.tree, x, y)).ignore(),
                    )
                  : null,
            ),
          ),
        ),
        // The fold, beside the frame and not over it: a strip laid over the screen hid what a
        // reviewer would comment on, and the hotspots under it.
        if (session.previousPageFrame != null)
          Positioned(
            left: 0,
            right: 0,
            top: top - _strip,
            height: _strip,
            child: _FoldStrip.up(onPressed: session.previousPage),
          ),
        if (_FoldStrip.below(record.below, session.nextPageFrame, session.nextPage)
            case final strip?)
          Positioned(left: 0, right: 0, top: top + tileH * s, height: _strip, child: strip),
        if (draft != null && draft.frame == record.key)
          Builder(
            builder: (context) {
              final at = Composer.beside(
                Offset(
                  left + (Board.bezel + draft.at.x) * s,
                  top + (Board.tileLabel + Board.bezel + draft.at.y) * s,
                ),
                size,
              );
              return Positioned(
                key: ValueKey(('composer', draft.frame, draft.at)),
                left: at.dx,
                top: at.dy,
                child: Composer(model: model, view: view, draft: draft),
              );
            },
          ),
      ],
    );
  }

  /// Follows [hotspot]. Why the preview could not go where it leads is said in the notes, as
  /// long as it stays ([PreviewSession.stayed], [_saidOf]).
  ///
  /// A tap not followed is kept as a place tried (DESIGN D22): the owner learns where a
  /// reviewer expected the app to go. Kept on the frame it was tapped on, read before
  /// following it. Whether it was kept is not said to the reviewer: the log is the owner's,
  /// and a tap that failed to be kept is sent again the next time ([CanvasModel.tried]).
  void _tap(Hotspot hotspot) {
    final on = session.current.record.key;
    final result = session.follow(hotspot);
    if (result is! Moved) model.tried(on, TriedHotspot(hotspot)).ignore();
  }

  /// Why a tap on [hotspot] left the preview where it is, or null when nothing need be said.
  static String? _saidOf(Hotspot hotspot, TapResult result) => switch (result) {
    Moved() => null,
    NotRendered(:final uri) => 'This goes to $uri, which this round did not render.',
    // A tap a frame of this round shows the screen after moved there ([PreviewSession]).
    // One that stayed was captured for another frame of the screen and not this one, or
    // not captured at all, and the two are said apart.
    StayedPut(lead: ChangesHere(after: _?)) =>
      'Tapping ${_named(hotspot)} changes the screen in place. Galley captured what it '
          'shows, but this round has no frame of it here.',
    StayedPut(lead: ChangesHere()) =>
      'Tapping ${_named(hotspot)} changes the screen in place (a dialog, a sheet, a menu or '
          'its own state). Galley did not capture what it shows.',
    // Moved, when the frame shown is the screen after a tap. One that stayed is on the screen
    // as the app opens it, which no tap came before.
    StayedPut(lead: GoesBack()) =>
      'Tapping ${_named(hotspot)} goes back to the screen before a tap, and this frame shows '
          'none.',
    StayedPut(lead: StaysHere()) => 'Tapping ${_named(hotspot)} changed nothing Galley could see.',
    // The reason in brackets: it often has a colon of its own ("did not open again: ...").
    StayedPut(lead: LeadUnknown(:final reason)) =>
      'Galley does not know what ${_named(hotspot)} does ($reason).',
    StayedPut(lead: LeadsTo()) => null,
  };
}

/// The mouse wheel over the preview, moving a page at a time ([WheelPager], DESIGN D25).
class _WheelPaging extends StatefulWidget {
  const _WheelPaging({required this.session, required this.child});

  final PreviewSession session;
  final Widget child;

  @override
  State<_WheelPaging> createState() => _WheelPagingState();
}

class _WheelPagingState extends State<_WheelPaging> {
  final _pager = WheelPager();

  @override
  Widget build(BuildContext context) => Listener(
    onPointerSignal: (event) {
      if (event is! PointerScrollEvent) return;
      switch (_pager.feed(event.scrollDelta.dy, event.timeStamp)) {
        case 1:
          widget.session.nextPage();
        case -1:
          widget.session.previousPage();
      }
    },
    child: widget.child,
  );
}

/// A strip at the fold of the frame shown (DESIGN D25): at its foot when there is more below,
/// and at its head when it is a page below another.
///
/// Where the round captured the page below, the strip moves to it. Where it did not, the strip
/// says so, and how far the screen goes on: a screen cut at the fold must not pass for one that
/// ends there.
class _FoldStrip extends StatelessWidget {
  const _FoldStrip._({super.key, required this.child});

  /// The strip at the head of a page, moving up to the one above it.
  _FoldStrip.up({required VoidCallback onPressed})
    : this._(
        key: const ValueKey('preview back up'),
        child: TextButton.icon(
          onPressed: onPressed,
          icon: const Icon(Icons.arrow_upward, size: 16),
          label: const Text('Back up'),
        ),
      );

  /// The strip at the foot of a frame [below] says has more below, or null when it has none
  /// or the round measured none (one packed before 0.5.17). With [next], the page below, it
  /// moves there by [onNext]; without, it says that page was not captured.
  static _FoldStrip? below(Below? below, RoundFrame? next, VoidCallback onNext) {
    if (below == null || !below.more) return null;
    if (next != null) {
      return _FoldStrip._(
        key: const ValueKey('preview more below'),
        child: TextButton.icon(
          onPressed: onNext,
          icon: const Icon(Icons.arrow_downward, size: 16),
          label: const Text('More below'),
        ),
      );
    }
    return _FoldStrip._(
      key: const ValueKey('preview not captured below'),
      child: Tooltip(
        message: "How many pages are captured is set by the app's GalleyHost.scrollPages.",
        child: Text(
          'About ${below.extent.round()} pt more below, which this round did not capture.',
          style: const TextStyle(fontSize: 13, color: Color(0xFF5F5F5F)),
        ),
      ),
    );
  }

  final Widget child;

  @override
  Widget build(BuildContext context) => Center(child: child);
}

/// [hotspot] by its name ([tapName]), or "this", the one under the reviewer's cursor, when it
/// has none. Named so a message read after the tap still says which tap it was about (asked
/// for by the first adopting app).
String _named(Hotspot hotspot) => tapName(hotspot, unnamed: 'this');

class _Note extends StatelessWidget {
  const _Note(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: const BoxDecoration(
      color: Color(0xFFFFF4D6),
      border: Border(bottom: BorderSide(color: Color(0xFFE8D7A8))),
    ),
    child: Row(
      children: [
        const Icon(Icons.info_outline, size: 16, color: Color(0xFF8A6D1F)),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
      ],
    ),
  );
}

/// Beside the preview: every way the round's frames vary, each to choose, in two groups that
/// behave differently ([PreviewSession]).
///
/// "This screen" holds its state and variant, which the next screen may not have. "Everywhere"
/// holds the rest, which stay chosen as the reviewer clicks through, and says so with a globe,
/// so a reviewer who turned on 2.0× text knows it is still on three screens later.
class Variations extends StatelessWidget {
  /// The variations of [session].
  const Variations({super.key, required this.session, this.keyboard = true});

  /// Where the preview is.
  final PreviewSession session;

  /// Whether the footer names the C key and says click: false on a screen too narrow for the
  /// panel beside the frame, a phone's, where it says tap and names the comment button alone.
  /// Observed on 0.5.31: a phone, which has no C key, was told to press it. Rejected: asking
  /// whether a keyboard is attached, which a browser does not say; a narrow desktop window is
  /// told of the button alone, which still works there, as C does.
  final bool keyboard;

  /// What a reviewer calls [axis].
  static String axisName(String axis) => switch (axis) {
    'scenario' => 'State',
    'variant' => 'Variant',
    'device' => 'Device',
    'text-scale' => 'Text size',
    'brightness' => 'Theme',
    'platform' => 'Platform',
    'locale' => 'Language',
    _ => axis,
  };

  /// What a reviewer calls [value] of [axis]: a device by its name, a text scale as a factor.
  static String valueName(PreviewSession session, String axis, String value) => switch (axis) {
    'device' =>
      session.frames.map((f) => f.record.device).where((d) => d.id == value).firstOrNull?.name ??
          value,
    'text-scale' => '$value×',
    _ => value,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final axes = session.axes;
    final local = [
      for (final a in PreviewSession.local)
        if (axes.contains(a) || session.wanted.containsKey(a)) a,
    ];
    final everywhere = [
      for (final a in axes)
        if (!PreviewSession.isLocal(a)) a,
    ];
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      children: [
        Text('This screen', style: theme.textTheme.titleSmall),
        Text(
          'Its state and variant. The next screen shows its own when it has no such one.',
          style: muted,
        ),
        for (final a in local) _axis(context, a),
        const SizedBox(height: 16),
        const Divider(height: 1),
        const SizedBox(height: 12),
        Row(
          children: [
            const Icon(Icons.public, size: 18),
            const SizedBox(width: 6),
            Text('Everywhere', style: theme.textTheme.titleSmall),
          ],
        ),
        Text('Stays on as you click through the app.', style: muted),
        if (everywhere.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Every frame of this round was rendered one way: nothing to vary.',
              style: muted,
            ),
          ),
        for (final a in everywhere) _axis(context, a),
        const SizedBox(height: 16),
        const Divider(height: 1),
        const SizedBox(height: 12),
        Text(
          key: const ValueKey('preview how'),
          keyboard
              ? 'Click the app to move through it. To comment, press C, or the comment button, '
                    'and click what the comment is about.'
              : 'Tap the app to move through it. To comment, tap the comment button, then what '
                    'the comment is about.',
          style: muted,
        ),
      ],
    );
  }

  Widget _axis(BuildContext context, String axis) {
    final theme = Theme.of(context);
    return Padding(
      key: ValueKey('axis $axis'),
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(axisName(axis), style: theme.textTheme.labelMedium),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [for (final v in session.valuesOf(axis)) _chip(axis, v)],
          ),
        ],
      ),
    );
  }

  /// A value to choose. One this screen was not rendered with, given the rest as chosen, is
  /// still offered (it holds for the screens after) but drawn faint, and says so.
  Widget _chip(String axis, String value) {
    final rendered = session.rendered(axis, value);
    final chip = ChoiceChip(
      key: ValueKey('choose $axis $value'),
      label: Text(
        valueName(session, axis, value),
        style: rendered ? null : const TextStyle(color: Color(0xFF9A9A9A)),
      ),
      selected: session.wanted[axis] == value,
      onSelected: (_) => session.choose(axis, value),
    );
    return rendered
        ? chip
        : Tooltip(
            message:
                'This screen was not rendered so with the rest as chosen: its nearest frame '
                'is shown, and the choice holds for the screens after.',
            child: chip,
          );
  }
}
