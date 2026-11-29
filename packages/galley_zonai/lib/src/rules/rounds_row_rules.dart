import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/galley/seats.dart';
import 'package:galley_zonai/src/schemas/rounds.dart';
import 'package:zonai_schema/zonai_schema.dart';

RoundsRowRules main() => RoundsRowRules();

/// A round is read by its galley's owner from the moment it is made, and by its reviewers
/// once it is finished: a round still being pushed is not yet anything to review. Only the
/// owner makes one.
final class RoundsRowRules extends GalleyRowRules<RoundTable, Round> {
  RoundsRowRules() : super(rounds);

  @override
  Future<Where> scopeOf(Jwt jwt) async {
    final seats = await Seats.of(jwt.userId.value);
    return Or([In('galley', seats.owned.toList()), In('id', await seats.finishedRounds())]);
  }

  @override
  Future<bool> canCreate(Jwt? jwt, Round row) async {
    final writer = writerOf(jwt);
    return writer != null && (await Seats.of(writer)).owned.contains(row.galley.value);
  }
}
