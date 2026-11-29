import 'package:galley_server/judge.dart';
import 'package:galley_zonai/src/galley/galley_facts.dart';
import 'package:galley_zonai/src/schemas/finishes.dart';
import 'package:zonai_schema/zonai_schema.dart';

FinishesHooks main() => FinishesHooks();

/// Finishing a round: every file its manifest lists is there, and the placements name every
/// mark raised on an earlier round. A round is finished once (`finishes_round`).
final class FinishesHooks extends Extension<Finish> {
  FinishesHooks() : super(finishes);

  @override
  Future<void> beforeCreate(Finish object, Jwt? jwt) async {
    final facts = GalleyFacts(object.galley.value);
    final round = await GalleyFacts.row('rounds', object.round.value);
    final finishing = ServerRound.ofRow(
      round,
      finished: (await facts.finished).contains(round['id']),
    );
    final earlier = [
      for (final r in await facts.rounds)
        if ((r['number']! as int) < finishing.number) r['id']! as String,
    ];
    judged(
      FinishWrite(
        round: finishing,
        files: await facts.paths(object.round.value),
        placements: object.placements,
        marks: await facts.signed('marks', In('round', earlier)),
      ),
    );
  }
}
