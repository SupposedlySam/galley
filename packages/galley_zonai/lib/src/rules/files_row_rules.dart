import 'package:galley_zonai/src/galley/galley_facts.dart';
import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/galley/seats.dart';
import 'package:galley_zonai/src/schemas/files.dart';
import 'package:zonai_schema/zonai_schema.dart';

FilesRowRules main() => FilesRowRules();

/// A round's files are read as the round is (`RoundsRowRules`): by the owner always, by
/// reviewers once it is finished. Only the owner adds one, to a round of theirs.
final class FilesRowRules extends GalleyRowRules<FileTable, RoundFileRow> {
  FilesRowRules() : super(files);

  @override
  Future<Where> scopeOf(Jwt jwt) async {
    final seats = await Seats.of(jwt.userId.value);
    return Or([In('galley', seats.owned.toList()), In('round', await seats.finishedRounds())]);
  }

  /// The round is read as the files hook reads it, kept for the files of its push
  /// ([GalleyFacts.keptRound]): zonai asks this twice for every row, and a round's galley never
  /// changes. Rejected: `isOfGalley`, a read for each asking, which was most of what a round's
  /// rows cost (DESIGN D32).
  @override
  Future<bool> canCreate(Jwt? jwt, RoundFileRow row) async {
    final writer = writerOf(jwt);
    final galley = row.galley.value;
    return writer != null &&
        (await Seats.of(writer)).owned.contains(galley) &&
        (await GalleyFacts.keptRound(row.round.value))?['galley'] == galley;
  }
}
