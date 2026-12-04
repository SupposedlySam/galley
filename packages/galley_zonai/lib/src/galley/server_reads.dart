import 'package:zonai_schema/zonai_schema.dart';

/// A row as zonai hands it to a rule or a hook: the stored columns, untyped.
typedef Row = Map<String, Object?>;

/// Reads as the server, past every scope: what a rule or a hook needs to know of the rows a
/// write depends on, which the writer may not be able to read themselves.
///
/// Every read here is [CronJwt], an admin. Galley's scopes answer an admin with no scope
/// (`GalleyRowRules.viewScope`), so a read from inside a scope does not ask the scope again.
///
/// Observed in zonai 0.16.1 and relied on here:
/// - A list answers at most 500 rows (`ListPayload.maxLimit`, `crud_payloads.dart:104`), and
///   a rule's `get.many` is a list (`mailman.dart`, `_fetch`). So [all] pages. A round may list
///   5000 files and a galley's marks grow without end, so one page would be a silent cut.
/// - `get.many` takes no order. A page is found by its offset in SQLite's own order of the
///   same query, which is stable only while nothing writes. A hook runs on zonai's one writing
///   chain (`zonai_db.dart`, `create` calls `_chainWrite(() => _create(..))`, and `_create`
///   runs the rules and the before-hook), so nothing writes between its pages. A rule's scope
///   does not run on that chain, but reads only the reader's own seats, far fewer than a page.
///   [all] refuses a repeated id all the same, so a moved order is an error, not a row read
///   twice.
/// - A page is handed to the worker in one message, refused over 16 MiB
///   (`IpcCodec.maxPayloadBytes` in zonai_schema: "IPC payload too large"), and the write it
///   was read for fails as the extensions worker's. So a table's page is as many rows as
///   surely fit ([_pages]), DESIGN D32.
/// - A read that fails answers null (`_fetch` answers a `MessageErrorResponse`). Null is
///   never read as no rows: [all] throws, and the write is refused as the server's failure.
abstract final class ServerReads {
  static const _page = 500;

  /// The rows a page of a table holds when not [_page].
  ///
  /// A round's row holds its frames and its manifest, neither bounded but by the message its
  /// create was handed to the worker in, so one row is all that surely fits. Observed on the
  /// first adopting app: its sixteen rounds were 18 MB in one page, and its sixteenth could
  /// not be finished. Rejected: a page of some rounds, which a round of long paths outgrows,
  /// and reading the rounds by number, which `get.many` cannot order or cut to columns. The
  /// other tables' rows are small and bounded: a note, an anchor, a path. Since 0.6.2 the hooks
  /// read a galley's rounds from the round heads, by number alone (`GalleyFacts.rounds`), and
  /// a round's row only by its id. This is kept for a read of many rounds added later.
  static const _pages = {'rounds': 1};

  /// Every row of [table] matching [where].
  static Future<List<Row>> all(String table, Where where) async {
    final rows = <Row>[];
    final ids = <Object?>{};
    final size = _pages[table] ?? _page;
    for (var offset = 0; ; offset += size) {
      final page = await get.many(
        tableName: table,
        where: where,
        limit: size,
        offset: offset,
        jwt: CronJwt(),
      );
      if (page == null) throw StateError('the server could not read $table');
      for (final row in page) {
        if (!ids.add(row['id'])) {
          throw StateError('$table moved while it was read: ${row['id']} came twice');
        }
      }
      rows.addAll(page);
      if (page.length < size) return rows;
    }
  }

  /// Row [id] of [table], or null when there is none.
  static Future<Row?> byId(String table, Object id) async {
    final rows = await all(table, Eq('id', id));
    return rows.singleOrNull;
  }
}

/// Whether row [id] of [table] is of [galley]: that a row written under a parent (a mark
/// under its round, an event under its mark) names the galley its parent is of. Each row
/// keeps its galley so that who may read it is one comparison; this is what keeps that
/// copy true.
Future<bool> isOfGalley(String table, Object id, String galley) async =>
    (await ServerReads.byId(table, id))?['galley'] == galley;
