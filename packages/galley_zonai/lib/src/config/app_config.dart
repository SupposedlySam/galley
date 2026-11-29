import 'dart:io';

import 'package:galley_server/galley_server.dart' show OperatorSettings;
import 'package:zonai_schema/zonai_schema.dart';

/// Galley's zonai configuration, read from the server's environment each time zonai starts:
/// zonai runs this `main` in its config worker on every start, not at compile time
/// (zonai 0.16.1, `config_generator.dart`), so nothing here is baked into a binary.
///
/// - The operator's settings are D18's names, read by [OperatorSettings], which refuses one it
///   cannot read; this start then stops, naming it.
/// - The secrets are zonai's own, from the environment: `JWT_SECRET` and `PASSWORD_SECRET`
///   replace the empty values here (`AppConfig.withSecretsFromEnvironment`), and zonai refuses
///   to start without them, or with a weak or placeholder one (`AppConfig.validate`). Rejected:
///   a compile-time `String.fromEnvironment`, zonai's template, which writes the secret into
///   the worker binary in plain text.
/// - The client's address is the rightmost `X-Forwarded-For` entry, which the front door sets
///   to the address it trusts and nothing else (D19). zonai is reached only through it, on
///   loopback, so without this every client would be the front door and share one limit.
AppConfig main() {
  final operator = OperatorSettings.from(Platform.environment);
  return AppConfig(
    appName: 'Galley',
    passwordSecret: '',
    jwtSecret: '',
    baseUrl: operator.url ?? 'http://localhost:8090',
    email: switch (operator.relay) {
      null => null,
      final relay => EmailConfig(
        host: relay.host,
        port: relay.port,
        username: relay.username,
        password: relay.password,
        from: EmailAddress(address: relay.from, name: relay.name),
        ssl: relay.tls,
        // Plain SMTP only to a catcher on this machine: a real relay offers STARTTLS, and a
        // relay that stopped offering it must not be handed the password in the clear.
        allowInsecure: relay.local,
      ),
    },
    trustedProxy: const TrustedProxyConfig(headers: ['X-Forwarded-For']),
  );
}
