import 'dart:async';
import 'dart:convert';

import 'package:galley_server/galley_server.dart' show SignIn;
import 'package:galley_server/mail_sink.dart';
import 'package:http/http.dart' as http;
import 'package:zonai_client/zonai_client.dart' show AuthBody, VerifyAuthBody;

import 'access_gate.dart';
import 'exchange.dart';

/// `POST /access`: signing in as the person Cloudflare Access proved a request is from
/// (docs/DESIGN.md D51), by zonai's own code flow, kept inside the server.
///
/// The door asks zonai for a code for the verified email, as a reviewer typing it would, and
/// zonai mails it to the relay, which in Access mode is this door's catcher ([mail]) on
/// loopback. The door takes the code from it and confirms it, and the session zonai answers is
/// the answer. So zonai's sign-up hook still decides who may sign in (an invite, or
/// `GALLEY_OWNERS`), and no superuser token and no new way into zonai is made.
///
/// - **Who asks is counted as themselves.** The request for a code carries the client's address
///   as `X-Forwarded-For`, as [ZonaiDoor] sends every request, so zonai's per-address limit on
///   codes counts each reviewer, and one busy reviewer locks out nobody else.
/// - **One sign-in per email at a time.** A second waits for the first, so the code each takes
///   is the one its own request made.
/// - **An email nobody invited is told so**, 403, unlike a code asked for by email
///   ([ZonaiDoor]), which is answered as sent whoever is asked about. There the asker could be
///   anyone, asking about anyone; here Access proved who is asking, and they learn only about
///   themselves.
/// - **A service token signs in as nobody**, 403: it names no person, and a session is one.
final class AccessSignIn {
  /// Signing in through zonai at [zonai], reached through [client], taking codes from [mail].
  AccessSignIn(
    this._client,
    this._zonai,
    this.mail, {
    this.within = const Duration(seconds: 15),
    this.timeout = const Duration(seconds: 30),
  });

  final http.Client _client;
  final Uri _zonai;

  /// The catcher zonai mails the codes to.
  final MailSink mail;

  /// How long a code is waited for, once zonai said it was sent.
  final Duration within;

  /// How long zonai is waited for.
  final Duration timeout;

  final _signingIn = <String, Completer<void>>{};

  /// What `POST /access` from [who], at [client], is answered.
  Future<Answer> answer(AccessIdentity who, String client) async {
    final email = who.email;
    if (email == null) {
      return Answer.refusal(
        403,
        'access_no_person',
        'A Cloudflare Access service token names no person, so it cannot sign in: sign in as '
            'one through Access, and give the session it makes.',
      );
    }
    // Waits behind any sign-in of the same email, then holds the place until done.
    for (var earlier = _signingIn[email]; earlier != null; earlier = _signingIn[email]) {
      await earlier.future;
    }
    final done = _signingIn[email] = Completer<void>();
    try {
      return await _signIn(email, client);
    } finally {
      _signingIn.remove(email);
      done.complete();
    }
  }

  Future<Answer> _signIn(String email, String client) async {
    // Listened to before the code is asked for, so a mail that arrives at once is not missed.
    final code = Completer<String>();
    final listening = mail.arrived.listen((m) {
      if (SignIn.emailOf(m.to) != email || code.isCompleted) return;
      try {
        code.complete(m.code);
      } on StateError catch (e) {
        code.completeError(e);
      }
    });
    try {
      final asked = await _post('/auth', AuthBody.sendOtp(table: 'users', email: email), client);
      if (asked == null) return _unreachable;
      if (asked.statusCode == 403 && _declined(asked.body)) {
        return Answer.refusal(
          403,
          'not_invited',
          '$email is not invited to a galley on this server: ask a galley\'s owner to invite it.',
        );
      }
      if (asked.statusCode != 200) return _passed(asked);
      final String taken;
      try {
        taken = await code.future.timeout(within);
      } on TimeoutException {
        return Answer.refusal(
          502,
          'access_no_code',
          'the server made no sign-in code for $email in ${within.inSeconds} seconds',
        );
      } on StateError {
        return Answer.refusal(502, 'access_no_code', 'the server\'s sign-in mail held no code');
      }
      final confirmed = await _post(
        '/auth/confirm',
        VerifyAuthBody.verifyOtp(email: email, code: taken),
        client,
      );
      if (confirmed == null) return _unreachable;
      return confirmed.statusCode == 200 ? _session(confirmed, email) : _passed(confirmed);
    } finally {
      await listening.cancel();
    }
  }

  /// zonai's answer to [body] at [path], or null when it did not answer in time.
  Future<http.Response?> _post(String path, Object body, String client) async {
    try {
      return await _client
          .post(
            _zonai.replace(path: path),
            headers: {'content-type': 'application/json', 'x-forwarded-for': client},
            body: jsonEncode(body),
          )
          .timeout(timeout);
    } on TimeoutException {
      return null;
    } on http.ClientException {
      return null;
    }
  }

  static final _unreachable = Answer.refusal(
    502,
    'zonai_unreachable',
    'the server could not be reached',
  );

  static Answer _passed(http.Response r) => Answer.bytes(
    r.statusCode,
    r.bodyBytes,
    headers: {
      for (final name in ['content-type', 'retry-after']) name: ?r.headers[name],
    },
  );

  /// zonai's session, with the [email] it is for: the client keeps a session by its email,
  /// and here the client never typed one. Said by the door, which Access told, rather than
  /// read from zonai's user record, whose fields are zonai's to change.
  static Answer _session(http.Response r, String email) {
    try {
      return switch (jsonDecode(r.body)) {
        {'data': {'accessToken': final String token, 'user': {'id': final String id}}} =>
          Answer.json(200, {
            'data': {
              'accessToken': token,
              'user': {'id': id, 'email': email},
            },
          }),
        _ => _malformed,
      };
    } on FormatException {
      return _malformed;
    }
  }

  static final _malformed = Answer.refusal(
    502,
    'access_no_session',
    'the server signed in, but did not answer a session',
  );

  static bool _declined(String body) {
    try {
      return switch (jsonDecode(body)) {
        {'error': SignIn.declined} => true,
        _ => false,
      };
    } on FormatException {
      return false;
    }
  }
}
