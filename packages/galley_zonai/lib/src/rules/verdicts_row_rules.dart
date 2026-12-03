import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/galley/seats.dart';
import 'package:galley_zonai/src/galley/server_reads.dart';
import 'package:galley_zonai/src/schemas/verdicts.dart';
import 'package:zonai_schema/zonai_schema.dart';

VerdictsRowRules main() => VerdictsRowRules();

/// A verdict is read by every member of its galley, and given by any member who is not
/// revoked, as themselves, on a round of that galley. That they are a reviewer, and which
/// round, is the judge's (`VerdictsHooks`), which says why.
final class VerdictsRowRules extends GalleyRowRules<VerdictTable, VerdictRow> {
  VerdictsRowRules() : super(verdicts);

  @override
  Future<Where> scopeOf(Jwt jwt) async =>
      In('galley', (await Seats.of(jwt.userId.value)).galleys.toList());

  @override
  Future<bool> canCreate(Jwt? jwt, VerdictRow row) async {
    final writer = writerOf(jwt);
    final galley = row.galley.value;
    return writer != null &&
        row.author.value == writer &&
        (await Seats.of(writer)).galleys.contains(galley) &&
        await isOfGalley('rounds', row.round.value, galley);
  }
}
