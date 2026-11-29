import 'package:galley_front/galley_front.dart';
import 'package:test/test.dart';

const _required = {
  'GALLEY_ZONAI': 'http://127.0.0.1:8090',
  'GALLEY_DATA': '/data',
  'GALLEY_CANVAS': '/app/web',
  'GALLEY_URL': 'https://galley.example.test/',
};

void main() {
  test('what is required, read', () {
    final settings = FrontSettings.from(_required);
    expect(
      (
        settings.host,
        settings.port,
        settings.zonai,
        settings.data,
        settings.canvas,
        settings.origin,
      ),
      (
        '0.0.0.0',
        8080,
        Uri.parse('http://127.0.0.1:8090'),
        '/data',
        '/app/web',
        'https://galley.example.test',
      ),
    );
    expect(settings.operator.url, 'https://galley.example.test');
  });

  test('the origin is GALLEY_URL\'s scheme, host and port, and nothing of its path', () {
    final settings = FrontSettings.from({..._required, 'GALLEY_URL': 'http://localhost:9000/x/'});
    expect(settings.origin, 'http://localhost:9000');
  });

  test('each required setting, missing or blank, is refused by its name', () {
    for (final name in _required.keys) {
      for (final missing in [
        {..._required}..remove(name),
        {..._required, name: '  '},
      ]) {
        expect(
          () => FrontSettings.from(missing),
          throwsA(isA<FormatException>().having((e) => e.message, 'message', contains(name))),
          reason: name,
        );
      }
    }
  });

  group('GALLEY_HTTP', () {
    (String, int) listen(String address) {
      final s = FrontSettings.from({..._required, 'GALLEY_HTTP': address});
      return (s.host, s.port);
    }

    test('is host:port, an IPv6 host bracketed', () {
      expect(listen('127.0.0.1:9000'), ('127.0.0.1', 9000));
      expect(listen(' localhost:1 '), ('localhost', 1));
      expect(listen('[::]:65535'), ('::', 65535));
    });

    test('anything else is refused, by its name', () {
      for (final bad in ['8080', ':8080', 'localhost:', 'localhost:0', 'localhost:65536', 'h:8x']) {
        expect(
          () => listen(bad),
          throwsA(
            isA<FormatException>().having((e) => e.message, 'message', contains('GALLEY_HTTP')),
          ),
          reason: bad,
        );
      }
    });
  });

  test('GALLEY_ZONAI is an http(s) address with a host', () {
    expect(
      FrontSettings.from({..._required, 'GALLEY_ZONAI': 'https://zonai.internal'}).zonai.host,
      'zonai.internal',
    );
    for (final bad in ['127.0.0.1:8090', 'ftp://h', 'http://', 'http:///x', '::']) {
      expect(
        () => FrontSettings.from({..._required, 'GALLEY_ZONAI': bad}),
        throwsA(
          isA<FormatException>().having((e) => e.message, 'message', contains('GALLEY_ZONAI')),
        ),
        reason: bad,
      );
    }
  });

  test('an operator setting that does not read is refused as the operator\'s', () {
    expect(
      () => FrontSettings.from({..._required, 'GALLEY_SMTP_PORT': '25'}),
      throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('SMTP_HOST'))),
    );
  });
}
