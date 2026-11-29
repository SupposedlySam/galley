import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/galley/seats.dart';
import 'package:galley_zonai/src/schemas/galleys.dart';
import 'package:zonai_schema/zonai_schema.dart';

GalleysRowRules main() => GalleysRowRules();

/// A galley is read by its members, and made by the user who owns it, in the same batch as
/// their owner's membership (`MembersRowRules.canCreate`). A galley made alone has no
/// member, so nobody can read or change it; it is refused nowhere, and harms nobody.
final class GalleysRowRules extends GalleyRowRules<GalleyTable, Galley> {
  GalleysRowRules() : super(galleys);

  @override
  Future<Where> scopeOf(Jwt jwt) async =>
      In('id', (await Seats.of(jwt.userId.value)).galleys.toList());

  @override
  Future<bool> canCreate(Jwt? jwt, Galley row) async {
    final writer = writerOf(jwt);
    return writer != null && row.owner.value == writer;
  }
}
