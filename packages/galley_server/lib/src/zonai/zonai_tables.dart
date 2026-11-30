import 'dart:math';

import 'package:galley_core/galley_core.dart';
import 'package:zonai_client/gen/interfaces.dart' show DbDataSource;
import 'package:zonai_client/zonai_client.dart';

import '../zonai_rows.dart';
import 'zonai_refusals.dart';

/// zonai's tables, as one signed-in user reads and writes them through `/db`: every request
/// carries the user's token, every row answered is read in the neutral form
/// ([ZonaiRows.neutral]), and every refusal is read by [ZonaiRefusals].
///
/// What Galley's rows mean is not decided here. [ZonaiStore] reads them as a galley's members,
/// rounds and marks, and the front door asks them who may reach a file's bytes. Both read
/// through this, so a list is paged, ordered and refused one way. Rejected: the front door
/// listing `/db/list` itself, which would be a second paging, a second ordering and a second
/// reading of a refusal, each free to drift from the first.
final class ZonaiTables {
  /// The tables through [db], as the user whose session [token] is.
  ZonaiTables(this._db, {required String token}) : _authorization = 'Bearer $token';

  final DbDataSource _db;
  final String _authorization;

  /// How many rows a list asks for at once. zonai answers at most the limit asked, and a
  /// galley's marks may number in the thousands, so a list is read page by page until a
  /// short page, or the total, says it is whole.
  static const page = 500;

  /// Every row of [table] matching [where] that the user may read, read page by page and in
  /// a stable order: by [orderBy] then [then], and then by `created` and `id`, so a page
  /// boundary can neither repeat a row nor skip one. Rows are only ever added, after every row
  /// before.
  Future<List<JsonMap>> list(String table, Where where, {String? orderBy, String? then}) =>
      ZonaiRefusals.call('listing $table', () async {
        final order = [
          for (final c in {?orderBy, ?then, 'created', 'id'}) OrderByTerm(column: c),
        ];
        final rows = <JsonMap>[];
        while (true) {
          final answer = await _db.list(
            authorization: _authorization,
            body: ListBody(
              table: table,
              where: where,
              orderBy: order,
              limit: page,
              offset: rows.length,
            ),
          );
          final (items, total) = switch (answer) {
            {'items': final List<Object?> items, 'total': final int total} => (items, total),
            _ => throw Refused.damaged('the server listed $table as $answer'),
          };
          for (final item in items) {
            rows.add(_neutral(table, _map(item, table)));
          }
          if (items.length < page || rows.length >= total) return rows;
        }
      });

  /// The row of [table] whose id is [id].
  Future<JsonMap> get(String table, String id) => ZonaiRefusals.call(
    'reading $table $id',
    () async => _neutral(
      table,
      await _db.get(
        authorization: _authorization,
        body: GetBody(table: table, where: Eq('id', id)),
      ),
    ),
  );

  /// Creates [object] in [table], and answers the row as stored. [what] names the write in a
  /// refusal.
  Future<JsonMap> create(String table, Map<String, Object?> object, String what) =>
      ZonaiRefusals.call(
        what,
        () async => _neutral(
          table,
          await _db.create(
            authorization: _authorization,
            body: CreateBody(table: table, object: object),
          ),
        ),
      );

  /// The most rows one `createMany` carries. zonai counts a `createMany` as one create however
  /// many rows it carries (unlike a batch, whose every step counts: zonai 0.16.1,
  /// `BatchBodyRateLimit`), so a round of 1,000 files is 10 of the 120 creates a minute. zonai
  /// sets no cap on one; this keeps each body to tens of kilobytes, is zonai's own cap on a
  /// batch, and is what the front door lets through (galley_front's `ZonaiPassage`).
  static const manyAtOnce = 100;

  /// Creates each of [objects] in [table], [manyAtOnce] to a request. Each request lands whole
  /// or not at all; a refusal stops the rest, and the requests before it stand. [what] names
  /// the write in a refusal, with the first of the rows it was writing.
  Future<void> createMany(
    String table,
    List<Map<String, Object?>> objects,
    String what, {
    required String Function(Map<String, Object?> object) naming,
  }) async {
    for (var start = 0; start < objects.length; start += manyAtOnce) {
      final chunk = objects.sublist(start, min(start + manyAtOnce, objects.length));
      await ZonaiRefusals.call(
        '$what (${chunk.length} from ${naming(chunk.first)})',
        () => _db.createMany(
          authorization: _authorization,
          body: CreateManyBody(table: table, objects: chunk),
        ),
      );
    }
  }

  /// Changes the one row of [table] that [where] matches by [updates], and answers it as
  /// stored.
  Future<JsonMap> update(String table, Where where, List<Update> updates, String what) =>
      ZonaiRefusals.call(
        what,
        () async => _neutral(
          table,
          await _db.update(
            authorization: _authorization,
            body: UpdateOneBody(table: table, where: where, updates: updates),
          ),
        ),
      );

  /// Sends [operations] as one batch, which lands whole or not at all.
  Future<void> batch(List<BatchOperation> operations, String what) => ZonaiRefusals.call(
    what,
    () => _db.batch(
      authorization: _authorization,
      body: BatchBody(operations: operations),
    ),
  );

  /// [read] of [row], a row of [table]; a row that does not read is refused as damage, the
  /// table named.
  static T read<T>(String table, Object? row, T Function(Object? json, String context) read) {
    try {
      return read(row, 'a $table row');
    } on FormatException catch (e) {
      throw Refused.damaged('the server\'s $table row does not read: ${e.message}');
    }
  }

  /// The text [column] of [row], a row of [table].
  static String string(Object? row, String table, String column) =>
      read(table, row, (json, context) => JsonReader(json, context).string(column));

  static Map<String, Object?> _map(Object? item, String table) => switch (item) {
    final Map<String, Object?> m => m,
    final Map<Object?, Object?> m => m.cast(),
    _ => throw Refused.damaged('the server answered a $table row as $item'),
  };

  static JsonMap _neutral(String table, Map<String, Object?> raw) =>
      read(table, raw, (row, _) => ZonaiRows.neutral(table, row as Map<String, Object?>));
}
