import 'package:galley_server/galley_server.dart' show SignIn;
import 'package:galley_zonai/src/galley/access.dart';
import 'package:galley_zonai/src/galley/server_reads.dart';
import 'package:galley_zonai/src/schemas/users.dart';
import 'package:zonai_schema/zonai_schema.dart';

UsersHooks main() => UsersHooks();

/// Who may become a user: an email an owner invited, or one that may make galleys
/// ([Access.of]): an owner the operator named in `GALLEY_OWNERS`, or one a standing grant
/// covers, by its email or its domain (DESIGN D38). Both are read on each sign-up, so a grant
/// given lets its holder sign up at once, with no restart. Nobody else signs up, so a
/// stranger's code is never mailed.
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
    if (await Access.of(email) != null) return;
    if ((await ServerReads.all('invites', Eq('email', email))).isNotEmpty) return;
    throw const SignUpDeclinedException(SignIn.declined);
  }

  @override
  Future<void> onSignUp(User user, Jwt? jwt) async {}

  @override
  Future<void> onSignIn(User user, Jwt? jwt) async {}

  @override
  Future<void> afterCreateSuccess(User row, Jwt? jwt) async {}
}
