import 'json.dart';
import 'mark.dart';

/// What a reviewer says of a whole round: [approved], or [changesAsked] (DESIGN D34).
enum VerdictKind {
  /// The round is good to ship as it is.
  approved('approved', 'approved'),

  /// It is not, yet. The marks say what; the verdict's note may say more.
  changesAsked('changes_asked', 'asked for changes on');

  const VerdictKind(this.json, this.verb);

  /// Its name in JSON.
  final String json;

  /// What a person reads: "Sam approved round 3", "Sam asked for changes on round 3".
  final String verb;

  /// The kind named [json], or a [FormatException] naming [context].
  static VerdictKind fromJson(String json, String context) => values.firstWhere(
    (k) => k.json == json,
    orElse: () => throw FormatException('$context: unknown verdict "$json"'),
  );
}

/// A reviewer's verdict on round [round]: approved, or changes asked, with an optional note
/// (DESIGN D34).
///
/// Never changed or removed. A reviewer who changes their mind gives another verdict, and their
/// newest on a round is the one that counts ([Approvals]); the first is kept, as every event on
/// a mark is (nothing is erased). Rejected: one verdict per reviewer and round, replaced in
/// place, which would lose that a round was approved and then not.
///
/// A verdict is on a round, not carried forward: a round pushed after it has none until a
/// reviewer gives one. A round is what was rendered from one commit, so approving it approves
/// that commit's frames and nothing pushed since.
final class RoundVerdict {
  /// [by] gave [kind] on round [round] at [at], saying [note], through the agent [via] when
  /// one gave it for them.
  ///
  /// [by], [note] and [via] are trimmed, and a blank [note] or [via] is none. Throws an
  /// [ArgumentError] for a round below 1, a blank [by], or an [at] that is not UTC: read back
  /// as local time, it would sort a verdict before the answers it was given after.
  RoundVerdict({
    required this.round,
    required this.kind,
    required String by,
    required this.at,
    String? note,
    String? via,
  }) : by = by.trim(),
       note = _blankIsNone(note),
       via = _blankIsNone(via) {
    if (round < 1) throw ArgumentError.value(round, 'round', 'is not a round');
    if (this.by.isEmpty) throw ArgumentError.value(by, 'by', 'must say who gave the verdict');
    if (!at.isUtc) throw ArgumentError.value(at, 'at', 'must be UTC');
  }

  /// Reads the form [toJson] writes.
  factory RoundVerdict.fromJson(Object? json, String context) {
    final r = JsonReader(json, context);
    try {
      return RoundVerdict(
        round: r.integer('round'),
        kind: VerdictKind.fromJson(r.string('verdict'), '$context.verdict'),
        by: r.string('by'),
        at: r.utcTime('at'),
        note: r.optionalString('note'),
        via: r.optionalString('via'),
      );
    } on ArgumentError catch (e) {
      throw FormatException('$context.${e.name}: ${e.message}');
    }
  }

  static String? _blankIsNone(String? s) => switch (s?.trim()) {
    final t? when t.isNotEmpty => t,
    _ => null,
  };

  /// The round it is on.
  final int round;

  /// What it says.
  final VerdictKind kind;

  /// Who gave it: a reviewer's name, or on a server, the member's alias.
  final String by;

  /// When the galley recorded it, in UTC: the galley's clock, not the reviewer's (D13).
  final DateTime at;

  /// What the reviewer added, or null.
  final String? note;

  /// The agent that gave it for [by], or null when [by] gave it themselves (DESIGN D50).
  ///
  /// The verdict is [by]'s and counts as theirs: a person who tells their agent "approve it"
  /// has approved it. [via] says which agent typed it, so a round found approved that nobody
  /// remembers approving can be traced. It is the agent's word for itself, as [by] is on this
  /// machine; neither is proof.
  final String? via;

  /// `{"round", "verdict", "by", "at"}`, and `"note"` and `"via"` when there are.
  JsonMap toJson() => {
    'round': round,
    'verdict': kind.json,
    'by': by,
    'at': at.toIso8601String(),
    'note': ?note,
    'via': ?via,
  };

  @override
  bool operator ==(Object other) =>
      other is RoundVerdict &&
      other.round == round &&
      other.kind == kind &&
      other.by == by &&
      other.at == at &&
      other.note == note &&
      other.via == via;

  @override
  int get hashCode => Object.hash(round, kind, by, at, note, via);

  /// "Sam approved round 3: ok", or "Sam (via claude) approved round 3: ok".
  @override
  String toString() =>
      '$by${via == null ? '' : ' (via $via)'} ${kind.verb} round $round'
      '${note == null ? '' : ': $note'}';
}

/// What every verdict of a galley adds up to: each reviewer's newest word on each round, and
/// which rounds that leaves approved (DESIGN D34).
///
/// A round is approved when at least one reviewer's newest verdict on it approves it and none
/// asks for changes. Rejected: every reviewer must approve. A galley on this machine does not
/// know who its reviewers are (a name is whatever a reviewer typed), so "every" would mean
/// "every name that happened to give a verdict", and one more name would unapprove a round
/// nobody had objected to. Rejected too: the newest verdict on the round, whoever gave it, which
/// would let one reviewer's approval overrule another's request for changes.
final class Approvals {
  /// What [verdicts] add up to. Their order is the galley's: by time, and in the order recorded
  /// for two at the same time.
  factory Approvals.of(Iterable<RoundVerdict> verdicts) {
    final ordered = [...verdicts.indexed]
      ..sort(
        (a, b) => switch (a.$2.at.compareTo(b.$2.at)) {
          0 => a.$1.compareTo(b.$1),
          final c => c,
        },
      );
    final byRound = <int, Map<String, RoundVerdict>>{};
    final latest = <String, RoundVerdict>{};
    for (final (_, v) in ordered) {
      (byRound[v.round] ??= {})[v.by] = v;
      latest[v.by] = v;
    }
    return Approvals._({
      for (final MapEntry(:key, :value) in byRound.entries) key: Map.unmodifiable(value),
    }, latest.values.toList()..sort((a, b) => a.by.compareTo(b.by)));
  }

  Approvals._(this._byRound, List<RoundVerdict> latest) : latest = List.unmodifiable(latest);

  final Map<int, Map<String, RoundVerdict>> _byRound;

  /// Each reviewer's newest verdict, on whichever round, by name.
  final List<RoundVerdict> latest;

  /// Each reviewer's newest verdict on round [n], by name; empty when nobody gave one.
  List<RoundVerdict> on(int n) => [...?_byRound[n]?.values]..sort((a, b) => a.by.compareTo(b.by));

  /// Whether round [n] is approved: someone's newest verdict on it approves it, and nobody's
  /// asks for changes.
  bool approved(int n) {
    final said = on(n);
    return said.any((v) => v.kind == VerdictKind.approved) &&
        !said.any((v) => v.kind == VerdictKind.changesAsked);
  }

  /// Those of [reviewers] who have given no verdict on round [n], in [reviewers]' order
  /// (DESIGN D36). A verdict by someone not in [reviewers], such as a revoked reviewer, waits on
  /// nobody and is not among them.
  ///
  /// Here, beside [on], so `galley status` and the canvas name the same reviewers as silent.
  List<String> stillToSpeak(int n, Iterable<String> reviewers) {
    final said = {for (final v in on(n)) v.by};
    return [
      for (final r in reviewers)
        if (!said.contains(r)) r,
    ];
  }

  /// The newest round that is [approved], or null when none is.
  int? get newestApproved => (_byRound.keys.where(approved).toList()..sort()).lastOrNull;
}

/// How many of [marks] were waiting on someone when [verdict] was given: raised by then, and
/// neither verified nor withdrawn by then ([Mark.statusAt]).
///
/// Worked out from the marks' histories rather than stored with the verdict. Every time compared
/// is the galley's own clock (D13), and the histories are never changed, so the count is the
/// same every time it is read. Rejected: the count stored on the verdict, which the client
/// writing it would compute, and a server could not check.
int unresolvedWhen(RoundVerdict verdict, Iterable<Mark> marks) =>
    marks.where((m) => !(m.statusAt(verdict.at)?.isFinal ?? true)).length;
