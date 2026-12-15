import 'package:galley_server/galley_server.dart';
import 'package:test/test.dart';

void main() {
  const relay = {'GALLEY_SMTP_HOST': 'smtp.example.com', 'GALLEY_MAIL_FROM': 'galley@example.com'};

  String? refusal(Map<String, String> environment) {
    try {
      OperatorSettings.from(environment);
      return null;
    } on FormatException catch (e) {
      return e.message;
    }
  }

  group('the operator settings', () {
    test('are every one read, as stated', () {
      final settings = OperatorSettings.from({
        'GALLEY_URL': 'https://galley.example.com//',
        'GALLEY_SMTP_HOST': 'smtp.example.com',
        'GALLEY_SMTP_PORT': '465',
        'GALLEY_SMTP_TLS': 'true',
        'GALLEY_SMTP_USERNAME': ' mailer ',
        'GALLEY_SMTP_PASSWORD': ' a secret ',
        'GALLEY_MAIL_FROM': 'galley@example.com',
        'GALLEY_MAIL_NAME': 'Reviews',
        'GALLEY_OWNERS': ' Owner@Example.com , second@example.com',
        'GALLEY_PROXY_HEADER': ' Fly-Client-IP ',
      });
      final r = settings.relay!;
      expect(
        (settings.url, r.host, r.port, r.tls, r.username, r.password, r.from, r.name, r.local),
        (
          'https://galley.example.com',
          'smtp.example.com',
          465,
          true,
          'mailer',
          ' a secret ',
          'galley@example.com',
          'Reviews',
          false,
        ),
      );
      expect(settings.owners, {'owner@example.com', 'second@example.com'});
      expect(settings.proxyHeader, 'Fly-Client-IP');
    });

    test('know an owner however their email is typed, and nobody else', () {
      final settings = OperatorSettings.from({'GALLEY_OWNERS': 'Owner@Example.com'});
      expect(
        [
          for (final e in ['owner@example.com', ' OWNER@example.COM ']) settings.isOwner(e),
        ],
        [true, true],
      );
      expect(
        [
          for (final e in ['rae@example.com', 'owner@example.co', '']) settings.isOwner(e),
        ],
        [false, false, false],
      );
      expect(OperatorSettings.from(const {}).isOwner('owner@example.com'), isFalse);
    });

    test('are D18\'s defaults where one is left out, and nothing where all are', () {
      final r = OperatorSettings.from(relay).relay!;
      expect((r.port, r.tls, r.username, r.password, r.name), (587, false, '', '', 'Galley'));

      final none = OperatorSettings.from({'GALLEY_SMTP_TLS': '', 'UNRELATED': 'x'});
      expect(
        (none.url, none.relay, none.owners.isEmpty, none.proxyHeader),
        (null, null, true, null),
      );
    });

    test('name a relay on this machine as zonai does, and no other', () {
      bool local(String host) =>
          OperatorSettings.from({...relay, 'GALLEY_SMTP_HOST': host}).relay!.local;
      expect([
        for (final h in ['localhost', '127.0.0.1', '127.0.0.53', '::1', '[::1]']) local(h),
      ], everyElement(isTrue));
      expect([
        for (final h in [
          'smtp.example.com',
          '10.0.0.1',
          '128.0.0.1',
          '1271.example.com',
          'localhost.example',
        ])
          local(h),
      ], everyElement(isFalse));
    });

    test('are refused, naming the setting, when one cannot be read', () {
      expect(
        [
          refusal({'GALLEY_URL': 'galley.example.com'}),
          refusal({'GALLEY_SMTP_PORT': '25', 'GALLEY_MAIL_FROM': 'a@b'}),
          refusal({...relay, 'GALLEY_SMTP_PORT': '0'}),
          refusal({...relay, 'GALLEY_SMTP_PORT': '65536'}),
          refusal({...relay, 'GALLEY_SMTP_PORT': '25a'}),
          refusal({...relay, 'GALLEY_SMTP_TLS': 'yes'}),
          refusal({...relay, 'GALLEY_MAIL_FROM': 'galley'}),
          refusal({...relay, 'GALLEY_SMTP_USERNAME': 'mailer'}),
          refusal({...relay, 'GALLEY_SMTP_PASSWORD': 'secret'}),
          refusal({'GALLEY_OWNERS': 'owner@example.com, not an email'}),
          refusal({'GALLEY_OWNERS': 'owner@example.com,,'}),
          refusal({'GALLEY_PROXY_HEADER': 'Fly Client IP'}),
          refusal({'GALLEY_PROXY_HEADER': 'Fly-Client-IP:'}),
        ],
        [
          'galley: GALLEY_URL is not an http(s) address: galley.example.com',
          'galley: GALLEY_SMTP_PORT, GALLEY_MAIL_FROM set without GALLEY_SMTP_HOST',
          'galley: GALLEY_SMTP_PORT is not a port: 0',
          'galley: GALLEY_SMTP_PORT is not a port: 65536',
          'galley: GALLEY_SMTP_PORT is not a port: 25a',
          'galley: GALLEY_SMTP_TLS is "true" or "false", not yes',
          'galley: GALLEY_SMTP_HOST needs GALLEY_MAIL_FROM, an address: "galley"',
          'galley: GALLEY_SMTP_USERNAME and GALLEY_SMTP_PASSWORD are set together',
          'galley: GALLEY_SMTP_USERNAME and GALLEY_SMTP_PASSWORD are set together',
          'galley: GALLEY_OWNERS has something that is not an email: "not an email"',
          'galley: GALLEY_OWNERS has something that is not an email: ""',
          'galley: GALLEY_PROXY_HEADER is not a header name: Fly Client IP',
          'galley: GALLEY_PROXY_HEADER is not a header name: Fly-Client-IP:',
        ],
      );
    });
  });

  group('behind Cloudflare Access', () {
    const access = {'GALLEY_ACCESS_TEAM': 'team.cloudflareaccess.com', 'GALLEY_ACCESS_AUD': 'aud1'};

    test('the application is read, and the relay is the door\'s own catcher', () {
      final settings = OperatorSettings.from({...access, 'GALLEY_ACCESS_MAIL_PORT': '9025'});
      final a = settings.access!;
      expect(
        (a.issuer, a.audience, a.mailPort, '${a.certs}'),
        (
          'https://team.cloudflareaccess.com',
          'aud1',
          9025,
          'https://team.cloudflareaccess.com/cdn-cgi/access/certs',
        ),
      );
      final r = settings.relay!;
      expect(
        (r.host, r.port, r.tls, r.username, r.password, r.from, r.local),
        ('127.0.0.1', 9025, false, '', '', 'galley@galley.invalid', true),
      );
      expect(OperatorSettings.from(access).access!.mailPort, 8025);
    });

    test('a team given as an address is taken by its origin, so a test can stand in', () {
      CloudflareAccess of(String team) =>
          OperatorSettings.from({...access, 'GALLEY_ACCESS_TEAM': team}).access!;
      expect(
        [
          for (final t in ['http://127.0.0.1:4100', 'https://team.example/', ' team.example:8443 '])
            of(t).issuer,
        ],
        ['http://127.0.0.1:4100', 'https://team.example', 'https://team.example:8443'],
      );
    });

    test('with neither set, nothing about mail changes', () {
      final none = OperatorSettings.from({...relay});
      expect((none.access, none.relay!.host), (null, 'smtp.example.com'));
    });

    test('a setting that does not read, or a relay beside it, is refused, naming it', () {
      expect(
        [
          refusal({'GALLEY_ACCESS_TEAM': 'team.cloudflareaccess.com'}),
          refusal({'GALLEY_ACCESS_AUD': 'aud1'}),
          refusal({'GALLEY_ACCESS_MAIL_PORT': '9025'}),
          refusal({...access, 'GALLEY_ACCESS_MAIL_PORT': '0'}),
          refusal({...access, 'GALLEY_ACCESS_MAIL_PORT': 'x'}),
          refusal({...access, 'GALLEY_ACCESS_MAIL_PORT': '65536'}),
          refusal({...access, 'GALLEY_ACCESS_TEAM': 'ftp://team.example'}),
          refusal({...access, 'GALLEY_ACCESS_TEAM': 'https://team.example/certs'}),
          refusal({...access, 'GALLEY_ACCESS_TEAM': 'https://u@team.example'}),
          refusal({...access, ...relay}),
          refusal({...access, 'GALLEY_MAIL_NAME': 'Reviews'}),
        ],
        [
          'galley: GALLEY_ACCESS_TEAM and GALLEY_ACCESS_AUD are set together',
          'galley: GALLEY_ACCESS_TEAM and GALLEY_ACCESS_AUD are set together',
          'galley: GALLEY_ACCESS_MAIL_PORT set without GALLEY_ACCESS_TEAM and GALLEY_ACCESS_AUD',
          'galley: GALLEY_ACCESS_MAIL_PORT is not a port: 0',
          'galley: GALLEY_ACCESS_MAIL_PORT is not a port: x',
          'galley: GALLEY_ACCESS_MAIL_PORT is not a port: 65536',
          'galley: GALLEY_ACCESS_TEAM is not a team domain: ftp://team.example',
          'galley: GALLEY_ACCESS_TEAM is not a team domain: https://team.example/certs',
          'galley: GALLEY_ACCESS_TEAM is not a team domain: https://u@team.example',
          'galley: GALLEY_SMTP_HOST, GALLEY_MAIL_FROM set with GALLEY_ACCESS_TEAM: behind '
              'Cloudflare Access no code is mailed, so unset them',
          'galley: GALLEY_MAIL_NAME set with GALLEY_ACCESS_TEAM: behind Cloudflare Access no '
              'code is mailed, so unset them',
        ],
      );
    });
  });
}
