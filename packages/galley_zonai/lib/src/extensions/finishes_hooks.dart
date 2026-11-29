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
    final number = round['number']! as int;
    final earlier = [
      for (final r in await facts.rounds)
        if ((r['number']! as int) < number) r['id']! as String,
    ];
    judged({
      'write': 'finish',
      'round': {
        'number': number,
        'finished': (await facts.finished).contains(round['id']),
        'manifest': round['manifest'],
      },
      'files': [
        for (final f in await GalleyFacts.rows('files', Eq('round', object.round.value))) f['path'],
      ],
      'placements': object.placements,
      'marks': await facts.signed('marks', In('round', earlier)),
    });
  }
}
