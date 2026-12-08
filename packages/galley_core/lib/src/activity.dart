import 'dart:convert';

import 'galley.dart';
import 'json.dart';
import 'refused.dart';

/// What happened in a galley since a [ChangeToken]: rounds finished, marks raised, events on
/// marks and verdicts given (DESIGN D41). `galley changes --since` prints it, for an agent that
/// wakes on a galley's writes rather than reading the whole galley each time.
///
/// Built from what a galley already keeps, which is append-only and stamped with a time, so it
/// reads a galley here or on a server alike. Rejected: a log of changes written beside the
/// galley. A server galley has none, and a second record of each write could disagree with
/// the first.

/// How far before the newest change a token still looks: a write stamped up to this long
/// before it was stored is reported once, not lost.
///
/// Observed: a write's time is taken before it is stored. On a server, two writes commit in
/// either order whatever their times; a galley here stamps each under its lock, but a clock
/// can step back. Rejected: a token of the newest time alone, which loses a write stored after
/// a later-stamped one was read. Rejected too: every change id ever seen, which grows the
/// token with the galley.
const changeWindow = Duration(minutes: 10);

/// Where a reader of a galley's changes is: what it was told of, opaque to it.
///
/// The newest change's time ([at]), the ids of the changes within [changeWindow] before it
/// ([seen]), and every finished round ([rounds]). Rounds by number, not by time: a round's
/// time is when it was rendered, minutes before it finished.
final class ChangeToken {
  /// A reader told of everything up to [at], of [seen] within [changeWindow] of it, and of
  /// [rounds].
  ChangeToken({required this.at, required Set<String> seen, required Set<int> rounds})
    : seen = Set.unmodifiable(seen),
      rounds = Set.unmodifiable(rounds);

  /// Reads what [encode] wrote. Refused, saying so, for anything else: a token that does not
  /// read is never taken as "nothing seen", which would report the whole galley as new, nor as
  /// "everything seen", which would report nothing.
  factory ChangeToken.decode(String token) {
    Never refuse(String why) => throw Refused.invalid(
      'the token is not one `galley changes` gave ($why): call it without --since for a new one',
    );
    if (!token.startsWith(_prefix)) refuse('it does not start with "$_prefix"');
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(token.substring(3)))));
    } on FormatException catch (e) {
      refuse(e.message);
    }
    try {
      final r = JsonReader(json, 'token');
      return ChangeToken(
        at: r.optionalUtcTime('at'),
        seen: {
          ...r.readList(
            'seen',
            (v, c) => v is String ? v : throw FormatException('$c: expected a string'),
          ),
        },
        rounds: _ranges(r.string('rounds')),
      );
    } on FormatException catch (e) {
      refuse(e.message);
    }
  }

  static const _prefix = 'g1.';

  /// When the newest change was, or null when the galley had none.
  final DateTime? at;

  /// The ids of the changes reported within [changeWindow] before [at].
  final Set<String> seen;

  /// The numbers of the finished rounds reported.
  final Set<int> rounds;

  /// The token, as `galley changes` prints it: `g1.` and base64url JSON, without padding.
  String encode() {
    final json = {
      'at': at?.toIso8601String(),
      'seen': [...seen]..sort(),
      'rounds': _rangesOf(rounds),
    };
    return '$_prefix${base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '')}';
  }

  /// `1-4,6`: a galley's finished rounds are almost always one run, so the token stays small
  /// however many there are.
  static String _rangesOf(Set<int> numbers) {
    final sorted = [...numbers]..sort();
    final parts = <String>[];
    for (var i = 0; i < sorted.length;) {
      var j = i;
      while (j + 1 < sorted.length && sorted[j + 1] == sorted[j] + 1) {
        j++;
      }
      parts.add(i == j ? '${sorted[i]}' : '${sorted[i]}-${sorted[j]}');
      i = j + 1;
    }
    return parts.join(',');
  }

  static Set<int> _ranges(String s) {
    if (s.isEmpty) return {};
    final numbers = <int>{};
    for (final part in s.split(',')) {
      final ends = part.split('-').map(int.tryParse).toList();
      if (ends.length > 2 || ends.contains(null) || ends.first! < 1 || ends.last! < ends.first!) {
        throw FormatException('rounds: "$part" is not a round or a run of them');
      }
      for (var n = ends.first!; n <= ends.last!; n++) {
        numbers.add(n);
      }
    }
    return numbers;
  }
}

/// What [galleyChanges] found: the token to give next time, and what changed since the one
/// given.
final class GalleyChanges {
  /// [token], and what changed: [rounds] finished, [marks] raised or with an event, [verdicts]
  /// given, and the marks that do not read ([damaged]).
  GalleyChanges({
    required this.token,
    required this.since,
    this.rounds = const [],
    this.marks = const [],
    this.verdicts = const [],
    this.damaged = const [],
  });

  /// Where the reader is now.
  final ChangeToken token;

  /// Whether a token was given. Without one, nothing is reported: there is nothing to compare
  /// with, and the whole galley is what `rounds`, `pull --all` and `status` read.
  final bool since;

  /// The rounds finished since, lowest first, each with its feature.
  final List<JsonMap> rounds;

  /// The marks raised and the events on marks since, oldest first.
  final List<JsonMap> marks;

  /// The verdicts given since, oldest first.
  final List<JsonMap> verdicts;

  /// The marks that do not read: what changed on them is not known, and is said, not left out.
  final List<DamagedMark> damaged;

  /// Whether anything is reported. A damaged mark counts: it may hide a change.
  bool get any =>
      rounds.isNotEmpty || marks.isNotEmpty || verdicts.isNotEmpty || damaged.isNotEmpty;

  /// `{"token"}`, and with a token given, `rounds`, `marks`, `verdicts` and `damaged`, each
  /// present when empty, so an empty list reads as none rather than as not looked at.
  JsonMap toJson() => {
    'token': token.encode(),
    if (since) ...{
      'rounds': rounds,
      'marks': marks,
      'verdicts': verdicts,
      'damaged': [for (final d in damaged) d.toJson()],
    },
  };
}

/// What changed in [galley] since [since], or, with none, only where it is now.
///
/// A mark raised is `{"mark", "seq": 0, "event": "raised", ...}`; its n-th event is
/// `{"mark", "seq": n, ...}` with the event's own JSON. Each says `raised_in`, the round the mark
/// was raised in (null when not known), so a reader filtering by feature keeps an event on a mark
/// raised before its token; rejected, that only the raising says it, which such a reader drops.
/// Each is reported once: an id seen
/// within [changeWindow] of the token is not reported again, and one older than that was
/// reported by an earlier call.
Future<GalleyChanges> galleyChanges(Galley galley, {ChangeToken? since}) async {
  // One after the other, for the reason in [workItems].
  final finished = await galley.rounds();
  final marks = await galley.marks();
  final verdicts = await galley.verdicts();

  final timed = <({String id, DateTime at, JsonMap json})>[];
  for (final p in marks.placed) {
    final m = p.mark;
    timed.add((
      id: m.id,
      at: m.at,
      json: {
        'mark': m.id,
        'seq': 0,
        'event': 'raised',
        'by': m.by,
        'at': m.at.toIso8601String(),
        'frame': m.frame.toString(),
        'note': m.note,
        'raised_in': p.raisedIn,
      },
    ));
    for (final (i, e) in m.history.indexed) {
      timed.add((
        id: '${m.id}/${i + 1}',
        at: e.at,
        json: {'mark': m.id, 'seq': i + 1, ...e.toJson(), 'raised_in': p.raisedIn},
      ));
    }
  }
  for (final v in verdicts) {
    timed.add((
      id: 'verdict/${v.round}/${v.at.toIso8601String()}/${v.by}',
      at: v.at,
      json: v.toJson(),
    ));
  }

  var newest = since?.at;
  for (final t in timed) {
    if (newest == null || t.at.isAfter(newest)) newest = t.at;
  }
  final token = ChangeToken(
    at: newest,
    seen: {
      for (final t in timed)
        if (t.at.isAfter(newest!.subtract(changeWindow))) t.id,
    },
    rounds: {...finished},
  );
  if (since == null) return GalleyChanges(token: token, since: false);

  final from = since.at?.subtract(changeWindow);
  final fresh =
      [
        for (final t in timed)
          if (!since.seen.contains(t.id) && (from == null || t.at.isAfter(from))) t,
      ]..sort(
        (a, b) => switch (a.at.compareTo(b.at)) {
          0 => a.id.compareTo(b.id),
          final c => c,
        },
      );
  return GalleyChanges(
    token: token,
    since: true,
    rounds: [
      for (final n in finished)
        if (!since.rounds.contains(n)) {'round': n, 'feature': await _featureOf(galley, n)},
    ],
    marks: [
      for (final t in fresh)
        if (t.json.containsKey('mark')) t.json,
    ],
    verdicts: [
      for (final t in fresh)
        if (!t.json.containsKey('mark')) t.json,
    ],
    damaged: marks.damaged,
  );
}

/// Round [n]'s feature as `rounds --json` writes it, null for none, or unknown with why.
Future<Object?> _featureOf(Galley galley, int n) async {
  try {
    return (await galley.feature(n))?.toJson();
  } on FormatException catch (e) {
    return {'unknown': 'its feature does not read: ${e.message}'};
  } on Refused catch (e) {
    if (e.kind != RefusalKind.damaged) rethrow;
    return {'unknown': e.message};
  }
}
