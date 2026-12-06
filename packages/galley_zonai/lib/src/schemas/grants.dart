import 'package:galley_zonai/src/ids.dart';
import 'package:zonai_schema/zonai_schema.dart';

/// That [who] may sign up uninvited and make galleys, as [role] (DESIGN D38): kept by the
/// server, so access is given without a restart. Revoking it is its one change; a grant given
/// again is a new row, so nothing about who had access, from whom, is erased.
final class GrantRow {
  const GrantRow({
    required this.id,
    required this.who,
    required this.role,
    required this.by,
    required this.revoked,
    required this.created,
  });

  final GrantsId id;

  /// An email, or `@` and a domain, in the form galley_server's `Grants.whoOf` makes.
  final String who;

  /// `maker` or `admin`.
  final String role;

  /// The email of the admin who gave it. An email, not their user id: an admin reads every
  /// grant, and may not read another user's row to name them (`UsersRowRules`). Nobody's email
  /// changes, so it names them for good.
  final String by;
  final bool revoked;
  final DateTime created;
}

final class GrantTable extends Table<GrantRow> {
  GrantTable(super.$)
    : id = $.id('id', (s) => s.id, fromString: GrantsId.new, generate: GrantsId.generate),
      who = $.text('who', (s) => s.who),
      role = $.text('role', (s) => s.role),
      by = $.text('by', (s) => s.by),
      revoked = $.boolean('revoked', (s) => s.revoked),
      created = $.createdAt('created', (s) => s.created);

  @override
  GrantRow fromRow(RowReader read) => GrantRow(
    id: read(id),
    who: read(who),
    role: read(role),
    by: read(by),
    revoked: read(revoked),
    created: read(created),
  );

  @override
  final IdColumn<GrantsId> id;
  final TextColumn who;
  final TextColumn role;
  final TextColumn by;
  final BooleanColumn revoked;
  final DateTimeColumn created;
}

/// `grants_who` serves the one read every sign-up and every new galley makes: the grants to an
/// email and to its domain. Not unique: a revoked grant stays beside the one given after it.
final grants = table('grants', GrantTable.new, (t) {
  index('grants_who').on(t.who);
});
