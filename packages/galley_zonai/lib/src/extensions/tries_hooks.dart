import 'package:galley_server/judge.dart';
import 'package:galley_zonai/src/galley/galley_facts.dart';
import 'package:galley_zonai/src/schemas/tries.dart';
import 'package:zonai_schema/zonai_schema.dart';

TriesHooks main() => TriesHooks();

/// A place tried: on a frame of a finished round, with a screen and place that are what its
/// frame and tap say, and no longer than the core allows. A second try of the place is the
/// unique index's to refuse, after this.
final class TriesHooks extends Extension<TriedRow> {
  TriesHooks() : super(tries);

  @override
  Future<void> beforeCreate(TriedRow object, Jwt? jwt) async {
    final facts = GalleyFacts(object.galley.value);
    final round = await GalleyFacts.row('rounds', object.round.value);
    judged(
      TriedWrite(
        row: {
          'frame': object.frame,
          'screen': object.screen,
          'place': object.place,
          'tapped': object.tapped,
        },
        round: ServerRound.ofRow(round, finished: (await facts.finished).contains(round['id'])),
        writer: await facts.memberOf(object.author.value),
      ),
    );
  }
}
