import 'package:galley_zonai/src/galley/galley_facts.dart';
import 'package:galley_zonai/src/schemas/events.dart';
import 'package:zonai_schema/zonai_schema.dart';

EventsHooks main() => EventsHooks();

/// An event: one its mark's history allows, an answer only from the owner, numbered next.
///
/// Two events sent at once are judged one after the other, since a hook runs on zonai's one
/// writing chain: the second is judged against a history that holds the first, and its `seq`
/// is no longer next. The unique (mark, seq) index is a second guard, for a writer that is
/// not this hook. Neither writer is retried: a refusal is the answer.
final class EventsHooks extends Extension<EventRow> {
  EventsHooks() : super(events);

  @override
  Future<void> beforeCreate(EventRow object, Jwt? jwt) async {
    final facts = GalleyFacts(object.galley.value);
    final mark = object.mark.value;
    final writer = await facts.memberOf(object.author.value);
    final history = await facts.signed('events', Eq('mark', mark));
    history.sort((a, b) => (a['seq']! as int).compareTo(b['seq']! as int));
    judged({
      'write': 'event',
      'mark': (await facts.signed('marks', Eq('id', mark))).single,
      'history': history,
      'event': {
        'seq': object.seq,
        'kind': object.kind,
        'answer': object.answer,
        'commit': object.commit,
        'note': object.note,
      },
      'role': writer?['role'],
      'by': writer?['alias'],
    });
  }
}
