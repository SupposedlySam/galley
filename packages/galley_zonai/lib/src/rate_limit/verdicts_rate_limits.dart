import 'package:galley_zonai/src/galley/galley_rate_limits.dart';
import 'package:galley_zonai/src/schemas/verdicts.dart';

VerdictsRateLimits main() => VerdictsRateLimits();

final class VerdictsRateLimits extends GalleyRateLimits<VerdictTable, VerdictRow> {
  VerdictsRateLimits() : super(verdicts);
}
