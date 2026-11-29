import 'package:galley_server/galley_server.dart' show SignIn;
import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/galley/seats.dart';
import 'package:galley_zonai/src/schemas/invites.dart';
import 'package:zonai_schema/zonai_schema.dart';

InvitesRowRules main() => InvitesRowRules();

/// An invite is read by the email it is to, so they can see where they may join, and by the
/// galley's owner, who made it. Only the owner makes one.
final class InvitesRowRules extends GalleyRowRules<InviteTable, Invite> {
  InvitesRowRules() : super(invites);

  @override
  Future<Where> scopeOf(Jwt jwt) async {
    final owned = In('galley', (await Seats.of(jwt.userId.value)).owned.toList());
    return switch (jwt.user['email']) {
      final String email => Or([Eq('email', SignIn.emailOf(email)), owned]),
      _ => owned,
    };
  }

  @override
  Future<bool> canCreate(Jwt? jwt, Invite row) async {
    final writer = writerOf(jwt);
    return writer != null && (await Seats.of(writer)).owned.contains(row.galley.value);
  }
}
