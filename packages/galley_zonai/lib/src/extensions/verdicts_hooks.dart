import 'package:galley_server/judge.dart';
import 'package:galley_zonai/src/galley/galley_facts.dart';
import 'package:galley_zonai/src/schemas/verdicts.dart';
import 'package:zonai_schema/zonai_schema.dart';

VerdictsHooks main() => VerdictsHooks();

/// A verdict: a reviewer's, on the newest finished round, with a verdict and a note the core
/// reads. On a round a newer one has replaced it is a 409, which the canvas reads again on.
final class VerdictsHooks extends Extension<VerdictRow> {
  VerdictsHooks() : super(verdicts);

  @override
  Future<void> beforeCreate(VerdictRow object, Jwt? jwt) async {
    final facts = GalleyFacts(object.galley.value);
    final round = await GalleyFacts.row('rounds', object.round.value);
    judged(
      RoundVerdictWrite(
        row: {'verdict': object.verdict, 'note': object.note},
        round: ServerRound.ofRow(round, finished: (await facts.finished).contains(round['id'])),
        newestFinished: await facts.newestFinished,
        writer: await facts.memberOf(object.author.value),
      ),
    );
  }
}
