import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:galley_core/galley_core.dart';
import 'package:galley_server/galley_server.dart';

import 'modes.dart';

/// A [FileCache] in the directory [root], one file per SHA-256, under a directory named by its
/// first two digits: `<root>/8d/8daf94…`. Only its user can read it (the directory 700), as
/// what it keeps is a galley's records and trees, which its members alone may read.
///
/// Kept in the user cache, beside the sign-ins: deleting it costs fetches, nothing more, and
/// nothing in it is ever stale, as a file's name is its hash. It grows with the distinct
/// files read: a record and a widget tree for each frame a round changed. Nothing removes
/// them. Observed (2026-12-04), on the first adopting app: 1,660 files and 83 MB after one
/// `status`, which reads two rounds of about 900 frames. Rejected: a limit and eviction, built
/// for a size nobody has seen trouble from.
///
/// Rejected: one directory of every file, which holds tens of thousands of entries in a year
/// of rounds, and makes listing it, by hand or by a backup, slow.
final class FileCacheDirectory implements FileCache {
  /// Files kept in [root].
  FileCacheDirectory(this.root);

  /// The directory they are kept in.
  final String root;

  static final _random = Random();

  /// Where the bytes named [sha256] are kept, or null for a name that is not a SHA-256: a
  /// name read from a server is not made into a path unchecked.
  String? fileFor(String sha256) =>
      Sha256.isName(sha256) ? '$root/${sha256.substring(0, 2)}/$sha256' : null;

  @override
  Future<Uint8List?> read(String sha256) async {
    final path = fileFor(sha256);
    if (path == null) return null;
    final f = File(path);
    return await f.exists() ? await f.readAsBytes() : null;
  }

  /// Written beside where it is kept and renamed there, so a reader never reads it half
  /// written, and two commands keeping one file at once each keep it whole.
  @override
  Future<void> write(String sha256, Uint8List bytes) async {
    final path = fileFor(sha256);
    if (path == null) return;
    if (!Directory(root).existsSync()) {
      Directory(root).createSync(recursive: true);
      setMode(root, 448); // 0700
    }
    final dir = Directory(path.substring(0, path.lastIndexOf('/')))..createSync();
    final part = File('${dir.path}/.$sha256.$pid.${_random.nextInt(1 << 32)}');
    try {
      await part.writeAsBytes(bytes, flush: true);
      await part.rename(path);
    } on FileSystemException {
      if (part.existsSync()) part.deleteSync();
      rethrow;
    }
  }
}
