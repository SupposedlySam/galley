import 'json.dart';

/// The feature a round was pushed for, and where its work is tracked: written by the person who
/// pushed it as the round's `feature.json` (DESIGN D33).
///
/// It is beside `round.json`, not in it. `round.json` holds what the packer read for itself
/// (D11). A feature is what a person said, and the CLI writes it after the packer has run, so an
/// app pinned to an older `galley` package can name its rounds too. Rejected: passing it to the
/// packer as a `--dart-define`. That would tie naming a round to the packer's version, and give
/// the packer a fact it cannot check.
///
/// The links are said as given: a pull request may be a URL or `#12`, a ticket a key such as
/// `SHOP-88`. Rejected: requiring URLs. Galley cannot tell a tracker's key from a typo either way,
/// and a key is what a team says aloud.
final class RoundFeature {
  /// A feature named [name], with the optional [pr], [ticket] and [branch]. Each is trimmed.
  ///
  /// Throws an [ArgumentError] if one is blank, holds a line break, or is longer than
  /// [maxLength]. A blank link is refused rather than dropped: a script that passed an empty
  /// variable has a bug, and the round should not quietly record less than it was given.
  RoundFeature(String name, {String? pr, String? ticket, String? branch})
    : name = _said(name, 'name')!,
      pr = _said(pr, 'pr'),
      ticket = _said(ticket, 'ticket'),
      branch = _said(branch, 'branch');

  /// Reads the form [toJson] writes.
  factory RoundFeature.fromJson(Object? json, String context) {
    final r = JsonReader(json, context);
    try {
      return RoundFeature(
        r.string('name'),
        pr: r.optionalString('pr'),
        ticket: r.optionalString('ticket'),
        branch: r.optionalString('branch'),
      );
    } on ArgumentError catch (e) {
      throw FormatException('$context.${e.name}: ${e.message}');
    }
  }

  /// The longest a name or link may be. A line in a toolbar, not a description.
  static const maxLength = 200;

  /// What the feature is called: the same name on every round pushed for it.
  final String name;

  /// Its pull request, as given.
  final String? pr;

  /// Its ticket, as given.
  final String? ticket;

  /// The branch it was built on, as given.
  final String? branch;

  /// The JSON form [RoundFeature.fromJson] reads. A link not given is left out.
  JsonMap toJson() => {'name': name, 'pr': ?pr, 'ticket': ?ticket, 'branch': ?branch};

  @override
  bool operator ==(Object other) =>
      other is RoundFeature &&
      other.name == name &&
      other.pr == pr &&
      other.ticket == ticket &&
      other.branch == branch;

  @override
  int get hashCode => Object.hash(name, pr, ticket, branch);

  /// The name, then its links: `checkout-v2 (PR #12, branch feat/co)`.
  @override
  String toString() {
    final links = [
      if (pr case final p?) 'PR $p',
      if (ticket case final t?) 'ticket $t',
      if (branch case final b?) 'branch $b',
    ];
    return links.isEmpty ? name : '$name (${links.join(', ')})';
  }

  static String? _said(String? value, String name) {
    if (value == null) return null;
    final v = value.trim();
    if (v.isEmpty) throw ArgumentError.value(value, name, 'is blank');
    if (v.contains('\n') || v.contains('\r')) {
      throw ArgumentError.value(value, name, 'is more than one line');
    }
    if (v.length > maxLength) {
      throw ArgumentError.value(value, name, 'is longer than $maxLength characters');
    }
    return v;
  }
}
