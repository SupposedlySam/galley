import 'package:galley_zonai/src/galley/galley_rate_limits.dart';
import 'package:galley_zonai/src/schemas/marks.dart';

MarksRateLimits main() => MarksRateLimits();

final class MarksRateLimits extends GalleyRateLimits<MarkTable, MarkRow> {
  MarksRateLimits() : super(marks);
}
