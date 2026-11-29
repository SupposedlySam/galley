import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/galley/seats.dart';
import 'package:galley_zonai/src/galley/server_reads.dart';
import 'package:galley_zonai/src/schemas/events.dart';
import 'package:zonai_schema/zonai_schema.dart';

EventsRowRules main() => EventsRowRules();

/// An event is read by every member of its mark's galley, and written by any member who is
/// not revoked, as themselves. Whether the mark's history allows it, and whether the writer's
/// role may answer, is the judge's (`EventsHooks`).
final class EventsRowRules extends GalleyRowRules<EventTable, EventRow> {
  EventsRowRules() : super(events);

  @override
  Future<Where> scopeOf(Jwt jwt) async =>
      In('galley', (await Seats.of(jwt.userId.value)).galleys.toList());

  @override
  Future<bool> canCreate(Jwt? jwt, EventRow row) async {
    final writer = writerOf(jwt);
    final galley = row.galley.value;
    return writer != null &&
        row.author.value == writer &&
        (await Seats.of(writer)).galleys.contains(galley) &&
        await isOfGalley('marks', row.mark.value, galley);
  }
}
