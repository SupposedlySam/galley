import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/galley/seats.dart';
import 'package:galley_zonai/src/galley/server_reads.dart';
import 'package:galley_zonai/src/schemas/tries.dart';
import 'package:zonai_schema/zonai_schema.dart';

TriesRowRules main() => TriesRowRules();

/// A place tried is read by every member of its galley, so the owner sees every reviewer's,
/// and kept by any member who is not revoked, as themselves, on a round of that galley. Which
/// round, frame and place is the judge's (`TriesHooks`).
final class TriesRowRules extends GalleyRowRules<TriedTable, TriedRow> {
  TriesRowRules() : super(tries);

  @override
  Future<Where> scopeOf(Jwt jwt) async =>
      In('galley', (await Seats.of(jwt.userId.value)).galleys.toList());

  @override
  Future<bool> canCreate(Jwt? jwt, TriedRow row) async {
    final writer = writerOf(jwt);
    final galley = row.galley.value;
    return writer != null &&
        row.author.value == writer &&
        (await Seats.of(writer)).galleys.contains(galley) &&
        await isOfGalley('rounds', row.round.value, galley);
  }
}
