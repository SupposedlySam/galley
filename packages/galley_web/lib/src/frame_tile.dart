import 'dart:math' as math;

import 'package:galley_core/galley_core.dart';
import 'package:material_ui/material_ui.dart';

import 'board.dart';
import 'canvas_model.dart';
import 'canvas_view.dart';
import 'composer.dart';
import 'marks.dart';
import 'widget_choice.dart';

/// One frame in its device's outline, with its caption above, its comments pinned to it, and,
/// with the Comment tool, the widget under the cursor outlined.
///
/// A click on a frame too small to see ([markable]) opens it, whatever the tool. On one large
/// enough, the Comment tool places a comment where it lands, and the Move tool does nothing, so
/// a reviewer can click to look (DESIGN D20).
///
/// The frame's screen is drawn at its logical size, so a point in it is a point in the frame's
/// tree with no conversion: the board's zoom is the [InteractiveViewer]'s, outside it.
class FrameTile extends StatefulWidget {
  /// The tile for [tile].
  const FrameTile({
    super.key,
    required this.tile,
    required this.model,
    required this.shown,
    required this.view,
    required this.scale,
    required this.thumbnail,
    required this.markable,
    required this.onOpen,
    this.onPreview,
    this.overlay,
    this.pinsApart = false,
  });

  /// Which frame, and where.
  final BoardTile tile;

  /// What a reviewer does.
  final CanvasModel model;

  /// The round it is in, with the marks.
  final Shown shown;

  /// The tool in hand, the pins drawn, and the comment being written.
  final CanvasView view;

  /// The board's zoom: pins and outlines keep one size on screen whatever it is.
  final double scale;

  /// Whether it is drawn small: its image decoded small, and its mark count shown large.
  final bool thumbnail;

  /// Whether it is drawn large enough to comment on. When it is not, it outlines no widget, and
  /// a click calls [onOpen].
  final bool markable;

  /// Shows the frame large enough to mark.
  final VoidCallback onOpen;

  /// Opens the frame in the preview, from a button in its caption; no button when null.
  final VoidCallback? onPreview;

  /// Drawn over the screen, under the pins so they stay clickable: the preview's hotspots.
  final Widget? overlay;

  /// Whether its pins are drawn apart from it, by whoever lays it out ([FramePins]). The board
  /// does, after every frame, so a pin that overhangs this frame is not under the next one.
  final bool pinsApart;

  @override
  State<FrameTile> createState() => _FrameTileState();
}

class _FrameTileState extends State<FrameTile> {
  /// The width of the bezel's outline, within [Board.bezel].
  static const _rim = 1.0;

  WidgetNode? _hovered;

  RoundFrame get _frame => widget.tile.frame;
  FrameRecord get _record => _frame.record;

  /// The frame's PNG at [path], fetched in its turn ([FrameImages]) with the headers the galley
  /// gives it: on a server, the member's token (DESIGN D19).
  Widget _image(String path) {
    final file = widget.model.api.file(widget.shown.n, path);
    return Image(
      image: widget.model.images.of(file, width: widget.thumbnail ? 256 : null),
      fit: BoxFit.fill,
      filterQuality: FilterQuality.medium,
      errorBuilder: (context, error, _) => _Card(
        title: 'The image did not load',
        lines: [path, '$error'],
        color: const Color(0xFF5A2A2A),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screen = widget.tile.screen;
    final pins = widget.shown.pinnedOn(_record.key);
    final waiting = pins.where((m) => !m.mark.status.isFinal).length;
    return SizedBox(
      width: screen.width + 2 * Board.bezel,
      height: Board.tileLabel + screen.height + 2 * Board.bezel,
      child: Stack(
        clipBehavior: Clip.none,
        children: [_tile(pins, waiting), if (!widget.pinsApart) _pinsOver()],
      ),
    );
  }

  /// Its pins, over its screen and outside the screen's clip ([FramePins]).
  Widget _pinsOver() => Positioned(
    left: Board.bezel,
    top: Board.tileLabel + Board.bezel,
    width: widget.tile.screen.width,
    height: widget.tile.screen.height,
    child: FramePins(
      tile: widget.tile,
      model: widget.model,
      shown: widget.shown,
      view: widget.view,
      scale: widget.scale,
    ),
  );

  Widget _tile(List<PlacedMark> pins, int waiting) {
    final screen = widget.tile.screen;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(height: Board.tileLabel, child: _caption(pins, waiting)),
        // The rim is drawn inside the bezel, not around it: a border adds its width to the
        // padding, and at `Board.bezel` of padding the tile came out 2 pixels larger than its
        // box. Observed in a widget test: the column overflowed by 2, and the screen was
        // squeezed to 409 of its 411 pixels, so a click landed off the tree's coordinates.
        Container(
          padding: const EdgeInsets.all(Board.bezel - _rim),
          decoration: BoxDecoration(
            color: const Color(0xFF1E1E1E),
            borderRadius: BorderRadius.circular(Board.bezel * 2),
            border: Border.all(color: const Color(0xFFBDBDBD), width: _rim),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(Board.bezel),
            child: SizedBox(width: screen.width, height: screen.height, child: _screen(waiting)),
          ),
        ),
      ],
    );
  }

  /// The tile's caption, with its findings and how many of its marks still wait on someone.
  /// A verified or withdrawn mark is counted apart: it stays pinned (nothing is erased), but a
  /// count in the colour of an open mark that included it would send a reviewer to a frame with
  /// nothing left to do. Observed: a frame whose two marks were verified and withdrawn showed
  /// a red 2.
  ///
  /// The count opens the frame's first comment still waiting, or its first when none is: it
  /// reads as something to tap, and observed on the first adopter's phone, a tap on it that
  /// did nothing read as a canvas that does not answer. Rejected: opening the list of the
  /// frame's comments, which is a tab away from the frame and on a phone is the panel either
  /// way; from the comment, the panel's list is one step back.
  Widget _caption(List<PlacedMark> pins, int waiting) {
    final closed = pins.length - waiting;
    final findings = _record.findings;
    final first = pins.where((m) => !m.mark.status.isFinal).firstOrNull ?? pins.firstOrNull;
    return Row(
      children: [
        Flexible(
          child: Text(
            widget.tile.caption,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, color: Color(0xFF6B6B6B)),
          ),
        ),
        // Since the reviewer's last visit (D17): a frame to look at again says so on the board
        // too, so the reviewer finds it without the list. The same frames say nothing.
        if (switch (widget.model.changeOf(_record.key)) {
              FrameAdded() => 'new',
              FrameChanged(unseen: true) => 'changed unseen',
              FrameChanged() => 'changed',
              FrameUncompared() => 'not compared',
              FrameGone() || FrameSame() || null => null,
            }
            case final since?)
          Padding(
            key: ValueKey('since ${_record.key}'),
            padding: const EdgeInsets.only(left: 6),
            child: Text(since, style: const TextStyle(fontSize: 12, color: Color(0xFF0D99FF))),
          ),
        if (findings.isNotEmpty)
          // Said in words, not left as a bare count: observed, a reviewer asked what the
          // triangle and its number were.
          Tooltip(
            message:
                'What the capture noticed on this frame, for the app\'s developer:\n'
                '${findings.join('\n')}',
            child: Padding(
              padding: const EdgeInsets.only(left: 6),
              child: _Counted(Icons.warning_amber, findings.length, const Color(0xFFB7791F)),
            ),
          ),
        if (first != null)
          Tooltip(
            message: '$waiting open, $closed closed',
            child: InkWell(
              key: ValueKey('comments ${_record.key}'),
              onTap: () => widget.model.select(first.mark.id),
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 2, 2, 2),
                child: waiting > 0
                    ? _Counted(Icons.circle, waiting, statusColor(MarkStatus.open))
                    : _Counted(Icons.check_circle_outline, closed, const Color(0xFF8B8D98)),
              ),
            ),
          ),
        if (widget.onPreview case final preview?)
          Tooltip(
            message: 'Preview: click through the app from here (P)',
            child: InkWell(
              key: ValueKey('preview ${_record.key}'),
              onTap: preview,
              borderRadius: BorderRadius.circular(4),
              child: const Padding(
                padding: EdgeInsets.fromLTRB(6, 2, 2, 2),
                child: Icon(Icons.play_circle_outline, size: 16, color: Color(0xFF6B6B6B)),
              ),
            ),
          ),
      ],
    );
  }

  Widget _screen(int waiting) {
    final record = _record;
    final name = widget.shown.board.nameOf(record.key);
    if (record.status == FrameStatus.error) {
      return _Card(
        title: 'This frame did not render',
        lines: record.errors,
        color: const Color(0xFF5A2A2A),
      );
    }
    final image = record.image;
    final tree = _frame.tree;
    final markable = widget.markable;
    final view = widget.view;
    final commenting = markable && view.tool == CanvasTool.comment;
    final draft = switch (view.draft) {
      final d? when d.frame == record.key => d,
      _ => null,
    };
    final screen = MouseRegion(
      cursor: view.panHeld
          ? SystemMouseCursors.grab
          : !markable
          ? SystemMouseCursors.zoomIn
          : !commenting || tree == null
          ? MouseCursor.defer
          : SystemMouseCursors.precise,
      onHover: (e) =>
          _hover(commenting ? tree?.deepestAt(e.localPosition.dx, e.localPosition.dy) : null),
      onExit: (_) => _hover(null),
      child: GestureDetector(
        // With Space held a click is the start of a pan that did not move: it marks nothing and
        // opens nothing. Rejected: leaving it to the drag, which is cancelled only once the
        // pointer has moved past the slop, so a still click would have commented.
        onTapUp: (e) => switch ((markable, view.tool)) {
          _ when view.panHeld => null,
          (false, _) => widget.onOpen(),
          (true, CanvasTool.comment) => _comment(context, tree, e.localPosition),
          // Move, on a frame already large: a click to look, which leaves nothing.
          (true, CanvasTool.move) => view.cancelDraft(),
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (image == null)
              const _Card(
                title: 'No image was captured',
                lines: ['Its widgets can still be commented on, from the tree.'],
                color: Color(0xFF2A3A5A),
              )
            else
              _image(image),
            if (_hovered case final node? when commenting && draft == null)
              _Outline(node, scale: widget.scale),
            if (draft != null) _Outline(draft.chosen.node, scale: widget.scale, chosen: true),
            ?widget.overlay,
            if (widget.thumbnail)
              _Name(name, scale: widget.scale, fitting: widget.tile.screen.width),
            if (widget.thumbnail && waiting > 0)
              Center(
                child: _Count(waiting, scale: widget.scale, fitting: widget.tile.screen.width),
              ),
          ],
        ),
      ),
    );
    // A thumbnail's name is cut to fit; the whole of it is a hover away.
    return widget.thumbnail ? Tooltip(message: name, child: screen) : screen;
  }

  void _hover(WidgetNode? node) {
    if (!identical(node, _hovered)) setState(() => _hovered = node);
  }

  void _comment(BuildContext context, FrameTree? tree, Offset at) {
    if (tree == null) {
      return sayNothingThere(
        context,
        'This frame has no widget tree, so nothing in it can take a comment.',
      );
    }
    final placed = widget.view.startDraft(_record.key, (
      x: at.dx,
      y: at.dy,
    ), tree.allAt(at.dx, at.dy));
    if (!placed) sayNothingThere(context, 'Nothing was captured at that point.');
  }
}

/// A frame's pins, and the one a comment being written is placed with, laid out over the
/// frame's screen: a point of it is a point of the frame.
///
/// Nothing here clips them. A pin keeps [Pin.size] screen pixels at every zoom, so on a frame
/// drawn small it is wider than the frame's edge leaves room for. Observed on the first
/// adopter's board, fitted at about 6%: a pin at a frame's top-left corner was drawn inside the
/// screen's rounded clip and showed as a half circle. The board draws these after every frame
/// ([FrameTile.pinsApart]), since a pin unclipped but drawn with its own frame was still under
/// the next frame, 24 board pixels (under two screen pixels) away. What overhangs the screen is
/// drawn, but takes a click only inside it, as a box's children do in Flutter.
///
/// A frame that did not render shows why instead of its screen, and no pin, as before.
class FramePins extends StatelessWidget {
  /// The pins of [tile]'s frame.
  const FramePins({
    super.key,
    required this.tile,
    required this.model,
    required this.shown,
    required this.view,
    required this.scale,
  });

  /// Which frame.
  final BoardTile tile;

  /// What a reviewer does: which mark is selected, and selecting one.
  final CanvasModel model;

  /// The round it is in, with the marks.
  final Shown shown;

  /// The pins drawn, and the comment being written.
  final CanvasView view;

  /// The board's zoom, divided out of each pin.
  final double scale;

  @override
  Widget build(BuildContext context) {
    final record = tile.frame.record;
    final selected = model.selected;
    final draft = switch (view.draft) {
      final d? when d.frame == record.key => d,
      _ => null,
    };
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (record.status != FrameStatus.error)
          for (final m in shown.pinnedOn(record.key))
            if (m.carried.pin case (final x, final y)
                when view.drawsPin(m.mark.status) || selected == m.mark.id)
              _at(
                x,
                y,
                Pin(
                  mark: m.mark,
                  scale: scale,
                  selected: selected == m.mark.id,
                  onTap: () => model.select(m.mark.id),
                ),
              ),
        if (draft != null)
          _at(
            draft.at.x,
            draft.at.y,
            KeyedSubtree(key: const ValueKey('draft pin'), child: draftPin(model.reviewer, scale)),
          ),
      ],
    );
  }

  /// [child] centred on the point ([x], [y]) of the frame.
  static Widget _at(double x, double y, Widget child) => Positioned(
    left: x,
    top: y,
    child: FractionalTranslation(translation: const Offset(-0.5, -0.5), child: child),
  );
}

/// An icon and a count, in a caption. Icons, not characters such as '⚠': Roboto has no such
/// glyph, and the engine would fetch a fallback font for it (web/flutter_bootstrap.js).
class _Counted extends StatelessWidget {
  const _Counted(this.icon, this.count, this.color);

  final IconData icon;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 13, color: color),
      const SizedBox(width: 3),
      Text('$count', style: TextStyle(fontSize: 13, color: color)),
    ],
  );
}

/// A widget's box, and what a designer calls it above it ([WidgetChoice.describe]): the one
/// under the cursor, or, [chosen], the one the comment being written is on.
///
/// The name sits above the box, as Figma's does, so it never covers what it names. Observed:
/// drawn inside, it hid a short label wholly ("at /home" read as "at /"). It goes inside only
/// for a widget at the frame's top edge, where above is off the frame and would be cut.
class _Outline extends StatelessWidget {
  const _Outline(this.node, {required this.scale, this.chosen = false});

  final WidgetNode node;
  final double scale;
  final bool chosen;

  static const _blue = Color(0xFF0D99FF);

  /// The name's height and widest, in screen pixels.
  static const _tagHeight = 17.0, _tagWidth = 280.0;

  @override
  Widget build(BuildContext context) {
    final r = node.rect;
    final above = r.top >= _tagHeight / scale;
    final tag = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: _tagWidth / scale),
      child: ColoredBox(
        color: _blue,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 4 / scale),
          child: Text(
            WidgetChoice.of([node]).single.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12 / scale, color: Colors.white),
            // Exactly [_tagHeight] tall, so the name sits on the box, with no gap.
            strutStyle: StrutStyle(
              fontSize: 12 / scale,
              height: _tagHeight / 12,
              forceStrutHeight: true,
            ),
          ),
        ),
      ),
    );
    return Positioned(
      left: r.left,
      top: r.top,
      width: r.width,
      height: r.height,
      child: IgnorePointer(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: _blue, width: (chosen ? 2.5 : 1.5) / scale),
                  color: _blue.withValues(alpha: chosen ? 0.12 : 0.06),
                ),
              ),
            ),
            Positioned(
              key: ValueKey(above ? 'tag above' : 'tag inside'),
              left: 0,
              top: above ? -_tagHeight / scale : 0,
              child: tag,
            ),
          ],
        ),
      ),
    );
  }
}

/// Which frame a thumbnail is, across its top: its screen, its state and what else sets it
/// apart, in the board's words ([Board.nameOf]).
///
/// Observed on the first adopter: zoomed out, a column's state label and a tile's caption were
/// a pixel or two tall, so a reviewer looking for the empty state of a screen opened frames one
/// by one. Sized as the mark count is, to 14 screen pixels and never past a tenth of the frame.
class _Name extends StatelessWidget {
  const _Name(this.name, {required this.scale, required this.fitting});

  final String name;
  final double scale;
  final double fitting;

  @override
  Widget build(BuildContext context) {
    final size = math.min(14 / scale, fitting / 10);
    return Align(
      alignment: Alignment.topCenter,
      child: IgnorePointer(
        child: Container(
          width: double.infinity,
          padding: EdgeInsets.all(size * 0.3),
          color: const Color(0xCC15181D),
          child: Text(
            name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: size, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

/// How many of a frame's comments are open, drawn large when the board is zoomed out.
///
/// It grows to 14 screen pixels, but its text never past a sixth of the frame's width, so it
/// stays inside the frame. Observed: uncapped at the first adopter's fitted zoom (about 6%),
/// its text was over 200 logical pixels and the badge covered its frame and the next.
class _Count extends StatelessWidget {
  const _Count(this.count, {required this.scale, required this.fitting});

  final int count;
  final double scale;
  final double fitting;

  @override
  Widget build(BuildContext context) {
    final size = math.min(14 / scale, fitting / 6);
    return IgnorePointer(
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: size * 0.7, vertical: size * 0.3),
        decoration: BoxDecoration(
          color: statusColor(MarkStatus.open).withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(size),
        ),
        child: Text(
          '$count open',
          style: TextStyle(fontSize: size, color: Colors.white),
        ),
      ),
    );
  }
}

/// A frame with nothing to draw, and why.
class _Card extends StatelessWidget {
  const _Card({required this.title, required this.lines, required this.color});

  final String title;
  final List<String> lines;
  final Color color;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: color,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
          const SizedBox(height: 8),
          for (final l in lines) Text(l, style: const TextStyle(fontSize: 13)),
        ],
      ),
    ),
  );
}
