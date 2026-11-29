import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/galley/seats.dart';
import 'package:galley_zonai/src/schemas/visits.dart';
import 'package:zonai_schema/zonai_schema.dart';

VisitsRowRules main() => VisitsRowRules();

/// A visit is its member's own: read and kept only by the user whose unrevoked membership it
/// is of.
final class VisitsRowRules extends GalleyRowRules<VisitTable, VisitRow> {
  VisitsRowRules() : super(visits);

  @override
  Future<Where> scopeOf(Jwt jwt) async =>
      In('member', (await Seats.of(jwt.userId.value)).members.toList());

  @override
  Future<bool> canCreate(Jwt? jwt, VisitRow row) async {
    final writer = writerOf(jwt);
    return writer != null && (await Seats.of(writer)).members.contains(row.member.value);
  }
}
