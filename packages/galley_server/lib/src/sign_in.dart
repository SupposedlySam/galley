import 'package:galley_core/galley_core.dart';

import 'store.dart';

/// Who is signed in to a Galley server: their user id, their email, and the token every
/// request they make carries.
final class Session {
  /// [userId], signed in as [email] with [token].
  const Session({required this.userId, required this.email, required this.token});

  /// Reads the form [toJson] writes.
  factory Session.fromJson(Object? json, String context) {
    final r = JsonReader(json, context);
    return Session(userId: r.string('user'), email: r.string('email'), token: r.string('token'));
  }

  /// The user's record id.
  final String userId;

  /// The email they signed in with, lower-cased as the server keeps it.
  final String email;

  /// What their requests carry as `Authorization`. A secret: kept where only its owner can
  /// read it, never in `.galley/` (D15).
  final String token;

  /// The form [Session.fromJson] reads.
  JsonMap toJson() => {'user': userId, 'email': email, 'token': token};

  @override
  bool operator ==(Object other) =>
      other is Session && other.userId == userId && other.email == email && other.token == token;

  @override
  int get hashCode => Object.hash(userId, email, token);

  /// Who it is, and not the token, which a log or a failed test would print.
  @override
  String toString() => 'Session($userId, $email)';
}

/// Signing in to a Galley server by the code it mails (docs/DESIGN.md D15): there are no
/// passwords and no sign-up. An invite made the user.
///
/// What the user typed is put in the form the server compares here, once, so the CLI and the
/// canvas cannot disagree about it; the exchange itself is [auth]'s.
final class SignIn {
  /// Signing in through [auth].
  const SignIn(this.auth);

  /// The server's sign-in.
  final GalleyAuth auth;

  /// Why the server declines to sign up an email nobody invited: the reason its hook gives
  /// zonai, and the one answer to a request for a code that its client reads as sent.
  static const declined = 'this email is not invited to a galley';

  /// What a server says of a session it no longer takes, at the end of a refusal of the
  /// environment kind: one that ran out, or that a renewal replaced. Only signing in again,
  /// or taking up the session that replaced it, fixes it.
  ///
  /// Said here, where sessions are, so every store refuses one alike (zonai's 401,
  /// `ZonaiRefusals.ofStatus`, and the store in memory) and every client reads it alike
  /// ([isRanOut]): the CLI to say what to run, a front door to answer 401 again.
  static const ranOut = 'the server no longer takes this session: sign in again';

  /// Whether [refused] is a server no longer taking the session, as [ranOut] says.
  static bool isRanOut(Refused refused) =>
      refused.kind == RefusalKind.environment && refused.message.endsWith(': $ranOut');

  /// How old a session may be before a client renews it as it next uses it.
  ///
  /// A session's token is good for a day from when it was issued (zonai's `jwtExpiresIn`, 24
  /// hours unless the server says otherwise), and a token that has run out cannot be renewed.
  /// A client that renews once an hour keeps a session alive for as long as it is used at
  /// least once a day, and costs the server one request an hour per user. Rejected: renewing
  /// on every command, which replaces the token under every other command running at the
  /// time (zonai revokes the old one); and renewing when the token is near its end, which
  /// needs its lifetime, and the server's sign-in does not say it.
  static const renewAfter = Duration(hours: 1);

  /// [email] as the server keeps it: trimmed and lower-cased.
  static String emailOf(String email) => email.trim().toLowerCase();

  /// Asks the server to mail a code to [email].
  ///
  /// The server answers the same for an email it has no user for, so nobody learns from it
  /// who is invited; that user just never receives a code.
  Future<void> requestCode(String email) => auth.sendCode(emailOf(email));

  /// Signs [email] in with the [code] that was mailed to it.
  Future<Session> withCode(String email, String code) => auth.signIn(emailOf(email), code.trim());

  /// [session] with a new token, which is good for as long as a new sign-in's would be.
  /// Refused once the old one has run out, since the token is the only thing renewed (there
  /// is no separate refresh token): then the user signs in again.
  Future<Session> refresh(Session session) => auth.refresh(session);
}
