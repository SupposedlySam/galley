import 'package:galley_server/judge.dart';
import 'package:galley_zonai/src/galley/galley_facts.dart';
import 'package:galley_zonai/src/schemas/visits.dart';
import 'package:zonai_schema/zonai_schema.dart';

VisitsHooks main() => VisitsHooks();

/// A visit: to a finished round of the member's galley, after the one it is [VisitRow.over].
///
/// The visit it is over is the member's newest because the chain cannot fork: one visit per
/// (member, over) lands (`visits_member_over`), so a tab that read an older visit is refused
/// as a conflict, reads again, and writes over the newest.
final class VisitsHooks extends Extension<VisitRow> {
  VisitsHooks() : super(visits);

  @override
  Future<void> beforeCreate(VisitRow object, Jwt? jwt) async {
    final member = await GalleyFacts.row('members', object.member.value);
    final kept = object.over.isEmpty ? null : await GalleyFacts.row('visits', object.over);
    if (kept != null && kept['member'] != object.member.value) {
      throw const HttpError.badRequest(
        code: 'refused',
        message: 'a visit follows a visit of the same member',
      );
    }
    judged(
      VisitWrite(
        latest: object.latest,
        before: object.before,
        kept: kept == null ? null : Visit.fromJson(kept, 'visits ${kept['id']}'),
        finished: await GalleyFacts(member['galley']! as String).finishedNumbers,
      ),
    );
  }
}
