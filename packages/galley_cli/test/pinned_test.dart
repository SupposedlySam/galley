import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import 'package:galley_cli/galley_cli.dart';
import 'package:test/test.dart';

import 'support/zip.dart';

void main() {
  group('cacheDirectory', () {
    test('is GALLEY_CACHE as given, else galley under the platform user cache', () {
      expect(
        [
          for (final (env, os) in [
            ({'GALLEY_CACHE': '/c', 'HOME': '/h'}, 'macos'),
            ({'GALLEY_CACHE': '', 'HOME': '/h'}, 'macos'),
            ({'HOME': '/h'}, 'linux'),
            ({'XDG_CACHE_HOME': '/x', 'HOME': '/h'}, 'linux'),
            ({'LOCALAPPDATA': r'C:\L', 'HOME': '/h'}, 'windows'),
            (<String, String>{}, 'macos'),
            ({'HOME': '/h'}, 'windows'),
          ])
            cacheDirectory(env, os: os),
        ],
        [
          '/c',
          '/h/Library/Caches/galley',
          '/h/.cache/galley',
          '/x/galley',
          r'C:\L/galley',
          null,
          null,
        ],
      );
    });
  });

  group('httpFetch', () {
    late HttpServer server;
    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        switch (r.uri.path) {
          case '/asset':
            r.response.add(List.filled(2000, 7));
          case '/moved':
            r.response
              ..statusCode = 302
              ..headers.set('location', '/asset');
          default:
            r.response.statusCode = 404;
        }
        await r.response.close();
      });
      addTearDown(() => server.close(force: true));
    });
    Uri at(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');

    test('gets the body, through a redirect as a release asset has', () async {
      expect(await httpFetch(at('/asset')), List.filled(2000, 7));
      expect(await httpFetch(at('/moved')), List.filled(2000, 7));
    });

    test('refuses anything but a 200, and a body past its limit', () async {
      await expectLater(
        httpFetch(at('/gone')),
        throwsA(isA<HttpException>().having((e) => e.message, 'message', 'answered 404')),
      );
      await expectLater(
        httpFetch(at('/asset'), max: 1000),
        throwsA(isA<HttpException>().having((e) => e.message, 'message', 'larger than 1000 bytes')),
      );
    });
  });

  group('ArchiveCache, for a zip', () {
    late Directory root;
    setUp(() {
      root = Directory.systemTemp.createTempSync('galley_archive_cache_');
      addTearDown(() => root.deleteSync(recursive: true));
    });

    test('unpacks it whole, with the program runnable by its owner only', () async {
      final archive = zipOf([
        zfile('program', '#!/bin/sh\necho ran\n', mode: 0x81ff), // 0o100777: kept as 700
        zfile('LICENSE.md', 'MIT', mode: 0x81b6), // 0o100666: not made runnable
      ]);
      final pin = _Pin(archive);
      final got = await ArchiveCache(root.path, fetch: (_) async => archive).unpacked(pin);

      final dir = (got as UnpackedAt).directory;
      expect(dir, '${root.path}/test/thing_1.0_any-${pin.sha256.substring(0, 16)}');
      final ran = await Process.run('$dir/program', const []);
      expect(ran.stdout, 'ran\n');
      expect(File('$dir/program').statSync().modeString(), 'rwx------');
      expect(File('$dir/LICENSE.md').statSync().mode & 0x49, 0, reason: 'nobody runs it');
    }, skip: Platform.isWindows ? 'no execute bit' : null);

    test('makes a program its pin names runnable, when the archive kept no execute bit, and '
        'nothing else', () async {
      // As zonai's release zips are (zipinfo: `-rw-rw-rw-`).
      final archive = zipOf([
        zfile('program', '#!/bin/sh\necho ran\n', mode: 0x81b6),
        zfile('README', 'read me', mode: 0x81b6),
      ]);
      final got = await ArchiveCache(
        root.path,
        fetch: (_) async => archive,
      ).unpacked(_Pin(archive, executables: const ['program']));

      final dir = (got as UnpackedAt).directory;
      expect((await Process.run('$dir/program', const [])).stdout, 'ran\n');
      expect(File('$dir/program').statSync().modeString(), 'rwx------');
      expect(File('$dir/README').statSync().mode & 0x49, 0, reason: 'not named, not runnable');
    }, skip: Platform.isWindows ? 'no execute bit' : null);

    test('without its marker at the root is refused, and nothing is kept', () async {
      final archive = zipOf([zfile('bin/program', 'x')]);
      final got = await ArchiveCache(
        root.path,
        fetch: (_) async => archive,
      ).unpacked(_Pin(archive));
      expect((got as NotUnpacked).why, 'thing_1.0_any.zip has no program at its root');
      expect(root.listSync(), isEmpty);
    });
  });

  group('PinnedZonai', () {
    test('is pinned for the machines a server is built on or for, by zonai\'s own names', () {
      expect(
        {for (final t in PinnedZonai.targets) '$t'},
        {'macos-arm64', 'macos-x64', 'linux-x64', 'linux-arm64'},
      );
      final pins = [for (final t in PinnedZonai.targets) PinnedZonai.forTarget(t)!];
      for (final pin in pins) {
        expect(pin.version, zonaiVersion);
        expect(pin.sha256, matches(RegExp(r'^[0-9a-f]{64}$')));
        expect(
          '${pin.url}',
          'https://github.com/mrgnhnt96/zonai/releases/download/v$zonaiVersion/'
              'zonai-${pin.target}.zip',
        );
        expect((pin.kind, pin.marker), ('zonai', 'zonai'));
        expect(pin.executables, ['zonai']);
      }
      expect({for (final p in pins) p.sha256}, hasLength(4), reason: 'one hash each');
      expect(PinnedZonai.forTarget(const Target('windows', 'x64')), isNull);
      expect(PinnedZonai.forTarget(Target.current), isNotNull, reason: 'this machine is one');
    });

    test('has native libraries pinned for the Linux machines only, none of them a program', () {
      final pins = {for (final t in PinnedZonai.targets) '$t': ?PinnedNativeLibs.forTarget(t)};
      expect(pins.keys, {'linux-x64', 'linux-arm64'});
      for (final pin in pins.values) {
        expect(pin.asset, 'native-libs-${pin.target}.zip');
        expect(pin.marker, 'libresqlite.so');
        expect(pin.executables, isEmpty);
        expect(pin.sha256, isNot(PinnedZonai.forTarget(pin.target)!.sha256));
      }
    });
  });
}

/// A zip pinned by its own hash.
final class _Pin implements PinnedArchive {
  _Pin(Uint8List archive, {this.executables = const []})
    : sha256 = '${crypto.sha256.convert(archive)}';

  @override
  final String sha256;
  @override
  final Iterable<String> executables;
  @override
  String get kind => 'test';
  @override
  String get asset => 'thing_1.0_any.zip';
  @override
  Uri get url => Uri.parse('https://example.invalid/$asset');
  @override
  String get marker => 'program';
}
