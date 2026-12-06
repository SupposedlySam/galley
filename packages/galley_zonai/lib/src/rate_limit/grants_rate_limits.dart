import 'package:galley_zonai/src/galley/galley_rate_limits.dart';
import 'package:galley_zonai/src/schemas/grants.dart';

GrantsRateLimits main() => GrantsRateLimits();

final class GrantsRateLimits extends GalleyRateLimits<GrantTable, GrantRow> {
  GrantsRateLimits() : super(grants);
}
