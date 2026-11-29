import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/schemas/events.dart';

EventsTableRules main() => EventsTableRules();

final class EventsTableRules extends GalleyTableRules<EventTable, EventRow> {
  EventsTableRules() : super(events);
}
