import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/galley/seats.dart';
import 'package:galley_zonai/src/galley/server_reads.dart';
import 'package:galley_zonai/src/schemas/marks.dart';
import 'package:zonai_schema/zonai_schema.dart';

MarksRowRules main() => MarksRowRules();

/// A mark is read by every member of its galley, and raised by any member who is not
/// revoked, as themselves, on a round of that galley. Which round, frame and note is the
/// judge's (`MarksHooks`).
final class MarksRowRules extends GalleyRowRules<MarkTable, MarkRow> {
  MarksRowRules() : super(marks);

  @override
  Future<Where> scopeOf(Jwt jwt) async =>
      In('galley', (await Seats.of(jwt.userId.value)).galleys.toList());

  @override
  Future<bool> canCreate(Jwt? jwt, MarkRow row) async {
    final writer = writerOf(jwt);
    final galley = row.galley.value;
    return writer != null &&
        row.author.value == writer &&
        (await Seats.of(writer)).galleys.contains(galley) &&
        await isOfGalley('rounds', row.round.value, galley);
  }
}
