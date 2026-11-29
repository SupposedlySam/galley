import 'package:galley_zonai/src/galley/galley_rate_limits.dart';
import 'package:galley_zonai/src/schemas/visits.dart';

VisitsRateLimits main() => VisitsRateLimits();

final class VisitsRateLimits extends GalleyRateLimits<VisitTable, VisitRow> {
  VisitsRateLimits() : super(visits);
}
