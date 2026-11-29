import 'package:zonai_schema/zonai_schema.dart';

/// The table rules of every Galley table: a signed-in user may ask to create, read and list,
/// and the table's row rules say which rows. Nobody updates or deletes, admins included,
/// unless a table says otherwise.
///
/// Nothing is erased (DESIGN principles): a mark is answered, verified or reopened by an
/// event, never edited, and a member is revoked, never removed. zonai's default lets an
/// admin with `canEdit` change or delete any row; refused here so that the server's dashboard
/// cannot undo what the review recorded either.
base class GalleyTableRules<T extends Table<R>, R> extends TableRules<T, R> {
  /// The rules of [table].
  GalleyTableRules(super.table);

  @override
  Future<bool> canCreate(Jwt? jwt) async => jwt != null;

  @override
  Future<bool> canView(Jwt? jwt) async => jwt != null;

  @override
  Future<bool> canList(Jwt? jwt) async => jwt != null;

  @override
  Future<bool> canUpdate(Jwt? jwt) async => false;

  @override
  Future<bool> canDelete(Jwt? jwt) async => false;
}

/// The row rules of every Galley table: which rows a user reads is [scopeOf], one query
/// filter, and what they may write is the table's [canCreate]. No row is updated or deleted
/// unless a table says otherwise.
///
/// [canView] is only that someone is signed in. zonai applies the scope to a single read
/// as well as a list (`parts/read.dart`: a row outside it is not found), so the scope alone
/// says who reads what, and says it in one place.
abstract base class GalleyRowRules<T extends Table<R>, R> extends RowRules<T, R> {
  /// The rules of [table].
  GalleyRowRules(super.table);

  /// No row: what an unsigned reader is shown. zonai ids are never empty.
  static const nothing = Eq('id', '');

  /// The rows [jwt]'s user may read.
  Future<Where> scopeOf(Jwt jwt);

  /// The server's own reads ([ServerReads], as [CronJwt]) are an admin's and see every row.
  /// They must: [scopeOf] reads rows itself, and a read that asked the scope again would
  /// never end.
  @override
  Future<Where?> viewScope(Jwt? jwt) async {
    if (jwt == null) return nothing;
    if (jwt.admin.isAdmin) return null;
    return scopeOf(jwt);
  }

  @override
  Future<bool> canView(Jwt? jwt, R row) async => jwt != null;

  @override
  Future<bool> canCreate(Jwt? jwt, R row);

  @override
  Future<bool> canUpdate(Jwt? jwt, R before, R after) async => false;

  @override
  Future<bool> canDelete(Jwt? jwt, R row) async => false;
}

/// The signed-in user's id, or null for an admin or nobody: the writer a row rule compares a
/// row's author or user with. An admin writes no Galley row: it has no membership, and a
/// write that is nobody's would sign as nobody.
String? writerOf(Jwt? jwt) => jwt == null || jwt.admin.isAdmin ? null : jwt.userId.value;
