import 'dart:io';

import 'package:galley_server/galley_server.dart' show OperatorSettings, SignIn;
import 'package:galley_zonai/src/galley/server_reads.dart';
import 'package:galley_zonai/src/schemas/users.dart';
import 'package:zonai_schema/zonai_schema.dart';

UsersHooks main() => UsersHooks();

/// Who may become a user: an email an owner invited, or one the operator named an owner in
/// `GALLEY_OWNERS` ([OperatorSettings.owners]), read on each sign-up so an owner added to the
/// environment needs only a restart. Nobody else signs up, so a stranger's code is never
/// mailed.
///
/// zonai declines a sign-up with a 403 and the reason (`SignUpDeclinedException`), where an
/// invited email is mailed a code: the answer says who is invited. The front door answers
/// both the same (DESIGN D19), since nobody should learn from Galley who reviews for whom.
///
/// zonai's own mails on sign-up (a verification link) and sign-in (a login notice) are not
/// sent: the code that signed them in was mailed to the same address a moment before, so
/// either would be a second mail saying what the first did.
final class UsersHooks extends Extension<User> with AuthExtension<User> {
  UsersHooks() : super(users);

  @override
  Future<void> beforeSignUp(SignUpCandidate candidate, Jwt? jwt) async {
    final email = SignIn.emailOf(candidate.email);
    if (OperatorSettings.from(Platform.environment).owners.contains(email)) return;
    if ((await ServerReads.all('invites', Eq('email', email))).isNotEmpty) return;
    throw const SignUpDeclinedException('this email is not invited to a galley');
  }

  @override
  Future<void> onSignUp(User user, Jwt? jwt) async {}

  @override
  Future<void> onSignIn(User user, Jwt? jwt) async {}

  @override
  Future<void> afterCreateSuccess(User row, Jwt? jwt) async {}
}
