import 'dart:convert';

import 'package:galley_core/galley_core.dart';

/// A mark as the server stores it, with its [events] in `seq` order, read as the core's
/// [Mark].
///
/// A row is the mark's columns with `by` already read through the author's membership (their
/// alias in the galley) and `at` the server's `created` (DESIGN D15). Both readers of the
/// server's records, the judge the server's rules call and the client, read them here, so the
/// two cannot disagree on what a stored mark is. Rejected: the mark's JSON stored as written, whose `by` and `at`
/// the client chose.
///
/// Throws a [FormatException] naming the field when a row does not read, and when the events
/// do not fold, the core's reason as a [FormatException] at `history`.
Mark markOfRow(Object? row, List<Object?> events, String context) {
  final r = JsonReader(row, context);
  return Mark.fromJson({
    'id': r.string('id'),
    'frame': r.string('frame'),
    'anchor': r.read('anchor', (j, _) => j),
    'pin': r.read('pin', (j, _) => j),
    'note': r.string('note'),
    'by': r.string('by'),
    'at': r.string('at'),
    'history': [for (final (i, e) in events.indexed) _eventJson(e, '$context.events[$i]')],
  }, context);
}

/// [marksOrEvents], rows of marks or events as a `GalleyStore` answers them, signed as
/// [markOfRow] reads them: `by` is the author's alias in the galley, from [aliases] (by user
/// id), and `at` is the row's `created`.
///
/// A row whose author has no membership is refused, never signed as nobody: every author was a
/// member when they wrote (the rules say so), and a membership is revoked, never removed. The
/// message is the one a reviewer is shown for the damaged mark (galley_core's `DamagedMark`),
/// naming the mark: an event's `mark`, or a mark's own `id`.
///
/// The one place a row is signed. The server's rules sign the marks and events they judge,
/// and `ServerGalley` signs those it reads; rejected: a signer each, whose wording, and whose
/// idea of which mark a stranger wrote to, had already drifted apart.
List<JsonMap> signedRows(List<JsonMap> marksOrEvents, Map<String, String> aliases) => [
  for (final row in marksOrEvents)
    {
      ...row,
      'by':
          aliases[row['author']] ??
          (throw FormatException(
            '${row['author']}, who wrote to mark ${row['mark'] ?? row['id']}, is not a member',
          )),
      'at': row['created'],
    },
];

/// An event as the server stores it, read as the core's [MarkEvent]: `kind` is the event's
/// name, and `note`, `commit` and `answer` (the answer's kind) are columns of their own.
MarkEvent eventOfRow(Object? row, String context) =>
    MarkEvent.fromJson(_eventJson(row, context), context);

/// The columns that store [event]: what a client writes. `by` and `at` are not among them:
/// the server takes them from who is signed in and when the write lands.
///
/// A repin's place (round, frame, anchor and pin) is one column of JSON, `place`: nothing
/// queries by its parts, and they are only ever read whole, with the event (DESIGN D24).
JsonMap eventRow(MarkEvent event) => {
  'answer': '',
  'commit': '',
  'note': '',
  'place': '',
  ...switch (event) {
    Answered(:final answer) => {
      'kind': 'answered',
      'answer': answer.toJson()['kind'],
      'commit': answer.commit ?? '',
      'note': answer.note ?? '',
    },
    Verified() => {'kind': 'verified'},
    Reopened(:final note) => {'kind': 'reopened', 'note': note},
    Withdrawn(:final note) => {'kind': 'withdrawn', 'note': note},
    Repinned() => {
      'kind': 'repinned',
      'place': jsonEncode({
        for (final MapEntry(:key, :value) in event.toJson().entries)
          if (!_eventBase.contains(key)) key: value,
      }),
    },
  },
};

/// The keys of an event's JSON that are not columns of its own: `event` is `kind`, and the
/// server signs `by` and `at`.
const _eventBase = {'event', 'by', 'at'};

/// The core's JSON for an event row. An empty column is an absent one: the `events` table's
/// text columns are not nullable (galley_zonai's `schemas/events.dart`), so [eventRow] writes
/// "" for a column the event does not use, and the core reads a note of "" as a note that says
/// nothing, which it refuses where a note is required. Rejected: nullable columns, which would
/// give one absence two spellings to read.
JsonMap _eventJson(Object? row, String context) {
  final r = JsonReader(row, context);
  String? text(String key) => switch (r.optionalString(key)) {
    '' || null => null,
    final s => s,
  };
  final kind = r.string('kind'), note = text('note');
  return {
    // A place that is not an object is refused by the core's reader, naming the event.
    if (kind == 'repinned') ...?_place(text('place'), '$context.place'),
    'event': kind,
    'by': r.string('by'),
    'at': r.string('at'),
    if (kind == 'answered')
      'answer': {'kind': text('answer'), 'commit': ?text('commit'), 'note': ?note}
    else
      'note': ?note,
  };
}

/// A repin's `place` column, read: null when there is none, which the core refuses as an
/// event missing its round.
JsonMap? _place(String? place, String context) {
  if (place == null) return null;
  try {
    return switch (jsonDecode(place)) {
      final JsonMap map => map,
      _ => throw FormatException('$context: expected an object'),
    };
  } on FormatException catch (e) {
    if (e.message.startsWith(context)) rethrow;
    throw FormatException('$context: not JSON (${e.message})');
  }
}

/// The columns that store [tried], in round [round] (its record id): what a client writes.
/// The author is not among them: the server takes it from who is signed in.
///
/// `screen` and `place` are columns of their own, beside the frame and what was tapped
/// (`tapped`, the place's JSON), so the server's unique index on (round, screen, place,
/// author) keeps a place once per reviewer however often it is tapped (DESIGN D22). They are
/// derived, so the judge checks they say what `frame` and `tapped` say.
JsonMap triedRow(Tried tried, {required String round}) => {
  'round': round,
  'frame': '${tried.frame}',
  'screen': tried.screen,
  'place': tried.place.id,
  'tapped': tried.place.toJson(),
};

/// A `tries` row as the core's [Tried], in round number [round] and by [by] (the author's
/// alias): what the server's judge and `ServerGalley` both read it as.
///
/// Throws a [FormatException] naming the field when it does not read, or when its `screen` or
/// `place` is not what its frame and `tapped` say.
Tried triedOfRow(Object? row, {required int round, required String by, required String context}) {
  final r = JsonReader(row, context);
  final tried = Tried.fromJson({
    ...switch (r.read('tapped', (j, _) => j)) {
      final JsonMap tapped => tapped,
      _ => throw FormatException('$context.tapped: expected an object'),
    },
    'round': round,
    'frame': r.string('frame'),
    'by': by,
  }, context);
  if (r.string('screen') != tried.screen) {
    throw FormatException('$context.screen: is not ${tried.frame}\'s screen, ${tried.screen}');
  }
  if (r.string('place') != tried.place.id) {
    throw FormatException('$context.place: is not what was tapped, ${tried.place.id}');
  }
  return tried;
}

/// The columns that store [verdict], on round [round] (its record id): what a client writes.
/// The author and time are not among them: the server takes them from who is signed in and
/// when the write lands, as for an event. A verdict with no note writes "", as [eventRow] does.
JsonMap verdictRow(RoundVerdict verdict, {required String round}) => {
  'round': round,
  'verdict': verdict.kind.json,
  'note': verdict.note ?? '',
};

/// A `verdicts` row as the core's [RoundVerdict], on round number [round], by [by] (the
/// author's alias) at [at] (the row's `created`): what the server's judge and `ServerGalley`
/// both read it as.
///
/// Throws a [FormatException] naming the field when it does not read.
RoundVerdict verdictOfRow(
  Object? row, {
  required int round,
  required String by,
  required String at,
  required String context,
}) {
  final r = JsonReader(row, context);
  return RoundVerdict.fromJson({
    'round': round,
    'verdict': r.string('verdict'),
    'by': by,
    'at': at,
    'note': ?r.optionalString('note'),
  }, context);
}
