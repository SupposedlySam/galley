import 'package:galley_zonai/src/galley/galley_rate_limits.dart';
import 'package:galley_zonai/src/schemas/members.dart';

MembersRateLimits main() => MembersRateLimits();

final class MembersRateLimits extends GalleyRateLimits<MemberTable, Member> {
  MembersRateLimits() : super(members);
}
