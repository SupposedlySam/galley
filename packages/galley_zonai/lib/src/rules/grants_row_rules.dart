import 'package:galley_zonai/src/galley/access.dart';
import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/schemas/grants.dart';
import 'package:zonai_schema/zonai_schema.dart';

GrantsRowRules main() => GrantsRowRules();

/// An admin (`Access.administers`) reads every grant, gives one as themselves, and revokes
/// one. Nobody else does any of it, and nobody gives a grant back once it is revoked: a grant
/// given again is a new row, so the list keeps who had access and from whom.
///
/// That a grant is to an email or a domain that may have one, and that its holder has none
/// standing, is the hook's (`GrantsHooks`), which says why it refuses.
final class GrantsRowRules extends GalleyRowRules<GrantTable, GrantRow> {
  GrantsRowRules() : super(grants);

  /// Every grant for an admin, and none for anyone else, whom the table's rules refuse before
  /// this. Every grant is asked for as those whose `who` is not empty, which is every one (the
  /// hook refuses a grant to nothing). Rejected: no scope (null) for an admin, as for the server.
  /// Observed on zonai 0.16.1: a list read with no scope is answered without its `total`, which
  /// galley_server's paging reads (`ZonaiTables.list`) and refuses the list as damaged without.
  @override
  Future<Where> scopeOf(Jwt jwt) async =>
      await Access.administers(jwt) ? const NotIn('who', ['']) : GalleyRowRules.nothing;

  @override
  Future<bool> canCreate(Jwt? jwt, GrantRow row) async {
    final writer = writerOf(jwt);
    if (writer == null || row.revoked || !await Access.administers(jwt)) return false;
    return row.by == await Access.emailOf(writer);
  }

  @override
  Future<bool> canUpdate(Jwt? jwt, GrantRow before, GrantRow after) async {
    if (writerOf(jwt) == null || before.revoked || !after.revoked) return false;
    final onlyRevoked =
        after.id == before.id &&
        after.who == before.who &&
        after.role == before.role &&
        after.by == before.by &&
        after.created == before.created;
    return onlyRevoked && await Access.administers(jwt);
  }
}
