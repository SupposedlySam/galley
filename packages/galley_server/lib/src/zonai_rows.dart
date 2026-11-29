import 'dart:convert';

import 'package:galley_core/galley_core.dart';

import 'rows.dart';
import 'store.dart';

/// zonai's rows read in the neutral form [GalleyStore] documents: booleans as `bool`,
/// `created` as ISO-8601 in UTC, and JSON columns as JSON.
///
/// zonai answers a row as SQLite holds it, to an HTTP client and to the server's own hooks
/// alike: both are `ZonaiDb.list`'s items (zonai 0.16.1, `mailman.dart`, `_fetch`). Measured on
/// zonai 0.16.1: a boolean is 0 or 1, `created` is milliseconds since the epoch, and a JSON
/// column is its text. Both readers read here, so the hooks judge the rows the clients are
/// shown. Rejected: each reader converting the columns it happens to need. A column one of
/// them forgot would read as a string or an int where the core expects a list or a bool, and
/// would be refused, or worse, compared, as something else.
///
/// A value not of its column's stored form is refused with the table and column named: a row
/// that does not read is damage, never a default.
abstract final class ZonaiRows {
  /// Every Galley table's booleans and JSON columns. A table not here has none; one that is
  /// neither is refused, so a table added to the schema is added here too.
  static const _columns = <String, ({Set<String> booleans, Set<String> json})>{
    'galleys': (booleans: {}, json: {}),
    'members': (booleans: {'revoked'}, json: {}),
    'invites': (booleans: {}, json: {}),
    'rounds': (booleans: {}, json: {'frames', 'manifest'}),
    'finishes': (booleans: {}, json: {'placements'}),
    'files': (booleans: {}, json: {}),
    'marks': (booleans: {}, json: {'anchor', 'pin'}),
    'events': (booleans: {}, json: {}),
    'visits': (booleans: {}, json: {}),
  };

  /// [raw], a row of [table] as zonai answers it, in the neutral form.
  static JsonMap neutral(String table, Map<String, Object?> raw) {
    final columns = _columns[table];
    if (columns == null) throw ArgumentError.value(table, 'table', 'not a Galley table');
    JsonMap row() => {
      for (final MapEntry(:key, :value) in raw.entries)
        key: switch (key) {
          'created' => _time(value, '$table.$key'),
          _ when columns.booleans.contains(key) => _boolean(value, '$table.$key'),
          _ when columns.json.contains(key) => _json(value, '$table.$key'),
          _ => value,
        },
    };
    final read = row();
    for (final key in [...columns.booleans, ...columns.json, 'created']) {
      if (!read.containsKey(key)) throw FormatException('$table.$key: missing');
    }
    return read;
  }

  /// [marksOrEvents], neutral rows of marks or events, signed as [markOfRow] reads them: `by`
  /// is the author's alias in the galley, from [aliases] (by user id), and `at` is the row's
  /// `created`. A row whose author has no membership is refused: every author was a member
  /// when they wrote (the rules say so), and a membership is revoked, never removed.
  static List<JsonMap> signed(List<JsonMap> marksOrEvents, Map<String, String> aliases) => [
    for (final row in marksOrEvents)
      {
        ...row,
        'by':
            aliases[row['author']] ??
            (throw FormatException('${row['id']}: its author ${row['author']} is no member')),
        'at': row['created'],
      },
  ];

  static String _time(Object? value, String context) => switch (value) {
    final int ms => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String(),
    _ => throw FormatException('$context: expected milliseconds since the epoch, not $value'),
  };

  static bool _boolean(Object? value, String context) => switch (value) {
    0 => false,
    1 => true,
    _ => throw FormatException('$context: expected 0 or 1, not $value'),
  };

  static Object? _json(Object? value, String context) {
    if (value is! String) throw FormatException('$context: expected JSON text, not $value');
    try {
      return jsonDecode(value);
    } on FormatException catch (e) {
      throw FormatException('$context: ${e.message}');
    }
  }
}
