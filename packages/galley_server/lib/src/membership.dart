import 'package:galley_core/galley_core.dart';

import 'sign_in.dart';
import 'store.dart';

/// A galley's owner or reviewer (docs/DESIGN.md D15), by the alias every mark and event they
/// write is signed with.
final class Member {
  /// [alias], [user]'s membership of [galley] as [role].
  const Member({
    required this.id,
    required this.galley,
    required this.user,
    required this.alias,
    required this.role,
    required this.revoked,
  });

  /// A `members` row in the neutral form [GalleyStore] documents.
  factory Member.fromRow(JsonMap row) {
    try {
      return Member._fromRow(row);
    } on FormatException catch (e) {
      throw Refused.damaged('the server\'s member ${row['id']} does not read: ${e.message}');
    }
  }

  factory Member._fromRow(JsonMap row) {
    final r = JsonReader(row, 'a member');
    return Member(
      id: r.string('id'),
      galley: r.string('galley'),
      user: r.string('user'),
      alias: r.string('alias'),
      role: switch (r.string('role')) {
        'owner' => MemberRole.owner,
        'reviewer' => MemberRole.reviewer,
        final other => throw Refused.damaged('member ${row['id']} has no role "$other"'),
      },
      // A row without `revoked` is not a member the server wrote, and is not read as one who
      // was never revoked: an unknown is not an answer.
      revoked: r.boolean('revoked'),
    );
  }

  /// The membership's record id.
  final String id;

  /// The galley's record id.
  final String galley;

  /// The user's record id.
  final String user;

  /// What they sign with.
  final String alias;

  /// What they may do.
  final MemberRole role;

  /// Whether the owner has taken their access away. What they wrote stays, signed.
  final bool revoked;
}

/// What a member may do: the owner pushes rounds and answers marks; a reviewer raises marks,
/// and verifies or reopens the answers.
enum MemberRole {
  /// Pushes rounds, answers marks, and invites and revokes reviewers.
  owner,

  /// Raises marks, and verifies or reopens their answers.
  reviewer,
}

/// One galley's members, as its owner manages them.
final class GalleyMembers {
  /// The members of [galleyId], through [store].
  const GalleyMembers(this.store, {required this.galleyId});

  /// The server, as the user signed in to it.
  final GalleyStore store;

  /// The galley's record id.
  final String galleyId;

  /// Every member, revoked ones too, in the order they joined.
  Future<List<Member>> members() => store.members(galleyId);

  /// Invites [email]: the server makes them a user if they are not one, and they sign in by
  /// the code it mails them, then join under the alias they choose. Only the owner invites.
  Future<void> invite(String email) => store.invite(galleyId, SignIn.emailOf(email));

  /// Takes [alias]'s access away ([revoked] true), or gives it back. What they wrote stays,
  /// signed with their alias; nothing is erased. Only the owner does this, and only to a
  /// reviewer.
  Future<Member> setRevoked(String alias, {bool revoked = true}) async {
    final all = await members();
    final member = all.where((m) => m.alias == alias).firstOrNull;
    if (member == null) {
      throw Refused.missing(
        'the galley has no member "$alias"; its members are ${all.map((m) => m.alias).join(', ')}',
      );
    }
    return store.setRevoked(member.id, revoked: revoked);
  }
}

/// What a signed-in user does across galleys: makes one, joins one they were invited to, and
/// lists the ones they are in.
final class ServerAccount {
  /// The user signed in to [store].
  const ServerAccount(this.store);

  /// The server, as the user signed in to it.
  final GalleyStore store;

  /// Who is signed in.
  Session get session => store.session;

  /// Makes a galley named [name] owned by the user, who signs as [alias], and returns its id.
  /// The galley and the owner's membership are made in one write (DESIGN D15).
  Future<String> create(String name, {required String alias}) =>
      store.createGalley(name, alias: alias);

  /// Joins [galleyId] as a reviewer who signs as [alias], by the open invite to the user's
  /// email, which the server burns in the same transaction.
  Future<Member> join(String galleyId, {required String alias}) =>
      store.join(galleyId, alias: alias);

  /// Where the user stands in galley [galleyId]: a member, one whose access was revoked, invited
  /// to it, or none of these.
  ///
  /// Here once, for every way in: the CLI's `link` and its linked commands, and the canvas.
  /// The invites are asked for only when the user is not a member, since a member's invite was
  /// burned when they joined.
  Future<Standing> standingIn(String galleyId) async {
    final mine = (await memberships()).where((m) => m.galley == galleyId).firstOrNull;
    if (mine != null) return mine.revoked ? RevokedFrom(mine) : Joined(mine);
    return (await invites()).contains(galleyId) ? const InvitedTo() : const Outside();
  }

  /// Every galley the user stands in, with where they stand: each of their seats in the order
  /// they took them, then each galley they are invited to and have not joined. A galley they
  /// are outside of is not among them; none at all is a user in no galley, not an unknown.
  ///
  /// What the canvas at a server's bare address signs a user in to: one is opened as its link
  /// would open it, and several are listed to choose from (galley_web's `ServerEntry`). Here,
  /// once, beside [standingIn], so the two cannot disagree on what a standing is.
  ///
  /// A name is given only where the user may read it: a seat whose access stands. A revoked
  /// member may not read the galley, and an invited one may not until they join (the server's
  /// rule, `GalleysRowRules`), so theirs is null and says so. Rejected: reading the names as
  /// the server, to show them; a galley is shown only to its members (DESIGN D15).
  Future<List<GalleyPlace>> places() async {
    final (seats, invited) = await (memberships(), invites()).wait;
    final names = await store.galleyNames([
      for (final m in seats)
        if (!m.revoked) m.galley,
    ]);
    return [
      for (final m in seats)
        GalleyPlace(m.galley, names[m.galley], m.revoked ? RevokedFrom(m) : Joined(m)),
      for (final g in invited) GalleyPlace(g, null, const InvitedTo()),
    ];
  }

  /// The user's own memberships, revoked ones too, so a revoked member is told so rather than
  /// shown nothing.
  Future<List<Member>> memberships() => store.memberships();

  /// The galleys the user has an open invite to, by id. Their names are not readable until
  /// the user joins: a galley is shown only to its members.
  Future<List<String>> invites() => store.invites();
}

/// A galley a user stands in ([ServerAccount.places]).
final class GalleyPlace {
  /// Galley [galley], named [name] where the user may read it, where they stand [standing].
  const GalleyPlace(this.galley, this.name, this.standing);

  /// The galley's record id.
  final String galley;

  /// Its name, or null where the user may not read it: revoked, or not joined yet. Null too
  /// for a seat whose access stands when the server did not answer its galley, which zonai's
  /// cache of who may read what can do for a moment after a join.
  final String? name;

  /// Where they stand: never [Outside].
  final Standing standing;
}

/// Where a user stands in a galley ([ServerAccount.standingIn]). Each way in says what it
/// means in its own words; what the user may read is still the server's rule, which this does
/// not replace.
sealed class Standing {
  const Standing();
}

/// A member, whose access stands.
final class Joined extends Standing {
  /// [member]'s standing.
  const Joined(this.member);

  /// The membership.
  final Member member;
}

/// A member whose access the owner revoked. What they wrote is kept.
final class RevokedFrom extends Standing {
  /// [member]'s standing.
  const RevokedFrom(this.member);

  /// The membership, revoked.
  final Member member;
}

/// Not a member, with an open invite to the galley: they may join it.
final class InvitedTo extends Standing {
  /// Invited.
  const InvitedTo();
}

/// Neither a member nor invited.
final class Outside extends Standing {
  /// Outside.
  const Outside();
}
