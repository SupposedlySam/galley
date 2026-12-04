import 'dart:typed_data';

/// Bytes a [ServerGalley] read and checked, kept by their SHA-256 for the readers after it:
/// on the CLI, the commands run after this one.
///
/// A file is named by its hash, so the bytes a name was checked against once are its bytes for
/// good: a cache of them never goes stale, and needs no word from the server to stay right.
/// Nor is it trusted. [read] may answer anything (a disk can be damaged, or a file edited by
/// hand), and the galley checks what it answers against the name, as it checks the server's.
///
/// Observed (2026-12-04), on the first adopting app's server: one `galley status` fetched
/// 1,660 files, almost all the same files as the run before, and two runs within a minute went
/// over the server's limit on file reads, which answered the second with a minute's wait.
/// Rejected: fewer files read per run alone, which halves that and leaves it growing with every
/// frame of the app; and a cache kept by round, which fetches every file of a new round again,
/// though most frames of a round are the frames of the round before.
abstract interface class FileCache {
  /// The bytes kept for [sha256], or null when none are. Read, not trusted.
  ///
  /// An exception thrown is taken as none kept: the reader fetches the file from the server,
  /// which has it.
  Future<Uint8List?> read(String sha256);

  /// Keeps [bytes], which have been checked to hash to [sha256].
  ///
  /// An exception thrown is taken as not kept: the next reader fetches the file again, which
  /// is what it cost before there was a cache, and this reader's read is not refused for it.
  Future<void> write(String sha256, Uint8List bytes);
}
