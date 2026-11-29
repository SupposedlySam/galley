import 'package:galley_server/galley_server.dart' show SignIn;
import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/galley/seats.dart';
import 'package:galley_zonai/src/galley/server_reads.dart';
import 'package:galley_zonai/src/schemas/members.dart';
import 'package:zonai_schema/zonai_schema.dart';

MembersRowRules main() => MembersRowRules();

/// A user reads their own memberships, revoked ones too, so they can be told they were
/// revoked, and every membership of a galley they sit in, so every author is named.
///
/// A user takes a seat only for themselves, unrevoked: as `owner` of a galley they own, or
/// as `reviewer` of a galley whose owner invited their email. Only the owner changes a seat
/// after, and only whether a reviewer's is revoked.
final class MembersRowRules extends GalleyRowRules<MemberTable, Member> {
  MembersRowRules() : super(members);

  @override
  Future<Where> scopeOf(Jwt jwt) async => Or([
    Eq('user', jwt.userId.value),
    In('galley', (await Seats.of(jwt.userId.value)).galleys.toList()),
  ]);

  @override
  Future<bool> canCreate(Jwt? jwt, Member row) async {
    final writer = writerOf(jwt);
    if (writer == null || row.user.value != writer || row.revoked) return false;
    final galley = row.galley.value;
    return switch (row.role) {
      // The galley is absent when it is made in this batch: a batch's rules are asked of the
      // database as it was before it (zonai docs, batch). Its own rule then says the writer
      // owns it, and the reference to it says it is in the batch, or the batch is refused.
      'owner' => switch (await ServerReads.byId('galleys', galley)) {
        null => true,
        final g => g['owner'] == writer,
      },
      'reviewer' => _invited(jwt!, galley),
      _ => false,
    };
  }

  /// Whether [galley]'s owner invited the email [jwt] signed in with. An invite is open until
  /// it is taken: the one membership a user may have in a galley (`members_galley_user`) is
  /// what taking it makes.
  Future<bool> _invited(Jwt jwt, String galley) async {
    final email = switch (jwt.user['email']) {
      final String e => SignIn.emailOf(e),
      _ => null,
    };
    if (email == null) return false;
    final open = await ServerReads.all('invites', And([Eq('galley', galley), Eq('email', email)]));
    return open.isNotEmpty;
  }

  @override
  Future<bool> canUpdate(Jwt? jwt, Member before, Member after) async {
    final writer = writerOf(jwt);
    if (writer == null || before.role != 'reviewer') return false;
    final onlyRevoked =
        after.id == before.id &&
        after.galley == before.galley &&
        after.user == before.user &&
        after.role == before.role &&
        after.alias == before.alias &&
        after.created == before.created;
    return onlyRevoked && (await Seats.of(writer)).owned.contains(before.galley.value);
  }
}
