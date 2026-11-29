import 'package:galley_zonai/src/galley/galley_rate_limits.dart';
import 'package:galley_zonai/src/schemas/events.dart';

EventsRateLimits main() => EventsRateLimits();

final class EventsRateLimits extends GalleyRateLimits<EventTable, EventRow> {
  EventsRateLimits() : super(events);
}
