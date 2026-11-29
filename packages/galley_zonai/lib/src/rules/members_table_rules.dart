import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/schemas/members.dart';
import 'package:zonai_schema/zonai_schema.dart';

MembersTableRules main() => MembersTableRules();

/// Members are the one table with an update: an owner revoking a reviewer, or restoring them
/// (`MembersRowRules.canUpdate`).
final class MembersTableRules extends GalleyTableRules<MemberTable, Member> {
  MembersTableRules() : super(members);

  @override
  Future<bool> canUpdate(Jwt? jwt) async => jwt != null;
}
