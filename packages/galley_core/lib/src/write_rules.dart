import 'dart:convert';

import 'feature.dart';
import 'frame_key.dart';
import 'mark.dart';
import 'provenance.dart';
import 'refused.dart';
import 'tried.dart';
import 'verdict.dart';

/// The longest note a mark or an event may carry, in Unicode code points.
///
/// A limit set, not defaulted (DESIGN D15): a server's text field has none of its own, and a
/// note is shown whole in every reviewer's thread and handed whole to the owner's agent by
/// `pull --json`. Applied when a note is written, never when one is read: a note already
/// stored is not made unreadable by a later, lower limit.
const maxNoteLength = 4000;

/// Why a new mark's [note] is refused, or null. It says what is wrong, within [maxNoteLength].
///
/// Here, in the core, because a local galley and a server both take new marks, and the two
/// must refuse the same notes. Rejected: the check in each, which is how one would come to
/// take a note the other refuses.
String? markNoteRefusal(String note) =>
    note.trim().isEmpty ? 'a mark says what is wrong' : _tooLong('a mark', note);

/// Why [event] is refused before it is applied, or null: its note is within [maxNoteLength].
///
/// Whether the event may be recorded on the mark at all, and whether its note may be empty,
/// are [MarkEvent]'s rules, which [Mark.record] applies.
String? eventRefusal(MarkEvent event) => switch (event) {
  Answered(:final answer) => _tooLong('an answer', answer.note),
  Reopened(:final note) => _tooLong('a reopen', note),
  Withdrawn(:final note) => _tooLong('a withdrawal', note),
  Verified() || Repinned() => null,
};

/// Why [repin] is refused in a galley whose newest finished round is [newest], with the frames
/// [frames], or null: it is pinned in that round, on one of its frames (DESIGN D24).
///
/// Only the newest round, as a new mark is: a mark pinned in an older round would be placed
/// behind where the newer one already carried it, and [placedNow] would not show it. Here, in
/// the core, as [triedRefusal] is: a local galley and a server must refuse the same pins.
String? repinRefusal(Repinned repin, {required int? newest, required Iterable<FrameKey> frames}) {
  if (newest == null) return 'the galley has no finished round to pin a mark in';
  if (repin.round != newest) {
    return 'round ${repin.round} is not the newest finished round, $newest; pin it in that';
  }
  if (!frames.contains(repin.frame)) return 'round ${repin.round} has no frame ${repin.frame}';
  return null;
}

/// Why a verdict by [by] is refused in a galley whose reviewers are [reviewers], or null: [by]
/// is one of them (DESIGN D50).
///
/// Only a reviewer gives a verdict, as on a server (D34, D36), so an agent working on a feature
/// cannot approve it under its own name. A person who asks their agent to approve gives the
/// verdict as themselves, through it ([RoundVerdict.via]). When who reviews the galley is not
/// known, no verdict is taken, and the refusal says why: an unknown list is not a list that
/// lets everyone in. The names are matched exactly, as a server's aliases are, and the
/// refusal lists them, so a misspelt name is plain.
String? verdictByRefusal(String by, Recorded<List<String>> reviewers) => switch (reviewers) {
  Known(value: final names) when names.contains(by.trim()) => null,
  Known(value: []) => 'only a reviewer gives a verdict, and this galley has none',
  Known(value: final names) =>
    'only a reviewer gives a verdict, and ${by.trim()} is not one of this galley\'s: '
        '${names.join(', ')}',
  Unrecorded(:final reason) =>
    'only a reviewer gives a verdict, and who reviews this galley is not known ($reason)',
};

/// What [verdictRefusal] knows of the feature a verdict's round was pushed for (DESIGN D40):
/// its [name], and the newest finished round pushed for it, [newest]; or that it names none.
final class FeatureOfRound {
  /// The round was pushed for feature [name], and [newest] is the newest finished round that
  /// was.
  const FeatureOfRound(String this.name, int this.newest);

  /// The round names no feature, or is not a finished round.
  const FeatureOfRound.none() : name = null, newest = null;

  /// The feature's name, or null when the round names none.
  final String? name;

  /// The newest finished round pushed for [name], or null when [name] is.
  final int? newest;
}

/// Why [verdict] is refused in a galley whose newest finished round is [newest], or null: it is
/// on that round or on the newest round of its own feature ([feature]), and its note is within
/// [maxNoteLength] (DESIGN D34, D40).
///
/// Only the newest round: a verdict says whether what is there now is good to ship, and a
/// reviewer who approves round 3 after round 4 was pushed approved what they were shown, not
/// what is there now. Or the newest of its feature: where features are built side by side, a
/// round of one feature does not replace a round of another, so pushing feature B's round does
/// not make feature A's stale. Rejected: any round, which would let a reviewer approve a build
/// of a feature that has since been pushed again. A round of no feature, and one whose feature
/// is not known, keep the newest-round rule, and the refusal says which. The refusal names the
/// round to give it on, so the canvas can say to reload. Here, in the core, as [repinRefusal]
/// is: a local galley and a server must refuse the same verdicts.
String? verdictRefusal(
  RoundVerdict verdict, {
  required int? newest,
  required Recorded<FeatureOfRound> feature,
}) {
  if (newest == null) return 'the galley has no finished round to give a verdict on';
  final n = verdict.round;
  if (n == newest) return _tooLong('a verdict', verdict.note);
  final notNewest = 'round $n is not the newest finished round, $newest';
  return switch (feature) {
    Known(value: FeatureOfRound(name: _?, newest: final m?)) when m == n => _tooLong(
      'a verdict',
      verdict.note,
    ),
    Known(value: FeatureOfRound(name: final name?, newest: final m?)) =>
      '$notNewest, nor the newest of its feature "$name", $m; give the verdict on one of those',
    Known() => '$notNewest, and names no feature; give the verdict on that',
    Unrecorded(:final reason) =>
      '$notNewest, and whether it is the newest of its feature is not known ($reason); give the '
          'verdict on round $newest',
  };
}

/// What [verdictRefusal] needs to know of round [n]'s feature, read by [featureOf] in a galley
/// whose finished rounds are [finished].
///
/// The round's feature, and that of each finished round after it until one names the same
/// feature: the newest of a feature is the one no later round names it again. A feature that
/// does not read, a [FormatException] or a [Refused] as damaged, is unknown, never none: a round of no feature keeps the stricter rule, but a
/// later round that might be of the same feature could make a verdict stale, and saying none
/// would allow it. A round that is not finished names none here, and is refused as not the
/// newest.
Future<Recorded<FeatureOfRound>> featureOfRound(
  int n,
  Iterable<int> finished,
  Future<RoundFeature?> Function(int n) featureOf,
) async {
  final rounds = finished.toSet();
  if (!rounds.contains(n)) return const Known(FeatureOfRound.none());
  var reading = n;
  try {
    final name = (await featureOf(n))?.name;
    if (name == null) return const Known(FeatureOfRound.none());
    for (final later in rounds.where((r) => r > n).toList()..sort((a, b) => b.compareTo(a))) {
      reading = later;
      if ((await featureOf(later))?.name == name) return Known(FeatureOfRound(name, later));
    }
    return Known(FeatureOfRound(name, n));
  } on FormatException catch (e) {
    return Unrecorded('round $reading\'s feature does not read: ${e.message}');
  } on Refused catch (e) {
    // A galley says a file that does not read as damage (`Galley.feature`). Any other refusal,
    // a server that cannot be reached, is not about the rounds, and is passed on.
    if (e.kind != RefusalKind.damaged) rethrow;
    return Unrecorded('round $reading\'s feature does not read: ${e.message}');
  }
}

String? _tooLong(String what, String? note) => switch (note?.runes.length) {
  final n? when n > maxNoteLength => '$what\'s note is $n characters, more than $maxNoteLength',
  _ => null,
};

/// The most a place tried in the preview may take, as JSON, in Unicode code points.
///
/// A place is the canvas's to describe (a hotspot as the round recorded it, or a widget), and
/// it is not checked against the frame's hotspots: a server's judge reads a round's frame keys,
/// not its records. So its size is bounded instead. The longest the first adopting app's round
/// records is a few hundred; this leaves room for a long label and uri.
const maxTriedLength = 4000;

/// Why [tried] is refused in a round whose frames are [frames], or null: the round has its
/// frame, and it is within [maxTriedLength].
///
/// Here, in the core, as [markNoteRefusal] is: a local galley and a server both keep places
/// tried, and must refuse the same ones.
String? triedRefusal(Tried tried, Iterable<FrameKey> frames) {
  if (!frames.contains(tried.frame)) return 'round ${tried.round} has no frame ${tried.frame}';
  final length = jsonEncode(tried.toJson()).runes.length;
  if (length > maxTriedLength) {
    return 'a place tried is $length characters, more than $maxTriedLength';
  }
  return null;
}
