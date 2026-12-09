import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

// How a pointer moves the board, as a design tool's does (DESIGN D20): the wheel pans, Shift
// and the wheel pan across, Cmd or Ctrl and the wheel, or a pinch, zoom about the pointer. Pure
// functions of a transform, so the arithmetic is tested without a pointer.

/// How much wheel is a factor of e in zoom: Flutter's own [InteractiveViewer.scaleFactor], so a
/// Cmd or Ctrl wheel notch zooms as far as the viewer's did before it was the wheel's to give
/// up, and a browser's pinch (sent as a Ctrl wheel) as far as it always has.
const wheelZoomDivisor = 200.0;

/// The pan, in screen pixels, a wheel turn of [scroll] is.
///
/// A turn of the wheel moves the board the way a page moves: the content follows the scroll, so
/// a positive [Offset.dy] (down) moves the board up. With [shift] held the vertical turn is a
/// horizontal one, as in Figma. The turn is also taken from [Offset.dx], which is what macOS
/// itself sends for Shift and a mouse wheel and what a tilting wheel or a trackpad sends: both
/// are the same pan across, so a turn with both is their sum rather than either alone.
Offset wheelPan(Offset scroll, {required bool shift}) =>
    shift ? Offset(-(scroll.dx + scroll.dy), 0) : -scroll;

/// The zoom factor of a wheel turn of [scroll]: one for a turn with no vertical part.
double wheelZoom(Offset scroll) => math.exp(-scroll.dy / wheelZoomDivisor);

/// [m] moved by [delta] screen pixels, whatever its zoom: a pan is in the pixels the reviewer
/// sees, so it is as far at 6% as at 100%.
Matrix4 panned(Matrix4 m, Offset delta) =>
    Matrix4.translationValues(delta.dx, delta.dy, 0)..multiply(m);

/// [m] zoomed by [factor] about the screen point [focal], which stays where it is: the scene
/// under it is the scene under it after. The zoom is held within [min] and [max], so a factor
/// that would pass either is the part of it that fits.
///
/// Scales z with x and y, as [BoardViewState.scale] reads the zoom from the largest of the
/// three (see there).
Matrix4 zoomedAt(
  Matrix4 m,
  Offset focal,
  double factor, {
  required double min,
  required double max,
}) {
  final scale = m.getMaxScaleOnAxis();
  final f = (scale * factor).clamp(min, max) / scale;
  return Matrix4.identity()
    ..translateByDouble(focal.dx, focal.dy, 0, 1)
    ..scaleByDouble(f, f, f, 1)
    ..translateByDouble(-focal.dx, -focal.dy, 0, 1)
    ..multiply(m);
}
