import 'dart:convert';

import 'package:galley_core/galley_core.dart';
import 'package:http/http.dart' as http;
import 'package:zonai_client/gen/interfaces.dart' show AuthDataSource;
import 'package:zonai_client/zonai_client.dart';

import '../sign_in.dart';
import '../store.dart';
import 'zonai_refusals.dart';

/// Signing in to a Galley server built on zonai, by the code it mails (zonai's one-time
/// passcode on the `users` table), or through Cloudflare Access at the front door.
final class ZonaiAuth implements GalleyAuth {
  /// Signing in through [auth], and through Access by posting to the front door at [root]
  /// with [http].
  const ZonaiAuth(this._auth, this._http, this._root);

  final AuthDataSource _auth;
  final http.Client _http;
  final Uri _root;

  /// zonai declines the sign-up of an email nobody invited with a 403 and Galley's reason
  /// ([SignIn.declined]), and mails an invited one its code. The front door answers both alike
  /// (docs/DESIGN.md D19), and so does this: the user is told a code was sent, and an
  /// uninvited one never receives it. Only Galley's own decline is read so; any other 403 is
  /// refused as itself.
  @override
  Future<void> sendCode(String email) => ZonaiRefusals.call('mailing a code to $email', () async {
    try {
      await _auth.authenticate(
        body: AuthBody.sendOtp(table: 'users', email: email),
      );
    } on ServerException catch (e) {
      if (e.statusCode != 403 || ZonaiRefusals.stringError(e) != SignIn.declined) rethrow;
    }
  });

  /// A code that is wrong, or has run out, is answered 401, which here is the code's fault and
  /// not the session's: there is no session yet.
  @override
  Future<Session> signIn(String email, String code) async {
    final answer = await ZonaiRefusals.call('signing in as $email', () async {
      try {
        return await _auth.confirm(
          body: VerifyAuthBody.verifyOtp(email: email, code: code),
        );
      } on ServerException catch (e) {
        if (e.statusCode == 401) {
          throw const Refused.invalid('the code is not right, or has run out: ask for another');
        }
        rethrow;
      }
    });
    return switch (answer) {
      {'accessToken': final String token, 'user': {'id': final String id}} => Session(
        userId: id,
        email: email,
        token: token,
      ),
      _ => throw Refused.environment('signing in as $email: the server answered $answer'),
    };
  }

  /// `POST /access` at the front door, which is not zonai's and so not [_auth]'s. 404 is a
  /// door that does not sign in through Access (it answers so whenever Access is off), and
  /// any other refusal is the door's, read as zonai's are.
  @override
  Future<Session?> throughAccess() async {
    const what = 'signing in through Cloudflare Access';
    final response = await ZonaiRefusals.call(
      what,
      () => _http.post(_root.replace(path: '${_root.path}/access')),
    );
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw ZonaiRefusals.of(
        ServerException.fromBody(
          message: response.reasonPhrase ?? '${response.statusCode}',
          statusCode: response.statusCode,
          body: response.body,
        ),
        what,
      );
    }
    final Object? answer;
    try {
      answer = jsonDecode(response.body);
    } on FormatException {
      throw const Refused.environment('$what: the server did not answer as a Galley server');
    }
    return switch (answer) {
      {
        'data': {
          'accessToken': final String token,
          'user': {'id': final String id, 'email': final String email},
        },
      } =>
        Session(userId: id, email: email, token: token),
      _ => throw Refused.environment('$what: the server answered $answer'),
    };
  }

  /// The old token is revoked as the new one is made (zonai's `/auth/refresh`), so [session]
  /// must not be used again.
  @override
  Future<Session> refresh(Session session) async {
    final answer = await ZonaiRefusals.call(
      'renewing the session',
      () => _auth.refreshToken(authorization: 'Bearer ${session.token}'),
    );
    return switch (answer) {
      {'accessToken': final String token} => Session(
        userId: session.userId,
        email: session.email,
        token: token,
      ),
      _ => throw Refused.environment('renewing the session: the server answered $answer'),
    };
  }
}
