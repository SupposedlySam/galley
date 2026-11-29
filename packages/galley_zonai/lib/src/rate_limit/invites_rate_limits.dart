import 'package:galley_zonai/src/galley/galley_rate_limits.dart';
import 'package:galley_zonai/src/schemas/invites.dart';

InvitesRateLimits main() => InvitesRateLimits();

final class InvitesRateLimits extends GalleyRateLimits<InviteTable, Invite> {
  InvitesRateLimits() : super(invites);
}
