import 'package:galley_zonai/src/galley/galley_rate_limits.dart';
import 'package:galley_zonai/src/schemas/rounds.dart';

RoundsRateLimits main() => RoundsRateLimits();

final class RoundsRateLimits extends GalleyRateLimits<RoundTable, Round> {
  RoundsRateLimits() : super(rounds);
}
