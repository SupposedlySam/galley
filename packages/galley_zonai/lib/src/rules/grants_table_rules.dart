import 'package:galley_zonai/src/galley/access.dart';
import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/schemas/grants.dart';
import 'package:zonai_schema/zonai_schema.dart';

GrantsTableRules main() => GrantsTableRules();

/// Only an admin reads the grants, and is refused rather than shown none otherwise: a list
/// answered empty would tell a maker the server has no grants, which is not so (an unknown is
/// never nothing). Writes are asked of the row rules, as every table's are; an update is the
/// one change a grant has, its revoking.
final class GrantsTableRules extends GalleyTableRules<GrantTable, GrantRow> {
  GrantsTableRules() : super(grants);

  @override
  Future<bool> canView(Jwt? jwt) => Access.administers(jwt);

  @override
  Future<bool> canList(Jwt? jwt) => Access.administers(jwt);

  @override
  Future<bool> canUpdate(Jwt? jwt) async => jwt != null;
}
