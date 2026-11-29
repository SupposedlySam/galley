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
}
