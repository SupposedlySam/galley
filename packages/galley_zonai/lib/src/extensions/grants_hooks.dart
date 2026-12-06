import 'dart:io';

import 'package:galley_core/galley_core.dart' show Refused;
import 'package:galley_server/galley_server.dart' show Grants, OperatorSettings;
import 'package:galley_zonai/src/galley/server_reads.dart';
import 'package:galley_zonai/src/schemas/grants.dart';
import 'package:zonai_schema/zonai_schema.dart';

GrantsHooks main() => GrantsHooks();

/// A grant: to an email or `@` and a domain in the one form [Grants.whoOf] makes, never to a
/// domain anyone can have an address at, as `maker` or `admin` (an admin only by email), to
/// someone who holds none standing.
///
/// Refused rather than changed: a hook cannot change the row it is shown, and the admin should
/// be told what was kept. One standing grant per holder, so revoking takes all they had: a
/// second one, standing beside the first, would keep their access through a revoke that named
/// only the first. Checked here, inside the write, since hooks and writes are serialized
/// (`ServerReads`); an index cannot say "one unrevoked".
///
/// An owner the operator named is refused a grant: they are an admin by the environment, which
/// no grant adds to and no revoke takes from (DESIGN D38), and a grant to them would read in the
/// list as access that a revoke could end.
final class GrantsHooks extends Extension<GrantRow> {
  GrantsHooks() : super(grants);

  @override
  Future<void> beforeCreate(GrantRow object, Jwt? jwt) async {
    final String who;
    try {
      who = Grants.whoOf(object.who);
    } on Refused catch (e) {
      throw _refused(e.message);
    }
    if (object.who != who) {
      throw _refused('a grant is to "$who", trimmed and in lower case, not "${object.who}"');
    }
    switch (object.role) {
      case 'maker':
        break;
      case 'admin' when who.startsWith('@'):
        throw _refused('an admin is one person, granted by their email, not $who');
      case 'admin':
        break;
      default:
        throw _refused('a grant is as "maker" or "admin", not "${object.role}"');
    }
    if (OperatorSettings.from(Platform.environment).isOwner(who)) {
      throw HttpError.conflict(
        code: 'refused',
        message: '$who is an owner the operator named, and an admin without a grant',
      );
    }
    final standing = await ServerReads.all(
      'grants',
      And([Eq('who', who), const Eq('revoked', false)]),
    );
    if (standing.isNotEmpty) {
      throw HttpError.conflict(
        code: 'refused',
        message: '$who holds a grant already: revoke it before giving another',
      );
    }
  }

  static HttpError _refused(String message) =>
      HttpError.badRequest(code: 'refused', message: message);
}
