import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:galley_front/galley_front.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory volume;
  late BlobStore store;
  final bytes = List.generate(70000, (i) => i % 251);
  final name = crypto.sha256.convert(bytes).toString();

  setUp(() async {
    volume = await Directory.systemTemp.createTemp('galley_blob_');
    store = BlobStore(volume.path);
  });
  tearDown(() => volume.delete(recursive: true));

  Stream<List<int>> chunked(List<int> b) =>
      Stream.fromIterable([b.sublist(0, 1000), b.sublist(1000, 50000), b.sublist(50000)]);

  /// Every file on the volume, by its path under it: what a store left behind.
  List<String> left() => [
    for (final e in volume.listSync(recursive: true))
      if (e is File) p.relative(e.path, from: volume.path),
  ]..sort();

  test('bytes are stored under their name, fanned out by its first two digits', () async {
    expect(await store.put(name, chunked(bytes), bytes.length), Stored.stored);
    expect(left(), [p.join(name.substring(0, 2), name)]);
    expect(await store.size(name), bytes.length);
    expect(await store.read(name).expand((c) => c).toList(), bytes);
  });

  test('storing them again answers the same, and keeps one file', () async {
    await store.put(name, chunked(bytes), bytes.length);
    expect(await store.put(name, chunked(bytes), bytes.length), Stored.stored);
    expect(left(), [p.join(name.substring(0, 2), name)]);
  });

  test('bytes not their name, too few or too many, leave nothing behind', () async {
    final other = [...bytes]..[3] ^= 1;
    expect(await store.put(name, chunked(other), bytes.length), Stored.wrongBytes);
    expect(await store.put(name, chunked(bytes), bytes.length + 1), Stored.wrongLength);
    expect(await store.put(name, chunked(bytes), bytes.length - 1), Stored.wrongLength);
    expect(left(), isEmpty);
    expect(await store.size(name), isNull);
  });

  test('a body longer than its length is not read past it', () async {
    // A client that lies about its length must not fill the volume: the store stops reading
    // at the first chunk past the length, rather than counting the rest to refuse it.
    var given = 0;
    Stream<List<int>> long() async* {
      for (var i = 0; i < 100; i++) {
        given++;
        yield List.filled(1000, 7);
      }
    }

    expect(await store.put(name, long(), 1500), Stored.wrongLength);
    expect(given, 2);
    expect(left(), isEmpty);
  });

  test('a body that fails as it arrives leaves nothing behind', () async {
    final failing = Stream<List<int>>.fromIterable([bytes.sublist(0, 10)]).followedByError();
    await expectLater(store.put(name, failing, bytes.length), throwsA(isA<StateError>()));
    expect(left(), isEmpty);
  });

  test('a name that is not a SHA-256 is never a path', () async {
    for (final bad in ['../../etc/passwd', name.toUpperCase(), '']) {
      expect(() => store.size(bad), throwsArgumentError, reason: bad);
      expect(() => store.put(bad, chunked(bytes), bytes.length), throwsArgumentError);
    }
    expect(left(), isEmpty);
  });
}

extension on Stream<List<int>> {
  Stream<List<int>> followedByError() async* {
    yield* this;
    throw StateError('the client went away');
  }
}
