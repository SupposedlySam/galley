import 'package:galley_server/judge.dart';
import 'package:galley_zonai/src/galley/galley_facts.dart';
import 'package:galley_zonai/src/schemas/rounds.dart';
import 'package:zonai_schema/zonai_schema.dart';

RoundsHooks main() => RoundsHooks();

/// A round: the next number in the galley, with frame keys and a manifest the core reads.
final class RoundsHooks extends Extension<Round> {
  RoundsHooks() : super(rounds);

  @override
  Future<void> beforeCreate(Round object, Jwt? jwt) async {
    judged(
      RoundWrite(
        number: object.number,
        frames: object.frames,
        manifest: object.manifest,
        newest: await GalleyFacts(object.galley.value).newest,
      ),
    );
  }
}
