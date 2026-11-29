import 'package:galley_zonai/src/galley/galley_facts.dart';
import 'package:galley_zonai/src/schemas/members.dart';
import 'package:zonai_schema/zonai_schema.dart';

MembersHooks main() => MembersHooks();

/// A membership: an alias no other member of the galley has, revoked members included, since
/// what they wrote still signs with theirs.
final class MembersHooks extends Extension<Member> {
  MembersHooks() : super(members);

  @override
  Future<void> beforeCreate(Member object, Jwt? jwt) async {
    judged({
      'write': 'member',
      'alias': object.alias,
      'aliases': (await GalleyFacts(object.galley.value).aliases).values.toList(),
    });
  }
}
