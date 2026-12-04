import 'frame_key.dart';
import 'hotspot.dart';
import 'label.dart';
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

/// In both, and its pixels differ, or, when [unseen], its pixels are the same and what a screen
/// reader and a tap find on it, or where a tap on it leads, differs (DESIGN D37).
final class FrameChanged extends FrameChange {
  /// [key], changed where it is drawn, or, given [how], only where it is not.
  const FrameChanged(super.key, {this.how});

  /// How it changed where no pixel shows, in words, or null when its pixels differ: what a
  /// screen reader and a tap find ([FrameRecord.semantics]), or which tap leads elsewhere, and
  /// where ([FrameRecord.hotspots]). A reviewer looking at the frame sees nothing new on it, so
  /// it is told what to look for. Observed on the first adopting app: ten frames said "changed
  /// unseen" and nothing more, and its owner rendered the screen twice to find which tap it was.
  ///
  /// Rejected: a flag beside it, which could say unseen with no how; the flag is read from it.
  final String? how;

  /// Whether no pixel shows the change, so [how] says what does.
  bool get unseen => how != null;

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
/// its pixels alone ([FrameSame.pixelsAlone]), with why. So is a frame where a tap that both
/// rounds followed leads somewhere else ([FrameRecord.hotspots]).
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

/// [now], whose pixels are those of [then], compared by what a screen reader and a tap find,
/// and by where its taps lead.
FrameChange _samePixels(
  FrameRecord then,
  FrameRecord now, {
  required int sinceN,
  required int shownN,
}) => switch ((
  then.semantics,
  now.semantics,
  _leadElsewhere(then, now, sinceN: sinceN, shownN: shownN),
)) {
  (final a?, final b?, _) when a != b => FrameChanged(
    now.key,
    how: 'what a screen reader says or a tap finds on it differs from round $sinceN',
  ),
  (_, _, final elsewhere?) => FrameChanged(now.key, how: elsewhere),
  (null, _, _) => FrameSame(now.key, pixelsAlone: _unread(sinceN)),
  (_, null, _) => FrameSame(now.key, pixelsAlone: _unread(shownN)),
  _ => FrameSame(now.key),
};

/// Which tap on the frame leads somewhere else in [now], round [shownN], than in [then], round
/// [sinceN], in words, or null when none does; each frame's hotspots are paired in the order its semantics
/// list them (DESIGN D37). The first is named, and the rest counted. A feature that sends a button to
/// another screen already in the round changes no pixel, no label and no action, so neither
/// digest finds it, and the screen it now leads to is not new either: nothing else would show
/// it as touched.
///
/// Only a lead both rounds know is compared. One Galley did not find out ([LeadUnknown]), as
/// for a frame's taps past the first it explores, can neither make a change nor rule one out,
/// and the frame is the same by the rest. Rejected: counting such a frame as same by its pixels
/// alone, which on a frame with more taps than are explored would be every round, and would
/// bury the frames whose semantics were not read at all. Taps listed in another number differ.
/// Null in either round, as before 0.5.3, compares nothing.
///
/// A tap's [Lead.after] is left out: the frame it names is compared on its own, and its value
/// comes from the tapped widget's id, whose line and column any edit above it moves.
String? _leadElsewhere(
  FrameRecord then,
  FrameRecord now, {
  required int sinceN,
  required int shownN,
}) {
  final (was, is_) = (then.hotspots, now.hotspots);
  if (was == null || is_ == null) return null;
  if (was.length != is_.length) {
    return 'round $shownN offers ${_taps(is_.length)} on it, where round $sinceN offered '
        '${was.length}';
  }
  final elsewhere = [
    for (var i = 0; i < was.length; i++)
      if ((_where(was[i].leads), _where(is_[i].leads)) case (final a?, final b?) when a != b) i,
  ];
  if (elsewhere.isEmpty) return null;
  final i = elsewhere.first;
  final more = elsewhere.length - 1;
  final name = switch (is_[i].label == null ? null : shortLabel(is_[i].label!)) {
    final label? => 'a tap on "$label"',
    null => 'its unlabelled tap ${i + 1} of ${is_.length}',
  };
  // Each round's words as [Hotspot.does] has them, in the present: put in the past ("went
  // to"), they would be rewritten from its words, and drift when its words do.
  return '$name: in round $sinceN it ${was[i].does}, in round $shownN it ${is_[i].does}'
      '${switch (more) {
        0 => '',
        1 => '; and 1 more tap leads elsewhere',
        _ => '; and $more more taps lead elsewhere',
      }}';
}

String _taps(int n) => n == 1 ? '1 tap' : '$n taps';

/// Where [lead] goes, as two rounds compare it, or null when it is not known.
String? _where(Lead lead) => switch (lead) {
  LeadsTo(:final uri) => 'to $uri',
  ChangesHere() => 'changes',
  StaysHere() => 'stays',
  GoesBack() => 'back',
  LeadUnknown() => null,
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
