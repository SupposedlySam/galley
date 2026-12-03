import 'frame_key.dart';
import 'record.dart';
import 'round.dart';

/// How a frame of the round a reviewer is shown compares with the same frame, by key (D5), in
/// a round they saw before (docs/DESIGN.md D17).
sealed class FrameChange {
  const FrameChange(this.key);

  /// The frame.
  final FrameKey key;
}

/// In the round shown, and not in the earlier one.
final class FrameAdded extends FrameChange {
  /// [key], new.
  const FrameAdded(super.key);

  @override
  String toString() => 'FrameAdded($key)';
}

/// In both, and its pixels differ, or, when [unseen], its pixels are the same and what a
/// screen reader and a tap find on it differs (DESIGN D37).
final class FrameChanged extends FrameChange {
  /// [key], changed where it is drawn, or, when [unseen], only where it is not.
  const FrameChanged(super.key, {this.unseen = false});

  /// Whether no pixel shows the change: a label a screen reader says, an action, a hit area
  /// ([FrameRecord.semantics]). A reviewer looking at the frame sees nothing new on it.
  final bool unseen;

  @override
  String toString() => unseen ? 'FrameChanged($key, unseen)' : 'FrameChanged($key)';
}

/// In both, with the same pixels, and the same semantics unless [pixelsAlone] says why they
/// were not compared.
final class FrameSame extends FrameChange {
  /// [key], the same; by its pixels alone when [pixelsAlone] says why.
  const FrameSame(super.key, {this.pixelsAlone});

  /// Why what a screen reader and a tap find on it was not compared, or null when it was, and
  /// is the same. A change no pixel shows may be there (DESIGN D37): said, never read as none.
  final String? pixelsAlone;

  @override
  String toString() => 'FrameSame($key)';
}

/// In the earlier round, and not in the round shown: its screen, state or device left the
/// plan, or the round was filtered.
final class FrameGone extends FrameChange {
  /// [key], gone.
  const FrameGone(super.key);

  @override
  String toString() => 'FrameGone($key)';
}

/// In both, and not compared: one of the two has no digest of its pixels, and [why] says
/// which. Never read as the same.
final class FrameUncompared extends FrameChange {
  /// [key], not compared, because of [why].
  const FrameUncompared(super.key, this.why);

  /// Why not.
  final String why;

  @override
  String toString() => 'FrameUncompared($key, $why)';
}

/// Every frame of [shown], round [shownN], as it compares with [since], round [sinceN]: one
/// change per frame of [shown], in its order, then a [FrameGone] for each frame of [since] that
/// [shown] does not have, in [since]'s order.
///
/// Changed means the pixels differ ([FrameRecord.pixels]): the packer renders every frame twice
/// and refuses one that differs (D4), so pixels that differ between rounds are the app's
/// change, not a clock or an animation. Every frame is returned, the same ones too, so a
/// caller counts what it looked at.
///
/// The same pixels are then told apart by what a screen reader and a tap find
/// ([FrameRecord.semantics], DESIGN D37): a frame whose digests of them differ changed where no
/// pixel shows ([FrameChanged.unseen]), and one either round has no digest of is the same by
/// its pixels alone ([FrameSame.pixelsAlone]), with why.
///
/// Rejected: comparing the trees. A colour or an image changes no box, and any edit above a
/// widget moves the source line the tree keeps of it.
List<FrameChange> changesSince(
  List<RoundFrame> since,
  List<RoundFrame> shown, {
  required int sinceN,
  required int shownN,
}) {
  final before = {for (final f in since) f.record.key: f.record};
  final now = {for (final f in shown) f.record.key};
  return [
    for (final f in shown)
      switch ((before[f.record.key]?.pixels, f.record.pixels)) {
        _ when !before.containsKey(f.record.key) => FrameAdded(f.record.key),
        (null, _) => FrameUncompared(
          f.record.key,
          _undigested(before[f.record.key]!.image, sinceN),
        ),
        (_, null) => FrameUncompared(f.record.key, _undigested(f.record.image, shownN)),
        (final a?, final b?) when a != b => FrameChanged(f.record.key),
        _ => _samePixels(before[f.record.key]!, f.record, sinceN: sinceN, shownN: shownN),
      },
    for (final f in since)
      if (!now.contains(f.record.key)) FrameGone(f.record.key),
  ];
}

/// [now], whose pixels are those of [then], compared by what a screen reader and a tap find.
FrameChange _samePixels(
  FrameRecord then,
  FrameRecord now, {
  required int sinceN,
  required int shownN,
}) => switch ((then.semantics, now.semantics)) {
  (null, _) => FrameSame(now.key, pixelsAlone: _unread(sinceN)),
  (_, null) => FrameSame(now.key, pixelsAlone: _unread(shownN)),
  (final a?, final b?) => a == b ? FrameSame(now.key) : FrameChanged(now.key, unseen: true),
};

String _unread(int n) =>
    'round $n has no digest of what a screen reader and a tap find on it: it was packed before '
    '0.5.34, with semantics off, or its two renders read them differently';

String _undigested(String? image, int n) => image == null
    ? 'nothing was captured of it in round $n'
    : 'round $n did not record a digest of its pixels: it was packed before 0.3.10';

/// How many of [changes] are of each kind, every kind said, so a zero is read as looked at.
///
/// Of those changed, how many no pixel shows, and of those the same, how many by their pixels
/// alone (DESIGN D37), each said when there are any: a reviewer told "2 changed" looks for two
/// frames that look different.
String sinceCounts(List<FrameChange> changes) {
  int count<T extends FrameChange>() => changes.whereType<T>().length;
  final unseen = changes.where((c) => c is FrameChanged && c.unseen).length;
  final pixelsAlone = changes.where((c) => c is FrameSame && c.pixelsAlone != null).length;
  return [
    '${count<FrameChanged>()} changed${unseen > 0 ? ' ($unseen where no pixel shows)' : ''}',
    '${count<FrameAdded>()} new',
    '${count<FrameGone>()} gone',
    '${count<FrameUncompared>()} not compared',
    '${count<FrameSame>()} the same'
        '${pixelsAlone > 0 ? ' ($pixelsAlone by their pixels alone)' : ''}',
  ].join(' · ');
}
