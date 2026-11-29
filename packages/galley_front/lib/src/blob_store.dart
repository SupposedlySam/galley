import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:galley_core/galley_core.dart' show Sha256;
import 'package:path/path.dart' as p;

/// A round's bytes on the volume, named by their SHA-256: `<root>/<sha[0:2]>/<sha>`
/// (docs/DESIGN.md D19). Two hex digits fan the names out to 256 directories, so none holds
/// every frame of every round.
///
/// A file is only ever whole: bytes are written to a file of their own under `<root>/.part`,
/// hashed and counted as they arrive, and renamed to their name only when they are the bytes
/// the name says, which on one volume is atomic. A reader therefore never sees half a file,
/// and a write that fails or lies leaves nothing behind but its part, which is deleted.
/// Rejected: writing in place and deleting on a mismatch, which serves half a file to a reader
/// who asks while it arrives.
///
/// Bytes are never removed: nothing is erased (DESIGN), and a frame that did not change between
/// rounds is the same file for both.
final class BlobStore {
  /// The bytes kept under [root].
  BlobStore(this.root);

  /// Where the bytes are kept.
  final String root;

  /// The size of the bytes named [sha256], or null when they are not stored.
  Future<int?> size(String sha256) async {
    final file = File(_path(sha256));
    try {
      return await file.length();
    } on PathNotFoundException {
      return null;
    }
  }

  /// The bytes named [sha256]; call only once [size] says they are stored.
  Stream<List<int>> read(String sha256) => File(_path(sha256)).openRead();

  /// Stores [bytes] as [sha256], expecting [length] of them, and answers what happened. Bytes
  /// already stored are replaced by the same bytes, so the answer is the same whether they
  /// were new.
  Future<Stored> put(String sha256, Stream<List<int>> bytes, int length) async {
    final target = _path(sha256);
    final part = Directory(p.join(root, '.part'));
    await part.create(recursive: true);
    final temp = File(p.join(part.path, '$sha256.${_unique()}'));
    final sink = temp.openWrite();
    final digest = _Digest();
    final hasher = crypto.sha256.startChunkedConversion(digest);
    var count = 0;
    var closed = false;
    try {
      await for (final chunk in bytes) {
        count += chunk.length;
        if (count > length) break;
        hasher.add(chunk);
        sink.add(chunk);
      }
      await sink.close();
      closed = true;
      if (count != length) return Stored.wrongLength;
      hasher.close();
      if (digest.value.toString() != sha256) return Stored.wrongBytes;
      await Directory(p.dirname(target)).create(recursive: true);
      await temp.rename(target);
      return Stored.stored;
    } finally {
      if (!closed) await sink.close();
      if (await temp.exists()) await temp.delete();
    }
  }

  String _path(String sha256) {
    if (!Sha256.isName(sha256)) throw ArgumentError.value(sha256, 'sha256', 'not a SHA-256');
    return p.join(root, sha256.substring(0, 2), sha256);
  }

  static var _next = 0;
  static String _unique() => '$pid.${_next++}';
}

/// What came of storing bytes.
enum Stored {
  /// They are stored under their name.
  stored,

  /// They were not as many as the length said.
  wrongLength,

  /// They do not hash to their name.
  wrongBytes,
}

/// Where a chunked hash leaves its digest.
final class _Digest implements Sink<crypto.Digest> {
  late crypto.Digest value;

  @override
  void add(crypto.Digest data) => value = data;

  @override
  void close() {}
}
