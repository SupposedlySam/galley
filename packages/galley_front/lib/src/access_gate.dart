import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:galley_server/galley_server.dart' show CloudflareAccess, SignIn;
import 'package:http/http.dart' as http;

import 'exchange.dart';

/// Who Cloudflare Access says a request is from, read from a token the [AccessGate] verified.
final class AccessIdentity {
  /// A person, by [email]; or a service token, which names nobody, when it is null.
  const AccessIdentity(this.email);

  /// The email Access proved, in the form the server keeps ([SignIn.emailOf]), or null for a
  /// service token.
  final String? email;
}

/// A request the [AccessGate] did not let through, and what it is answered.
final class AccessRefused implements Exception {
  AccessRefused._(int status, String code, String message)
    : answer = Answer.refusal(status, code, message),
      reason = message;

  /// The answer.
  final Answer answer;

  /// Why, for a test or a log.
  final String reason;

  @override
  String toString() => 'AccessRefused($reason)';
}

/// The front door's check that a request came through the Cloudflare Access application the
/// server sits behind (docs/DESIGN.md D51): its token, `Cf-Access-Jwt-Assertion`, verified.
///
/// Every request is checked, not only a sign-in. The origin may be reachable some other way
/// than through Access (a tunnel's address, a forgotten DNS record), and Cloudflare tells an
/// application's origin to verify the token for that reason. Who a request is from is read from
/// the verified token alone: `Cf-Access-Authenticated-User-Email`, the header Access also sets,
/// is a header, which anyone reaching the origin directly can write.
///
/// The token is a JWT, signed RS256 by one of the keys the team publishes at
/// `<team domain>/cdn-cgi/access/certs`, by `kid`. A token is taken when:
/// - its header names `RS256` and a `kid` the team publishes. A key is fetched again when a
///   token names one not seen, since Access rotates them, but at most once per [refetchAfter],
///   so a stream of made-up `kid`s does not become a stream of requests to Cloudflare;
/// - its signature verifies (RSASSA-PKCS1-v1_5 with SHA-256, RFC 8017 8.2.2): the whole
///   encoded block is made from the digest and compared, not parsed out of the signature,
///   which is where verifiers have been fooled (a forged signature with garbage left in the
///   unparsed part of the block);
/// - its `aud` holds the application's audience, its `iss` is the team, and it has not run
///   out (`exp`), nor is it yet to start (`nbf`), allowing [leeway] for clocks that differ.
///
/// Rejected: a JWT library. The one check needed is a few lines on `BigInt` and `crypto`'s
/// SHA-256, each line tested against a refusal of its own; a library would bring every other
/// algorithm too, and `alg` is the field a forger picks.
final class AccessGate {
  /// The gate of [access], fetching its keys through [client].
  AccessGate(
    this.access,
    this._client, {
    DateTime Function()? now,
    this.refetchAfter = const Duration(seconds: 30),
    this.leeway = const Duration(seconds: 30),
  }) : _now = now ?? DateTime.now;

  /// The application.
  final CloudflareAccess access;

  final http.Client _client;
  final DateTime Function() _now;

  /// How long after a fetch of the keys another may be made.
  final Duration refetchAfter;

  /// How far the token's times may be from this machine's.
  final Duration leeway;

  /// The header Access sends the token in.
  static const header = 'cf-access-jwt-assertion';

  /// The smallest key taken. Cloudflare's are 2048 bits.
  static const smallestKey = 2048;

  Map<String, _RsaKey> _keys = const {};
  DateTime? _fetched;
  Future<void>? _fetching;

  /// Who [headers] (by lower-case name) say the request is from, or an [AccessRefused].
  Future<AccessIdentity> check(Map<String, String> headers) async {
    final token = headers[header]?.trim() ?? '';
    if (token.isEmpty) {
      throw _refused('it carries no Cloudflare Access token: reach it through Access');
    }
    final parts = token.split('.');
    if (parts.length != 3) throw _refused('its Cloudflare Access token is not a JWT');
    final Object? head, claims;
    final List<int> signature;
    try {
      head = jsonDecode(utf8.decode(_base64Url(parts[0])));
      claims = jsonDecode(utf8.decode(_base64Url(parts[1])));
      signature = _base64Url(parts[2]);
    } on FormatException {
      throw _refused('its Cloudflare Access token is not a JWT');
    }
    final kid = switch (head) {
      {'alg': 'RS256', 'kid': final String kid} => kid,
      {'alg': 'RS256'} => throw _refused('its Cloudflare Access token names no key'),
      _ => throw _refused('its Cloudflare Access token is not signed RS256'),
    };
    final key = await _key(kid);
    if (key == null) {
      throw _refused('its Cloudflare Access token is signed by a key the team does not publish');
    }
    if (!key.verifies(ascii.encode('${parts[0]}.${parts[1]}'), signature)) {
      throw _refused('its Cloudflare Access token\'s signature does not verify');
    }
    if (claims is! Map) throw _refused('its Cloudflare Access token is not a JWT');
    final audiences = switch (claims['aud']) {
      final String one => [one],
      final List<Object?> many => many,
      _ => const <Object?>[],
    };
    if (!audiences.contains(access.audience)) {
      throw _refused('its Cloudflare Access token is for another application');
    }
    if (claims['iss'] != access.issuer) {
      throw _refused('its Cloudflare Access token is from another team');
    }
    final now = _now().millisecondsSinceEpoch / 1000;
    final slack = leeway.inSeconds;
    switch (claims['exp']) {
      case final num exp when now <= exp + slack:
        break;
      case num():
        throw _refused('its Cloudflare Access token has run out: sign in to Access again');
      default:
        throw _refused('its Cloudflare Access token says no time it runs out');
    }
    switch (claims['nbf']) {
      case null:
        break;
      case final num nbf when nbf <= now + slack:
        break;
      default:
        throw _refused('its Cloudflare Access token is not good yet');
    }
    return AccessIdentity(switch (claims['email']) {
      final String email when email.trim().isNotEmpty => SignIn.emailOf(email),
      _ => null,
    });
  }

  /// What is wrong with fetching the team's keys, or null when they are fetched: for the door's
  /// status, since a door that cannot fetch them refuses everyone.
  Future<String?> problem() async {
    try {
      await _fetch(force: _keys.isEmpty);
    } on AccessRefused catch (e) {
      return e.reason;
    }
    return _keys.isEmpty ? 'Cloudflare Access publishes no RSA key at ${access.certs}' : null;
  }

  Future<_RsaKey?> _key(String kid) async {
    if (_keys[kid] case final key?) return key;
    await _fetch(force: false);
    return _keys[kid];
  }

  /// Fetches the keys, unless they were fetched less than [refetchAfter] ago and not [force].
  /// One fetch at a time: a request that arrives while one runs waits for it.
  Future<void> _fetch({required bool force}) async {
    if (_fetching case final running?) return running;
    final last = _fetched;
    if (!force && last != null && _now().difference(last) < refetchAfter) return;
    final fetching = _fetching = _fetchKeys();
    try {
      await fetching;
    } finally {
      _fetching = null;
    }
  }

  Future<void> _fetchKeys() async {
    _fetched = _now();
    final http.Response response;
    try {
      response = await _client.get(access.certs).timeout(const Duration(seconds: 10));
    } on Object catch (e) {
      if (e is! TimeoutException && e is! http.ClientException) rethrow;
      throw _unavailable('could not be fetched ($e)');
    }
    if (response.statusCode != 200) throw _unavailable('answered ${response.statusCode}');
    final Object? json;
    try {
      json = jsonDecode(response.body);
    } on FormatException {
      throw _unavailable('are not JSON');
    }
    final keys = <String, _RsaKey>{};
    if (json case {'keys': final List<Object?> listed}) {
      for (final k in listed) {
        if (k case {
          'kty': 'RSA',
          'kid': final String kid,
          'n': final String n,
          'e': final String e,
        }) {
          try {
            final key = _RsaKey(_unsigned(_base64Url(n)), _unsigned(_base64Url(e)));
            if (key.n.bitLength >= smallestKey) keys[kid] = key;
          } on FormatException {
            // A key that does not read is not one to verify with; the others still are.
          }
        }
      }
    }
    // Kept as fetched, even when empty: a key the team stopped publishing is no longer taken.
    _keys = keys;
  }

  AccessRefused _unavailable(String what) => AccessRefused._(
    503,
    'access_unavailable',
    'the Cloudflare Access keys at ${access.certs} $what',
  );

  static AccessRefused _refused(String why) =>
      AccessRefused._(403, 'access_required', 'This server is behind Cloudflare Access, and $why.');
}

/// An RSA public key, as a JWK gives it.
final class _RsaKey {
  _RsaKey(this.n, this.e);

  final BigInt n, e;

  /// DigestInfo for SHA-256 (RFC 8017 9.2, note 1), which the digest follows.
  static const _sha256Info = [
    0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, //
    0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20,
  ];

  /// Whether [signature] is this key's RSASSA-PKCS1-v1_5 SHA-256 signature of [message].
  bool verifies(List<int> message, List<int> signature) {
    final k = (n.bitLength + 7) ~/ 8;
    if (signature.length != k) return false;
    final s = _unsigned(signature);
    if (s >= n) return false;
    final em = _bytes(s.modPow(e, n), k);
    final t = [..._sha256Info, ...sha256.convert(message).bytes];
    if (k < t.length + 11) return false;
    final expected = [0x00, 0x01, for (var i = 0; i < k - t.length - 3; i++) 0xff, 0x00, ...t];
    var differs = 0;
    for (var i = 0; i < k; i++) {
      differs |= em[i] ^ expected[i];
    }
    return differs == 0;
  }

  static List<int> _bytes(BigInt value, int length) {
    final out = List<int>.filled(length, 0);
    var v = value;
    for (var i = length - 1; i >= 0 && v > BigInt.zero; i--) {
      out[i] = (v & _byte).toInt();
      v >>= 8;
    }
    return out;
  }

  static final _byte = BigInt.from(0xff);
}

BigInt _unsigned(List<int> bytes) {
  var v = BigInt.zero;
  for (final b in bytes) {
    v = (v << 8) | BigInt.from(b);
  }
  return v;
}

/// [text], base64url as a JWT writes it: unpadded, though padding is taken.
List<int> _base64Url(String text) => base64Url.decode(base64Url.normalize(text));
