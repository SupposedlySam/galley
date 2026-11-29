import 'package:galley_zonai/src/galley/galley_rate_limits.dart';
import 'package:galley_zonai/src/schemas/galleys.dart';

GalleysRateLimits main() => GalleysRateLimits();

final class GalleysRateLimits extends GalleyRateLimits<GalleyTable, Galley> {
  GalleysRateLimits() : super(galleys);
}
