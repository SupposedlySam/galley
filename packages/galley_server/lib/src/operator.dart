import 'sign_in.dart';

/// The operator's settings (docs/DESIGN.md D18, D19), read from the server's environment on
/// every start. The environment is the truth: a deployment states its settings once, in its
/// configuration, and a rebuilt server never forgets one.
///
/// - `GALLEY_URL`: the server's public address, http or https.
/// - `GALLEY_SMTP_HOST`, with `GALLEY_SMTP_PORT` (587), `GALLEY_SMTP_USERNAME`,
///   `GALLEY_SMTP_PASSWORD` and `GALLEY_SMTP_TLS` ("true" for TLS from the first byte, as on
///   465; otherwise STARTTLS): the relay the sign-in codes are mailed through.
///   `GALLEY_MAIL_FROM` is then required, and `GALLEY_MAIL_NAME` names the sender ("Galley").
/// - `GALLEY_OWNERS`: emails, comma-separated, who may sign up uninvited and so make a galley:
///   the root admins, who grant others that while the server runs, with no restart
///   (`ServerGrants`, docs/DESIGN.md D38). No grant revokes them.
/// - `GALLEY_PROXY_HEADER`: the header the proxy in front of the server names the client in,
///   such as Fly's `Fly-Client-IP`. Set only behind a proxy that sets it, since a client
///   reached directly would name any address it liked (docs/HOSTING.md).
/// - `GALLEY_ACCESS_TEAM` and `GALLEY_ACCESS_AUD`, both or neither: the Cloudflare Access
///   application the server sits behind (docs/DESIGN.md D51), by its team domain and audience
///   tag. A reviewer is then signed in as the identity Access proves, and no code is mailed:
///   the relay is the front door's own catcher, on loopback at `GALLEY_ACCESS_MAIL_PORT`
///   (8025), and a `GALLEY_SMTP_*` or `GALLEY_MAIL_*` setting beside them is refused.
///
/// A setting that cannot be read is refused, naming it, and the server does not start: a
/// server that started with its mail half set would refuse every sign-in later, where nobody
/// is looking. The names and refusals are D18's, unchanged by the move to zonai, so an
/// operator's environment file serves either server.
///
/// The environment is passed in, not read here: this library is also compiled for the web
/// (galley_web), where there is no process environment. The server passes its own.
final class OperatorSettings {
  const OperatorSettings._({
    required this.url,
    required this.relay,
    required this.owners,
    required this.proxyHeader,
    required this.access,
  });

  /// The settings [environment] states, or a [FormatException] naming the first it cannot
  /// read.
  factory OperatorSettings.from(Map<String, String> environment) {
    String env(String name) => (environment[name] ?? '').trim();
    final access = CloudflareAccess._from(env);
    return OperatorSettings._(
      url: _url(env('GALLEY_URL')),
      relay: access == null
          ? Relay._from(env, environment['GALLEY_SMTP_PASSWORD'] ?? '')
          : Relay._catcher(env, access),
      owners: _owners(env('GALLEY_OWNERS')),
      proxyHeader: _header(env('GALLEY_PROXY_HEADER')),
      access: access,
    );
  }

  /// The public address, with no trailing slash, or null when it is not stated.
  final String? url;

  /// The mail relay, or null when none is stated. A server without one mails no code, so
  /// nobody can sign in: the front door's health says so (D19), never a silent success.
  /// Behind Cloudflare Access, the front door's own catcher ([CloudflareAccess.mailPort]).
  final Relay? relay;

  /// The Cloudflare Access application the server sits behind, or null when it signs in by
  /// mailed codes alone.
  final CloudflareAccess? access;

  /// Who may sign up uninvited and make a galley, in the one form emails are compared in
  /// ([SignIn.emailOf]).
  final Set<String> owners;

  /// Whether [email], in whatever case or spacing it was typed, is one of [owners]. The one
  /// comparison both checks make: the sign-up an invite is not needed for, and the making of
  /// a galley, which only an owner does (DESIGN D19). Compared here rather than against
  /// [owners] by each caller, so that neither can forget the form [owners] is kept in.
  bool isOwner(String email) => owners.contains(SignIn.emailOf(email));

  /// The header the proxy in front names the client in, or null when there is no proxy to
  /// trust. Who each request is from is read from it alone, for the sign-in rate limit: with
  /// no header behind a proxy, every reviewer is the proxy, and one guesser locks them all out.
  final String? proxyHeader;

  /// A header name is an RFC 9110 token (5.1, 5.6.2). Refused otherwise: a name with a space
  /// or a colon in it matches no header, and the rate limit would silently fall back to the
  /// proxy's own address.
  static String? _header(String name) {
    if (name.isEmpty) return null;
    if (!RegExp(r"^[!#$%&'*+.^_`|~0-9A-Za-z-]+$").hasMatch(name)) {
      throw FormatException('galley: GALLEY_PROXY_HEADER is not a header name: $name');
    }
    return name;
  }

  static String? _url(String url) {
    if (url.isEmpty) return null;
    if (!RegExp(r'^https?://[^\s/]+').hasMatch(url)) {
      throw FormatException('galley: GALLEY_URL is not an http(s) address: $url');
    }
    return url.replaceFirst(RegExp(r'/+$'), '');
  }

  static Set<String> _owners(String listed) => {
    if (listed.isNotEmpty)
      for (final entry in listed.split(','))
        if (_isEmail(SignIn.emailOf(entry)))
          SignIn.emailOf(entry)
        else
          throw FormatException(
            'galley: GALLEY_OWNERS has something that is not an email: "${entry.trim()}"',
          ),
  };
}

/// The SMTP relay the sign-in codes are mailed through.
final class Relay {
  const Relay._({
    required this.host,
    required this.port,
    required this.tls,
    required this.username,
    required this.password,
    required this.from,
    required this.name,
  });

  /// The front door's own catcher, which [access] makes the relay: zonai mails it each code,
  /// and the door alone reads them (docs/DESIGN.md D51). Refused beside a relay of the
  /// operator's: a code mailed out of the server would be a way in that Access never saw.
  static Relay _catcher(String Function(String) env, CloudflareAccess access) {
    final stated = ['GALLEY_SMTP_HOST', ..._settings].where((n) => env(n).isNotEmpty);
    if (stated.isNotEmpty) {
      throw FormatException(
        'galley: ${stated.join(', ')} set with GALLEY_ACCESS_TEAM: behind Cloudflare Access no '
        'code is mailed, so unset them',
      );
    }
    return Relay._(
      host: '127.0.0.1',
      port: access.mailPort,
      tls: false,
      username: '',
      password: '',
      // `.invalid` is reserved (RFC 2606): nothing is ever mailed from it, or to it.
      from: 'galley@galley.invalid',
      name: 'Galley',
    );
  }

  static const _settings = [
    'GALLEY_SMTP_PORT',
    'GALLEY_SMTP_USERNAME',
    'GALLEY_SMTP_PASSWORD',
    'GALLEY_SMTP_TLS',
    'GALLEY_MAIL_FROM',
    'GALLEY_MAIL_NAME',
  ];

  /// The relay [env] names, or null when it names none. [password] is the password as it is
  /// set: a password is not trimmed, since a space may be part of it.
  static Relay? _from(String Function(String) env, String password) {
    final host = env('GALLEY_SMTP_HOST');
    if (host.isEmpty) {
      final orphans = _settings.where((n) => env(n).isNotEmpty);
      if (orphans.isEmpty) return null;
      throw FormatException('galley: ${orphans.join(', ')} set without GALLEY_SMTP_HOST');
    }
    final portText = env('GALLEY_SMTP_PORT').isEmpty ? '587' : env('GALLEY_SMTP_PORT');
    final port = RegExp(r'^[0-9]+$').hasMatch(portText) ? int.parse(portText) : 0;
    if (port < 1 || port > 65535) {
      throw FormatException('galley: GALLEY_SMTP_PORT is not a port: $portText');
    }
    final tls = switch (env('GALLEY_SMTP_TLS')) {
      '' || 'false' => false,
      'true' => true,
      final other => throw FormatException(
        'galley: GALLEY_SMTP_TLS is "true" or "false", not $other',
      ),
    };
    final from = env('GALLEY_MAIL_FROM');
    if (!_isEmail(from)) {
      throw FormatException('galley: GALLEY_SMTP_HOST needs GALLEY_MAIL_FROM, an address: "$from"');
    }
    final username = env('GALLEY_SMTP_USERNAME');
    if (username.isEmpty != password.isEmpty) {
      throw const FormatException(
        'galley: GALLEY_SMTP_USERNAME and GALLEY_SMTP_PASSWORD are set together',
      );
    }
    final name = env('GALLEY_MAIL_NAME');
    return Relay._(
      host: host,
      port: port,
      tls: tls,
      username: username,
      password: password,
      from: from,
      name: name.isEmpty ? 'Galley' : name,
    );
  }

  /// The relay's host name or address.
  final String host;

  /// Its port.
  final int port;

  /// Whether it is TLS from the first byte; otherwise the connection is upgraded by STARTTLS.
  final bool tls;

  /// The user the relay is logged in to as, or '' for a relay that takes mail without a login.
  final String username;

  /// That user's password, or ''.
  final String password;

  /// The sender's address.
  final String from;

  /// The sender's name.
  final String name;

  /// Whether the relay is on this machine, the one relay mail may reach unencrypted: a local
  /// catcher speaks plain SMTP, and nothing crosses a network to reach it. The same test as
  /// zonai's own (zonai_schema 0.10.0, `AppConfig._isLoopback`), so the two never disagree on
  /// which relay may go without a login.
  bool get local =>
      host == 'localhost' || host == '::1' || host == '[::1]' || host.startsWith('127.');
}

/// The Cloudflare Access application a server sits behind (docs/DESIGN.md D51): whose tokens
/// the front door takes, and where it finds the keys they are signed with.
final class CloudflareAccess {
  const CloudflareAccess._({required this.issuer, required this.audience, required this.mailPort});

  static CloudflareAccess? _from(String Function(String) env) {
    final (team, audience) = (env('GALLEY_ACCESS_TEAM'), env('GALLEY_ACCESS_AUD'));
    final portText = env('GALLEY_ACCESS_MAIL_PORT');
    if (team.isEmpty && audience.isEmpty) {
      if (portText.isEmpty) return null;
      throw const FormatException(
        'galley: GALLEY_ACCESS_MAIL_PORT set without GALLEY_ACCESS_TEAM and GALLEY_ACCESS_AUD',
      );
    }
    if (team.isEmpty || audience.isEmpty) {
      throw const FormatException(
        'galley: GALLEY_ACCESS_TEAM and GALLEY_ACCESS_AUD are set together',
      );
    }
    final port = portText.isEmpty
        ? 8025
        : RegExp(r'^[0-9]+$').hasMatch(portText)
        ? int.parse(portText)
        : 0;
    if (port < 1 || port > 65535) {
      throw FormatException('galley: GALLEY_ACCESS_MAIL_PORT is not a port: $portText');
    }
    return CloudflareAccess._(issuer: _issuer(team), audience: audience, mailPort: port);
  }

  /// The team domain as the issuer Access names in its tokens: `https://<team domain>`.
  ///
  /// A bare host name, as Cloudflare's dashboard shows it (`<team>.cloudflareaccess.com`), is
  /// taken as https. An address with a scheme is taken as it is, so a test can stand a
  /// certificate server of its own on loopback in Access's place; only its origin counts.
  static String _issuer(String team) {
    final uri = Uri.tryParse(team.contains('://') ? team : 'https://$team');
    final ok =
        uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        (uri.path.isEmpty || uri.path == '/') &&
        !uri.hasQuery &&
        !uri.hasFragment;
    if (!ok) {
      throw FormatException('galley: GALLEY_ACCESS_TEAM is not a team domain: $team');
    }
    return uri.origin;
  }

  /// Who signs the tokens, as their `iss` says it: the team domain's origin.
  final String issuer;

  /// The application's audience tag, which a token's `aud` must hold.
  final String audience;

  /// The loopback port the front door takes zonai's mail on.
  final int mailPort;

  /// Where the keys the tokens are signed with are published.
  Uri get certs => Uri.parse('$issuer/cdn-cgi/access/certs');
}

bool _isEmail(String text) => RegExp(r'^[^\s@]+@[^\s@]+$').hasMatch(text);
