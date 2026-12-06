import 'package:galley_core/galley_core.dart';

import 'sign_in.dart';
import 'store.dart';

/// What a grant lets its holder do on a server (docs/DESIGN.md D38).
enum GrantRole {
  /// Signs up uninvited and makes galleys.
  maker,

  /// A maker who also grants and revokes.
  admin,
}

/// That an email, or everyone at a domain, may sign up uninvited and make galleys on this
/// server, as [role] (docs/DESIGN.md D38). Kept by the server, so an operator gives someone
/// access without editing its environment and restarting it.
///
/// Never changed but to revoke it, and never removed: a grant given again is a new one, so the
/// list says who had access, from whom, and since when.
final class Grant {
  /// Grant [id], to [who] as [role], by [by], given at [created].
  const Grant({
    required this.id,
    required this.who,
    required this.role,
    required this.by,
    required this.revoked,
    required this.created,
  });

  /// A `grants` row in the neutral form [GalleyStore] documents.
  factory Grant.fromRow(JsonMap row) {
    try {
      final r = JsonReader(row, 'a grant');
      return Grant(
        id: r.string('id'),
        who: r.string('who'),
        role: switch (r.string('role')) {
          'maker' => GrantRole.maker,
          'admin' => GrantRole.admin,
          final other => throw FormatException('no role "$other"'),
        },
        by: r.string('by'),
        // A row without `revoked` is not one the server wrote, and is not read as standing.
        revoked: r.boolean('revoked'),
        created: DateTime.parse(r.string('created')),
      );
    } on FormatException catch (e) {
      throw Refused.damaged('the server\'s grant ${row['id']} does not read: ${e.message}');
    }
  }

  /// The grant's record id.
  final String id;

  /// An email, or `@` and a domain for everyone at it: in the form [Grants.whoOf] makes.
  final String who;

  /// What it lets them do.
  final GrantRole role;

  /// The email of whoever gave it.
  final String by;

  /// Whether it was taken back. What its holder made stays theirs.
  final bool revoked;

  /// When it was given.
  final DateTime created;
}

/// Who a grant is to, and what it lets an email do: here once, for the server's rules and for
/// every client, so a client refuses what the server would, in the same words, before asking.
abstract final class Grants {
  /// Mail domains anyone can have an address at, for which a domain grant is refused: it would
  /// let the whole world make galleys on a disk the operator pays for (DESIGN D15). A domain
  /// grant is for an organisation's own domain, whose addresses it hands out.
  ///
  /// A short list of the largest, not every free provider: it stops the mistake an operator is
  /// likely to make (granting `@gmail.com` to reach one person), not one they would have to
  /// work at. A person at any of these is granted by their email. Rejected: refusing every
  /// domain not proven an organisation's, which nothing on the server could prove; and a list
  /// fetched from elsewhere, which would put a network call and its failure in every grant.
  static const publicDomains = {
    'aol.com',
    'gmail.com',
    'googlemail.com',
    'gmx.com',
    'gmx.net',
    'hotmail.com',
    'icloud.com',
    'live.com',
    'mac.com',
    'mail.com',
    'me.com',
    'msn.com',
    'outlook.com',
    'pm.me',
    'proton.me',
    'protonmail.com',
    'qq.com',
    'yahoo.com',
    'yandex.com',
    'zoho.com',
  };

  /// What [text] grants to, trimmed and lower-cased as every email is compared
  /// ([SignIn.emailOf]): an email, or `@` and a domain. Refused when it is neither, or is a
  /// domain in [publicDomains].
  static String whoOf(String text) {
    final who = SignIn.emailOf(text);
    if (who.startsWith('@')) {
      final domain = who.substring(1);
      if (!RegExp(r'^[a-z0-9-]+(\.[a-z0-9-]+)+$').hasMatch(domain)) {
        throw Refused.invalid('"$who" is not @ and a domain, as @example.com is');
      }
      if (publicDomains.contains(domain)) {
        throw Refused.invalid(
          'anyone can have an address at $domain, so it is not granted as a domain: grant the '
          'person by their email',
        );
      }
      return who;
    }
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(who)) {
      throw Refused.invalid('"$who" is not an email, nor @ and a domain');
    }
    return who;
  }

  /// The grants that would cover [email], in the form [whoOf] makes: the email itself, and its
  /// domain. A domain covers its own addresses only, not a subdomain's: `@example.com` does not
  /// cover `a@mail.example.com`, which may be another organisation's.
  static List<String> covering(String email) {
    final e = SignIn.emailOf(email);
    final at = e.lastIndexOf('@');
    return [e, if (at >= 0) e.substring(at)];
  }

  /// What [email] may do: [GrantRole.admin] for an owner the operator named ([owners], in the
  /// form [SignIn.emailOf] makes), otherwise the most any of [granted] gives, or null for
  /// nothing. [granted] are the roles of the unrevoked grants [covering] the email.
  ///
  /// An owner the operator named is an admin whatever the grants say, so no revoke locks the
  /// server's last admin out: the environment is the root, and only the operator edits it.
  static GrantRole? roleOf(
    String email, {
    required Set<String> owners,
    required Iterable<GrantRole> granted,
  }) {
    if (owners.contains(SignIn.emailOf(email))) return GrantRole.admin;
    if (granted.contains(GrantRole.admin)) return GrantRole.admin;
    if (granted.contains(GrantRole.maker)) return GrantRole.maker;
    return null;
  }
}

/// The server's grants, as an admin manages them: who may sign up uninvited and make galleys.
final class ServerGrants {
  /// The grants of the server [store] is signed in to.
  const ServerGrants(this.store);

  /// The server, as the user signed in to it.
  final GalleyStore store;

  /// Every grant, revoked ones too, in the order they were given. Only an admin may read them.
  Future<List<Grant>> list() => store.grants();

  /// Grants [text], an email or `@` and a domain ([Grants.whoOf]), [role]. Refused before it is
  /// asked when [text] is neither or is a public domain, and by the server when they hold a
  /// grant already: one is revoked before another is given, so the list never holds two that
  /// disagree.
  Future<Grant> grant(String text, {GrantRole role = GrantRole.maker}) async {
    final who = Grants.whoOf(text);
    if (who.startsWith('@') && role == GrantRole.admin) {
      throw Refused.invalid('an admin is one person, granted by their email, not $who');
    }
    return store.grant(who, role);
  }

  /// Revokes every standing grant to [text], and returns them as they are now. Refused as
  /// missing when there is none: an owner the operator named holds none to revoke.
  Future<List<Grant>> ungrant(String text) async {
    final who = Grants.whoOf(text);
    final standing = [
      for (final g in await list())
        if (g.who == who && !g.revoked) g,
    ];
    if (standing.isEmpty) throw Refused.missing('$who holds no grant to revoke');
    return [for (final g in standing) await store.revokeGrant(g.id)];
  }
}
