import 'package:galley_zonai/src/galley/galley_rate_limits.dart';
import 'package:galley_zonai/src/schemas/tries.dart';

TriesRateLimits main() => TriesRateLimits();

final class TriesRateLimits extends GalleyRateLimits<TriedTable, TriedRow> {
  TriesRateLimits() : super(tries);
}
