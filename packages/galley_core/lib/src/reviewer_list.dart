import 'json.dart';

/// A reviewer named, or no longer named, in a galley on this machine (DESIGN D50): [name] was
/// [added] or removed by [by] at [at].
///
/// A galley on a server knows its reviewers from its members (D36). One on this machine had no
/// members, so any name typed could give a verdict, and an agent could approve its own round.
/// Its owner now names who reviews it, and a verdict from anyone else is refused
/// ([verdictByRefusal]).
///
/// Kept as changes, never as the list alone: a reviewer removed is a change recorded, not a
/// name erased, so who could give a verdict when it was given can still be read. Rejected: a
/// list rewritten in place, which would leave a verdict from a removed reviewer with nothing to
/// say they ever were one.
final class ReviewerChange {
  /// [by] named [name] a reviewer ([added]) or no longer one, at [at].
  ///
  /// [name] and [by] are trimmed. Throws an [ArgumentError] for a blank [name] or [by], or an
  /// [at] that is not UTC.
  ReviewerChange({required String name, required this.added, required String by, required this.at})
    : name = name.trim(),
      by = by.trim() {
    if (this.name.isEmpty) throw ArgumentError.value(name, 'name', 'must name the reviewer');
    if (this.by.isEmpty) throw ArgumentError.value(by, 'by', 'must say who changed the list');
    if (!at.isUtc) throw ArgumentError.value(at, 'at', 'must be UTC');
  }

  /// Reads the form [toJson] writes.
  factory ReviewerChange.fromJson(Object? json, String context) {
    final r = JsonReader(json, context);
    final change = r.string('change');
    final added = switch (change) {
      'added' => true,
      'removed' => false,
      _ => throw FormatException('$context.change: expected "added" or "removed", not "$change"'),
    };
    try {
      return ReviewerChange(
        name: r.string('name'),
        added: added,
        by: r.string('by'),
        at: r.utcTime('at'),
      );
    } on ArgumentError catch (e) {
      throw FormatException('$context.${e.name}: ${e.message}');
    }
  }

  /// The reviewer's name: what they give as `--by`, exactly.
  final String name;

  /// Named a reviewer, or no longer one.
  final bool added;

  /// Who changed the list.
  final String by;

  /// When the galley recorded it, in UTC: the galley's clock (D13).
  final DateTime at;

  /// `{"name", "change": "added" | "removed", "by", "at"}`.
  JsonMap toJson() => {
    'name': name,
    'change': added ? 'added' : 'removed',
    'by': by,
    'at': at.toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      other is ReviewerChange &&
      other.name == name &&
      other.added == added &&
      other.by == by &&
      other.at == at;

  @override
  int get hashCode => Object.hash(name, added, by, at);

  @override
  String toString() => '$by ${added ? 'named' : 'removed'} $name as a reviewer';
}

/// The reviewers [changes] leave named, sorted: each name whose last change added it.
///
/// Sorted as a server's are (D36), so status reads the same list in the same order wherever
/// the galley is kept.
List<String> reviewersAfter(Iterable<ReviewerChange> changes) {
  final named = <String, bool>{};
  for (final c in changes) {
    named[c.name] = c.added;
  }
  return [
    for (final e in named.entries)
      if (e.value) e.key,
  ]..sort();
}
