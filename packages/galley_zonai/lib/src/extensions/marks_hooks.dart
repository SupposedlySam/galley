import 'package:galley_zonai/src/galley/galley_facts.dart';
import 'package:galley_zonai/src/schemas/marks.dart';
import 'package:zonai_schema/zonai_schema.dart';

MarksHooks main() => MarksHooks();

/// A mark: raised on the newest finished round, on a frame it has, with an anchor, a pin and
/// a note the core reads.
final class MarksHooks extends Extension<MarkRow> {
  MarksHooks() : super(marks);

  @override
  Future<void> beforeCreate(MarkRow object, Jwt? jwt) async {
    final facts = GalleyFacts(object.galley.value);
    final round = await GalleyFacts.row('rounds', object.round.value);
    judged({
      'write': 'mark',
      'mark': {
        'frame': object.frame,
        'anchor': object.anchor,
        'pin': object.pin,
        'note': object.note,
      },
      'round': {
        'number': round['number'],
        'finished': (await facts.finished).contains(round['id']),
        'frames': round['frames'],
      },
      'newest': await facts.newestFinished,
    });
  }
}
