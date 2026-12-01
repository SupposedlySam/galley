/// Turns the mouse wheel's deltas into one page at a time (DESIGN D25).
///
/// A preview shows a page, not a scroll offset: the wheel moves to the next page or the one
/// above. One gesture moves one page. A trackpad's flick sends dozens of deltas, and its
/// momentum goes on sending them after the fingers lift, so a move is made once the deltas
/// add up to [threshold], and every delta after it is spent until the wheel has been [quiet]
/// for a while. Rejected: a page per delta, which ran a trackpad flick to the last page; and a
/// fixed cooldown after a move, which a long momentum tail outlasted and then paged again.
///
/// Pure, with no widgets and no clock of its own: the page feeds it each event's time stamp,
/// and a test feeds it times of its own.
final class WheelPager {
  /// A pager that moves once deltas add up to [threshold], and after a move waits for [quiet].
  WheelPager({this.threshold = 50, this.quiet = const Duration(milliseconds: 250)});

  /// How far the wheel must turn, in logical pixels, before a page is moved. A mouse's notch
  /// is 100 on the web, so one notch moves a page; a trackpad's small deltas add up to it.
  final double threshold;

  /// How long the wheel must be still, after a move, before it moves a page again.
  final Duration quiet;

  double _sum = 0;
  Duration? _last;
  bool _spent = false;

  /// Feeds one wheel event, [dy] down at [at]: returns 1 to move a page down, -1 up, and 0 to
  /// stay.
  int feed(double dy, Duration at) {
    final last = _last;
    _last = at;
    if (last == null || at - last >= quiet) {
      // A new gesture: what the last one added up to, or spent, is not carried into it.
      _spent = false;
      _sum = 0;
    }
    if (_spent) return 0;
    // A turn the other way starts over: a reviewer who changes their mind is not owed the
    // first direction's remainder.
    if (_sum != 0 && dy.sign != _sum.sign) _sum = 0;
    _sum += dy;
    if (_sum.abs() < threshold) return 0;
    final move = _sum.sign.toInt();
    _sum = 0;
    _spent = true;
    return move;
  }
}
