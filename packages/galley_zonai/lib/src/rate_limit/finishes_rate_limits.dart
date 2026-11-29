import 'package:galley_zonai/src/galley/galley_rate_limits.dart';
import 'package:galley_zonai/src/schemas/finishes.dart';

FinishesRateLimits main() => FinishesRateLimits();

final class FinishesRateLimits extends GalleyRateLimits<FinishTable, Finish> {
  FinishesRateLimits() : super(finishes);
}
