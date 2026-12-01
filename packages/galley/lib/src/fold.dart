import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The screen's main scroll view: what a page below the fold scrolls, and what a frame's
/// [below] measures (DESIGN D25).
///
/// The vertical scroll view going down that a tap at its middle reaches, so not one under a
/// dialog's barrier or in a tab not shown, and of those the one with the largest area in view,
/// the first in the tree among equals: a screen's list, not a short list inside one of its
/// cards. Rejected: the [PrimaryScrollController]'s, which an app need not use (a `ListView`
/// with a controller of its own is not primary), and which is the page's under an open sheet.
/// Not covered: a horizontal or reversed one (a carousel, a chat), which has no "below".
final class MainScroll {
  const MainScroll._(this.position);

  /// The main scroll view of what [tester] shows, or null when it has none.
  static MainScroll? of(WidgetTester tester) {
    final view = tester.view;
    final screen = Offset.zero & (view.physicalSize / view.devicePixelRatio);
    ScrollableState? main;
    var mainArea = 0.0;
    for (final element in find.byType(Scrollable).hitTestable().evaluate()) {
      final state = (element as StatefulElement).state as ScrollableState;
      final position = state.position;
      if (state.axisDirection != AxisDirection.down ||
          !position.hasContentDimensions ||
          !position.hasPixels) {
        continue;
      }
      final box = element.renderObject;
      if (box is! RenderBox || !box.hasSize) continue;
      final inView = (box.localToGlobal(Offset.zero) & box.size).intersect(screen);
      final area = inView.isEmpty ? 0.0 : inView.width * inView.height;
      if (area > mainArea) {
        main = state;
        mainArea = area;
      }
    }
    return main == null ? null : MainScroll._(main.position);
  }

  /// Where it is scrolled to.
  final ScrollPosition position;

  /// How far down a page goes: seven eighths of the view, so a row the fold cuts is whole on
  /// the next page. Rejected: the whole view, which leaves that row half on each page and
  /// whole on neither.
  static const pageFraction = 7 / 8;

  /// Logical pixels of content below the view: 0 under one, which no page could show and
  /// which floating point leaves at the end of a list.
  double get below => belowOf(max: position.maxScrollExtent, pixels: position.pixels);

  /// What is left below a view scrolled to [pixels] of [max]: 0 under one logical pixel.
  @visibleForTesting
  static double belowOf({required double max, required double pixels}) {
    final rest = max - pixels;
    return rest < 1 ? 0 : rest;
  }

  /// Scrolls a page down, and no further than the end: a jump past it would be put back by
  /// the scroll physics as an animation, which the settle would have to wait out. The caller
  /// settles: a list builds the
  /// rows that come into view on the next frame, and its end moves as it does.
  void pageDown() => position.jumpTo(
    math.min(position.pixels + position.viewportDimension * pageFraction, position.maxScrollExtent),
  );
}
