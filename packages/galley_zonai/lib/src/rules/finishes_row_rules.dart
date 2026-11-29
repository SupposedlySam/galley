import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/galley/seats.dart';
import 'package:galley_zonai/src/galley/server_reads.dart';
import 'package:galley_zonai/src/schemas/finishes.dart';
import 'package:zonai_schema/zonai_schema.dart';

FinishesRowRules main() => FinishesRowRules();

/// A finish is read by every member of its galley, since its placements are where each mark
/// stands in the round. Only the owner finishes a round of theirs.
final class FinishesRowRules extends GalleyRowRules<FinishTable, Finish> {
  FinishesRowRules() : super(finishes);

  @override
  Future<Where> scopeOf(Jwt jwt) async =>
      In('galley', (await Seats.of(jwt.userId.value)).galleys.toList());

  @override
  Future<bool> canCreate(Jwt? jwt, Finish row) async {
    final writer = writerOf(jwt);
    final galley = row.galley.value;
    return writer != null &&
        (await Seats.of(writer)).owned.contains(galley) &&
        await isOfGalley('rounds', row.round.value, galley);
  }
}
