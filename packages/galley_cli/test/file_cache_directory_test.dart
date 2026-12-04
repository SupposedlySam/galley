import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:galley_cli/src/file_cache_directory.dart';
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  late FileCacheDirectory cache;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('galley_files_');
    cache = FileCacheDirectory('${tmp.path}/files');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));
  String sha(String s) => '${sha256.convert(utf8.encode(s))}';

  test('keeps bytes under their SHA-256, by its first two digits, and reads them back', () async {
    final a = sha('a'), b = sha('b');
    expect(await cache.read(a), isNull, reason: 'none kept yet');
    await cache.write(a, bytes('a'));
    await cache.write(b, bytes('b'));
    expect(await cache.read(a), bytes('a'));
    expect(await cache.read(b), bytes('b'));
    expect(cache.fileFor(a), '${tmp.path}/files/${a.substring(0, 2)}/$a');
    // Every file there is a kept one: no part written and left behind.
    expect([
      for (final f in Directory('${tmp.path}/files').listSync(recursive: true))
        if (f is File) f.path,
    ], unorderedEquals([cache.fileFor(a), cache.fileFor(b)]));
    if (!Platform.isWindows) {
      expect(Directory('${tmp.path}/files').statSync().modeString(), 'rwx------');
    }
  });

  test('keeping a file again replaces it whole', () async {
    final a = sha('a');
    await cache.write(a, bytes('damaged, and longer than a'));
    await cache.write(a, bytes('a'));
    expect(await cache.read(a), bytes('a'));
  });

  test('a file it cannot keep throws, and leaves nothing half written', () async {
    final a = sha('a');
    // A directory where the file would go: the rename onto it fails.
    Directory(cache.fileFor(a)!).createSync(recursive: true);
    await expectLater(cache.write(a, bytes('a')), throwsA(isA<FileSystemException>()));
    expect([
      for (final f in Directory('${tmp.path}/files').listSync(recursive: true)) f.path,
    ], unorderedEquals(['${tmp.path}/files/${a.substring(0, 2)}', cache.fileFor(a)]));
  });

  test('a name that is not a SHA-256 is never made a path', () async {
    for (final name in ['../../escaped', sha('a').toUpperCase(), '', sha('a').substring(1)]) {
      expect(cache.fileFor(name), isNull, reason: name);
      await cache.write(name, bytes('x'));
      expect(await cache.read(name), isNull, reason: name);
    }
    expect(tmp.listSync(recursive: true), isEmpty, reason: 'nothing written anywhere');
  });
}
