import 'dart:math' as math;

import 'package:galley_core/galley_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'board.dart';
import 'canvas_model.dart';
import 'canvas_view.dart';
import 'composer.dart';
import 'frame_tile.dart';
import 'pointer_navigation.dart';

/// The board, panned and zoomed, drawing only what is in view.
///
/// A round of the first adopting app is 155 frames on a board about 20,000 pixels wide. Drawing
/// every frame at every frame would decode 155 PNGs to show the dozen on screen, so only tiles
/// that meet the view (and half a view around it, so a pan does not show blanks) are built.
/// Rejected: a [Stack] of every tile, which is that.
class BoardView extends StatefulWidget {
  /// The board of [shown].
  const BoardView({
    super.key,
    required this.model,
    required this.shown,
    required this.view,
    required this.transform,
    required this.onPreview,
  });

  /// What a reviewer does.
  final CanvasModel model;

  /// The round shown.
  final Shown shown;

  /// The tool in hand, the pins drawn, and the comment being written.
  final CanvasView view;

  /// The board's pan and zoom. The page's, so the toolbar reads the zoom it shows.
  final TransformationController transform;

  /// Opens a frame in the preview (DESIGN D21).
  final void Function(FrameKey frame) onPreview;

  @override
  State<BoardView> createState() => BoardViewState();
}

/// The [BoardView]'s state, which can move the view to a frame.
class BoardViewState extends State<BoardView> {
  TransformationController get _transform => widget.transform;
  Size? _viewport;

  /// How far the board zooms, out and in.
  static const minScale = 0.01, maxScale = 6.0;

  /// Below this scale a frame is a thumbnail: decoded small, and drawn with its mark count.
  static const thumbnailBelow = 0.4;

  Board get _board => widget.model.board ?? widget.shown.board;

  /// Moves the view to [frame] at full size, centred. Nothing happens when the round lacks it.
  void showFrame(FrameKey frame) {
    final tile = _board.tileOf(frame);
    final viewport = _viewport;
    if (tile == null || viewport == null) return;
    final s = _focusScale(tile, viewport);
    final cx = tile.screen.left + tile.screen.width / 2;
    final cy = tile.screen.top + tile.screen.height / 2;
    _transform.value = Matrix4.identity()
      ..translateByDouble(viewport.width / 2 - cx * s, viewport.height / 2 - cy * s, 0, 1)
      ..scaleByDouble(s, s, s, 1);
  }

  /// The frame whose middle is nearest the middle of the view, when it is drawn large enough
  /// to comment on ([_markable]): the one a reviewer is looking at, which the toolbar's Preview
  /// opens. Null before the board is laid out, when it has no frames, and when the nearest is
  /// a thumbnail.
  ///
  /// Not the nearest thumbnail: on the fitted board the frame in the middle is wherever the
  /// layout put it, which is no frame the reviewer chose (observed on the first adopting app).
  /// The page opens [Board.start] instead.
  FrameKey? frameLookedAt() {
    final viewport = _viewport;
    if (viewport == null) return null;
    final key = _nearestMiddle(viewport);
    final tile = key == null ? null : _board.tileOf(key);
    return tile != null && _markable(tile, scale, viewport) ? key : null;
  }

  FrameKey? _nearestMiddle(Size viewport) {
    final inverse = Matrix4.inverted(_transform.value);
    final c = MatrixUtils.transformPoint(inverse, Offset(viewport.width / 2, viewport.height / 2));
    FrameKey? nearest;
    var best = double.infinity;
    for (final row in _board.rows) {
      for (final column in row.columns) {
        for (final t in column.tiles) {
          final d =
              (Offset(t.screen.left + t.screen.width / 2, t.screen.top + t.screen.height / 2) - c)
                  .distanceSquared;
          if (d < best) {
            best = d;
            nearest = t.frame.record.key;
          }
        }
      }
    }
    return nearest;
  }

  /// The zoom [showFrame] shows [tile] at: full size, or smaller when that does not fit.
  static double _focusScale(BoardTile tile, Size viewport) =>
      math.min(1.0, (viewport.height - 48) / tile.screen.height);

  /// Whether a click on [tile] at [scale] raises a mark there, rather than opening the frame.
  ///
  /// A mark is raised only on a frame drawn large enough to see what is clicked: no thumbnail,
  /// or the size [showFrame] gives it if that is smaller (a short window). Observed on the
  /// first adopter: at the fitted zoom (about 6%) a first click opened the composer on a frame
  /// a few pixels wide, offering widgets the reviewer could not see. Rejected: a double click
  /// to open, which nobody finds, and a separate open button, which is one more thing on a
  /// tile already too small to read. The 1% allowance is for rounding in the transform.
  static bool _markable(BoardTile tile, double scale, Size viewport) =>
      scale >= math.min(thumbnailBelow, _focusScale(tile, viewport) * 0.99);

  /// The board's zoom as [InteractiveViewer] reads it: [Matrix4.getMaxScaleOnAxis], the largest
  /// of the x, y and z scales. So every transform set here scales z with x and y, as the
  /// viewer's own zoom does. Observed: one that left z at 1 read as 100% at every zoom out,
  /// so no frame was ever a thumbnail and the flow names stayed too small to read.
  double get scale => _transform.value.getMaxScaleOnAxis();

  /// Zooms by [factor] about the middle of the view, within [minScale] and [maxScale].
  void zoomBy(double factor) {
    final viewport = _viewport;
    if (viewport == null) return;
    _transform.value = zoomedAt(
      _transform.value,
      Offset(viewport.width / 2, viewport.height / 2),
      factor,
      min: minScale,
      max: maxScale,
    );
  }

  /// Zooms to [to] (1 is 100%), about the middle of the view.
  void zoomTo(double to) => zoomBy(to / scale);

  /// Fits the whole board in the view, as it opens, centred in it.
  void fit() {
    if (_viewport case final v?) _fit(v);
  }

  /// Centred, so that [zoomBy], which zooms about the middle of the view, zooms about the
  /// middle of the board. Observed (2026-12-04, on the first adopting app): the board was put
  /// 24 pixels from the top left, and a board wider than the view is tall filled only the
  /// view's top; four presses of + from the fit left nothing of it in view. Rejected: zooming
  /// about the middle of what is in view of the board, which moves the point a zoom keeps
  /// still as the board is panned, so + and - do not undo each other.
  void _fit(Size viewport) {
    _viewport = viewport;
    if (_board.width == 0) return;
    final s = math.min(viewport.width / _board.width, viewport.height / _board.height) * 0.95;
    _transform.value = Matrix4.identity()
      ..translateByDouble(
        (viewport.width - _board.width * s) / 2,
        (viewport.height - _board.height * s) / 2,
        0,
        1,
      )
      ..scaleByDouble(s, s, s, 1);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      if (_viewport == null) _fit(size);
      _viewport = size;
      return ColoredBox(
        color: canvasColor,
        child: ListenableBuilder(
          listenable: widget.view,
          builder: (context, _) => Stack(
            children: [
              Positioned.fill(child: _navigable(_viewer(size))),
              if (widget.view.draft case final d?) _composerAt(d, size),
            ],
          ),
        ),
      );
    },
  );

  /// The board's grey: the neutral a design tool's canvas is, so the frames' own colours are
  /// what stands out (DESIGN D20).
  static const canvasColor = Color(0xFFE9E9E9);

  /// The composer for [draft], beside its pin wherever the board is panned or zoomed to, kept
  /// inside the view: to the pin's right, or its left where the right has no room.
  Widget _composerAt(Draft draft, Size view) => ListenableBuilder(
    key: ValueKey(('composer', draft.frame, draft.at)),
    listenable: _transform,
    builder: (context, child) {
      final tile = _board.tileOf(draft.frame);
      if (tile == null) return const SizedBox.shrink();
      final pin = MatrixUtils.transformPoint(
        _transform.value,
        Offset(tile.screen.left + draft.at.x, tile.screen.top + draft.at.y),
      );
      final at = Composer.beside(pin, view);
      return Positioned(left: at.dx, top: at.dy, child: child!);
    },
    child: Composer(model: widget.model, view: widget.view, draft: draft),
  );

  /// The pointer's navigation of the board, as Figma's is (DESIGN D20), round [viewer].
  ///
  /// Observed on [InteractiveViewer] as it came: the wheel zoomed, Shift and the wheel zoomed,
  /// a sideways turn did nothing, and Cmd or Ctrl made no difference. Drag, and a trackpad's
  /// two-finger drag, already panned, with either tool, and a trackpad's pinch already zoomed.
  /// So the wheel is taken from the viewer: its `scaleEnabled` is off, which stops its wheel
  /// zoom, and the zoom it gave up is done here, for the wheel with Cmd or Ctrl, for a browser's
  /// pinch (a [PointerScaleEvent]), and, from the viewer's own gesture callbacks, for a
  /// trackpad's or a touch screen's pinch. Rejected: a `Listener` over the viewer that undoes
  /// its wheel zoom, because the viewer's own listener runs first and the undo would flicker
  /// through its change; and an `scaleFactor` made huge, which also scales the viewer's
  /// pinch fling.
  Widget _navigable(Widget viewer) => MouseRegion(
    // A hand while Space is held, over what the tiles do not cover: they say it themselves.
    cursor: widget.view.panHeld ? SystemMouseCursors.grab : MouseCursor.defer,
    child: Listener(onPointerSignal: _signal, child: viewer),
  );

  /// A wheel turn or a pinch from the browser: Cmd or Ctrl and the wheel zoom about the pointer,
  /// a plain wheel and Shift and the wheel pan. A trackpad's scroll is the viewer's: it pans
  /// it already, in both directions.
  void _signal(PointerSignalEvent event) {
    switch (event) {
      case PointerScaleEvent(:final localPosition, :final scale):
        _zoomAt(localPosition, scale);
      case PointerScrollEvent(kind: PointerDeviceKind.trackpad):
        break;
      case PointerScrollEvent(:final localPosition, :final scrollDelta):
        final keys = HardwareKeyboard.instance;
        if (keys.isControlPressed || keys.isMetaPressed) {
          _zoomAt(localPosition, wheelZoom(scrollDelta));
        } else {
          _transform.value = panned(
            _transform.value,
            wheelPan(scrollDelta, shift: keys.isShiftPressed),
          );
        }
    }
  }

  void _zoomAt(Offset focal, double factor) =>
      _transform.value = zoomedAt(_transform.value, focal, factor, min: minScale, max: maxScale);

  /// The scale the pinch under way has reached, from the start of the gesture.
  double _pinched = 1;

  void _pinchStart(ScaleStartDetails details) => _pinched = 1;

  /// A pinch: the viewer, with its scale off, does not move the board for it, and passes the
  /// gesture on. Told from a wheel turn (which the viewer also reports here, with no pointers
  /// down) by the pointers it has.
  void _pinch(ScaleUpdateDetails details) {
    if (details.pointerCount == 0 || details.scale == 1.0 && _pinched == 1.0) return;
    final factor = details.scale / _pinched;
    _pinched = details.scale;
    _transform.value = zoomedAt(
      panned(_transform.value, details.focalPointDelta),
      details.localFocalPoint,
      factor,
      min: minScale,
      max: maxScale,
    );
  }

  Widget _viewer(Size size) => InteractiveViewer.builder(
    transformationController: _transform,
    scaleEnabled: false,
    onInteractionStart: _pinchStart,
    onInteractionUpdate: _pinch,
    boundaryMargin: const EdgeInsets.all(double.infinity),
    minScale: minScale,
    maxScale: maxScale,
    builder: (context, viewport) {
      final xs = [viewport.point0.x, viewport.point1.x, viewport.point2.x, viewport.point3.x];
      final ys = [viewport.point0.y, viewport.point1.y, viewport.point2.y, viewport.point3.y];
      final left = xs.reduce(math.min), right = xs.reduce(math.max);
      final top = ys.reduce(math.min), bottom = ys.reduce(math.max);
      final w = right - left, h = bottom - top;
      final view = LogicalRect(left - w / 2, top - h / 2, w * 2, h * 2);
      final scale = this.scale;
      return SizedBox(
        width: _board.width,
        height: _board.height,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            for (final row in _board.rows)
              if (row.rect.overlapWith(view) > 0) ...[
                _flowLabel(row, scale),
                for (final column in row.columns)
                  if (column.rect.overlapWith(view) > 0) ...[
                    _label(column.rect.left, column.rect.top, column.state, 20, scale),
                    for (final tile in column.tiles)
                      if (_outline(tile).overlapWith(view) > 0)
                        Positioned(
                          left: tile.screen.left - Board.bezel,
                          top: tile.screen.top - Board.bezel - Board.tileLabel,
                          child: FrameTile(
                            key: ValueKey(tile.frame.record.key),
                            tile: tile,
                            model: widget.model,
                            shown: widget.shown,
                            view: widget.view,
                            scale: scale,
                            thumbnail: scale < thumbnailBelow,
                            markable: _markable(tile, scale, size),
                            onOpen: () => showFrame(tile.frame.record.key),
                            onPreview: () => widget.onPreview(tile.frame.record.key),
                            pinsApart: true,
                          ),
                        ),
                  ],
              ],
            // Every frame's pins, after every frame: a pin keeps its size on screen, so zoomed
            // out it overhangs its frame, and drawn with it, the next frame covered it
            // (FramePins).
            for (final tile in _board.tiles)
              if (_outline(tile).overlapWith(view) > 0)
                Positioned(
                  left: tile.screen.left,
                  top: tile.screen.top,
                  width: tile.screen.width,
                  height: tile.screen.height,
                  child: FramePins(
                    key: ValueKey('pins ${tile.frame.record.key}'),
                    tile: tile,
                    model: widget.model,
                    shown: widget.shown,
                    view: widget.view,
                    scale: scale,
                  ),
                ),
          ],
        ),
      );
    },
  );

  static LogicalRect _outline(BoardTile t) => LogicalRect(
    t.screen.left - Board.bezel,
    t.screen.top - Board.bezel - Board.tileLabel,
    t.screen.width + 2 * Board.bezel,
    t.screen.height + 2 * Board.bezel + Board.tileLabel,
  );

  /// A flow's name, which must be readable when the whole board is in view: that is when a
  /// reviewer picks a flow to zoom into. It grows to 14 screen pixels, up to the row's label
  /// and the gap above it, and its bottom stays on the row's label line, so it grows up into
  /// the gap and never over the frames. Rejected: capping it like a state's label, which on
  /// the first adopter's round (fitted at about 6%) drew every flow's name 5 pixels tall.
  Widget _flowLabel(BoardRow row, double scale) {
    const room = Board.rowLabel + Board.rowGap;
    return Positioned(
      left: row.rect.left,
      top: row.rect.top + Board.rowLabel - room,
      height: room,
      child: Align(
        alignment: Alignment.bottomLeft,
        child: Text(
          row.name,
          maxLines: 1,
          style: TextStyle(
            fontSize: (14 / scale).clamp(40, room * 0.8),
            fontWeight: FontWeight.w500,
            color: const Color(0xFF5C5C5C),
          ),
        ),
      ),
    );
  }

  /// A label that stays readable when zoomed out, growing to 12 screen pixels, but never past
  /// twice its size: further out it would cover the frames under it.
  Widget _label(double left, double top, String text, double size, double scale) => Positioned(
    left: left,
    top: top,
    child: Text(
      text,
      style: TextStyle(
        fontSize: (12 / scale).clamp(size, size * 2),
        fontWeight: FontWeight.w500,
        color: const Color(0xFF5C5C5C),
      ),
    ),
  );
}
