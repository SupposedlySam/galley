import 'package:galley_server/galley_server.dart' show SignIn;
import 'package:galley_zonai/src/schemas/invites.dart';
import 'package:zonai_schema/zonai_schema.dart';

InvitesHooks main() => InvitesHooks();

/// An invite: to an email in the one form every email is compared in ([SignIn.emailOf]), so
/// the invitee's sign-in finds it. Refused in any other form rather than changed: a hook
/// cannot change the row it is shown, and the writer should be told what was stored.
final class InvitesHooks extends Extension<Invite> {
  InvitesHooks() : super(invites);

  @override
  Future<void> beforeCreate(Invite object, Jwt? jwt) async {
    final email = SignIn.emailOf(object.email);
    if (object.email != email) {
      throw HttpError.badRequest(
        code: 'refused',
        message: 'an invite is to "$email", trimmed and in lower case, not "${object.email}"',
      );
    }
    if (!email.contains('@')) {
      throw HttpError.badRequest(code: 'refused', message: '"$email" is not an email');
    }
  }
}
