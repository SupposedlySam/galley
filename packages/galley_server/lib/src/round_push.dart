import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:galley_core/galley_core.dart';

import 'server_galley.dart';
import 'store.dart';

/// One file of a rendered round, read only when it is uploaded: a round's PNGs are hundreds
/// of megabytes together, and are never all held at once.
final class PushFile {
  /// The file at [path] in the round, of [size] bytes with [sha256], read by [read].
  const PushFile({
    required this.path,
    required this.sha256,
    required this.size,
    required this.read,
  });

  /// Its path inside the round, as the round's records name it.
  final String path;

  /// Its SHA-256, as lower-case hex: what a reader checks it against (ServerGalley.round).
  final String sha256;

  /// Its size in bytes: what the server checks it against as it is uploaded.
  final int size;

  /// Its bytes.
  final Future<Uint8List> Function() read;

  /// Its manifest entry.
  RoundFile get entry => RoundFile(path: path, sha256: sha256, size: size);
}

/// What a push did: the round's [number], every mark as [carried] into it, and whether it
/// [resumed] a round an earlier push had begun.
typedef Pushed = ({int number, List<Carried> carried, bool resumed});

/// Pushing a rendered round to a Galley server as its owner (docs/DESIGN.md D15, "A round is
/// finished last, and whole").
///
/// The round is created with its manifest, its files are uploaded, every mark is carried into
/// it, and it is finished with those placements. Until it is finished no reviewer sees it,
/// and nobody can raise a mark on it, so a reviewer never sees half a round.
final class RoundPush {
  /// Pushing to [galley], whose session must be its owner's.
  RoundPush(this.galley);

  /// The galley, as its owner.
  final ServerGalley galley;

  /// How many files are uploaded at once. As [ServerGalley.fetchesAtOnce]: the latency of one
  /// hidden behind the others, and few enough not to meet the rate limiter.
  static const uploadsAtOnce = 8;

  /// How many times a round's rows are listed and written while rows land under it.
  static const addTries = 3;

  /// How many times a finish is tried while marks are being raised under it.
  static const finishTries = 3;

  /// Pushes [files], whose frames are [frames], carrying every mark through [round], the
  /// round as read from those files. [uploaded] is told each path this push sent its row or
  /// its bytes for.
  ///
  /// When the newest round on the server is one an earlier push created and did not finish,
  /// and it lists exactly these files, this push finishes it, uploading only what is missing.
  /// An unfinished round can be neither changed nor deleted (the rules allow one update, the
  /// finish), so a push of other files is refused while it stands, naming it.
  ///
  /// Rejected: numbering the push past an unfinished round. The server refuses it (a round
  /// is next after the highest, finished or not), and if it did not, the galley's rounds would
  /// have a gap no reviewer could read.
  Future<Pushed> push({
    required List<FrameKey> frames,
    required List<PushFile> files,
    required Round round,
    void Function(String path)? uploaded,
  }) async {
    final manifest = [for (final f in files) f.entry];
    final repeated = _repeated(files);
    if (repeated != null) throw Refused.invalid('the round lists $repeated twice');
    // Before the round is made, not only at its finish: a mark that does not read cannot be
    // carried, so the finish would be refused, and the round made for it would stand
    // unfinished, refusing every other push until it is finished or a superuser removes it.
    // The finish reads the marks again; this read only refuses early.
    (await galley.marks()).whole;
    final (:id, :number, :resumed) = await _roundFor(frames, manifest);
    final store = galley.store;

    final rows = await _addRows(store, id, files);
    var next = 0;
    Future<void> worker() async {
      while (next < files.length) {
        final f = files[next++];
        // The row was written before the bytes: the server stores bytes only for an unfinished
        // round of its owner's that lists them (docs/DESIGN.md D19), so nobody can store bytes
        // no round of theirs names. A row whose bytes are not stored yet is seen by its owner
        // alone, and the round is finished only after every file's bytes are. Rejected: the
        // bytes first, so that a round never lists bytes that are not stored; the server would
        // then store bytes for any owner, named by any hash, for any galley or none.
        final row = rows.contains(f.path);
        // Bytes are named by their SHA-256, so bytes already stored are these bytes: a frame
        // that did not change since the last round is not read or sent again. Asked of every
        // file, listed or not, as an earlier push may have listed one and stopped before its
        // bytes were sent.
        final bytes = !await store.hasBytes(f.sha256);
        if (bytes) await store.putBytes(f.sha256, await _read(f));
        if (row || bytes) uploaded?.call(f.path);
      }
    }

    // Future.wait, not the record's `.wait`: a ParallelWaitError would hide the Refused that
    // says which file the server refused.
    await Future.wait([for (var i = 0; i < uploadsAtOnce; i++) worker()]);

    for (var attempt = 1; ; attempt++) {
      final marks = (await galley.marks()).whole;
      // A mark raised here on the screen after a tap does not record the tap; its round does.
      final carried = round.carryAll([
        for (final m in marks) m.carried,
      ], tapOf: await tapsOf(marks, galley.round));
      try {
        await store.finishRound(id, Placements(carried));
        return (number: number, carried: carried, resumed: resumed);
      } on Refused {
        // A mark raised on the previous round after the marks were read: the server refuses a
        // finish that does not place it. Carry again. Anything else is refused as it was.
        // Rejected: reading the refusal's words to tell the two apart; they are the server's
        // to change, and the marks themselves say whether one is new.
        final known = {for (final m in marks) m.mark.id};
        final now = (await galley.marks()).whole;
        final grown = now.any((m) => !known.contains(m.mark.id));
        if (!grown || attempt >= finishTries) rethrow;
      }
    }
  }

  /// Writes the rows round [id] does not have yet of [files], every row before any bytes and
  /// all of them at once (GalleyStore.addFiles says why), and answers the paths it wrote.
  ///
  /// A refusal as a conflict is a list read stale: a row the server has that it did not have
  /// when the round's rows were listed. Observed on the adopting app's server (2026-12-02): a
  /// request of rows outlasted the front door's wait and landed after it, and the resumed push
  /// listed the round while that request was still being written, sent its rows again and
  /// stopped. Rows landing at once are written whole or not at all (each request of
  /// GalleyStore.addFiles is), so reading again and sending only the rest lands it; tried
  /// [addTries] times, as rows that keep landing are another push writing the round, which no
  /// number of reads outruns. Rejected: sending the rows again and taking "already" as done,
  /// which would take the server's words for the row's, and a row of other bytes at that path
  /// for this one.
  static Future<Set<String>> _addRows(GalleyStore store, String id, List<PushFile> files) async {
    for (var attempt = 1; ; attempt++) {
      final listed = {for (final f in await store.files(id)) f.path};
      final rows = [
        for (final f in files)
          if (!listed.contains(f.path)) f,
      ];
      try {
        if (rows.isNotEmpty) await store.addFiles(id, [for (final f in rows) f.entry]);
        return {for (final f in rows) f.path};
      } on Refused catch (e) {
        if (e.kind != RefusalKind.conflict || attempt >= addTries) rethrow;
      }
    }
  }

  /// [f]'s bytes, checked against its manifest entry. Checked here as well as by the server:
  /// a file changed since the manifest was made would otherwise be refused with the server's
  /// words, not ours, which name the file.
  static Future<Uint8List> _read(PushFile f) async {
    final bytes = await f.read();
    final actual = '${sha256.convert(bytes)}';
    if (bytes.length != f.size || actual != f.sha256) {
      throw Refused.conflict(
        '${f.path} changed while the round was pushed: it is ${bytes.length} bytes with '
        'SHA-256 $actual, and the manifest says ${f.size} bytes with ${f.sha256}',
      );
    }
    return bytes;
  }

  /// The round to push into: a new one, numbered after the highest the galley has, or the
  /// unfinished one an earlier push of these same files left.
  Future<({String id, int number, bool resumed})> _roundFor(
    List<FrameKey> frames,
    List<RoundFile> manifest,
  ) async {
    final store = galley.store;
    // The owner is shown unfinished rounds too.
    final rounds = await store.rounds(galley.galleyId, unfinished: true);
    final keys = [for (final f in frames) '$f'];
    final newest = rounds.lastOrNull;
    if (newest != null && !newest.finished) {
      if (_sameManifest(newest.manifest, manifest) && _sameFrames(newest.frames, keys)) {
        return (id: newest.id, number: newest.number, resumed: true);
      }
      throw Refused.conflict(
        'round ${newest.number} was begun by an earlier push and not finished, and it lists '
        'other files than these. Push the files it was begun with to finish it; an unfinished '
        'round is not changed or deleted, except by the server\'s superuser.',
      );
    }
    final number = (newest?.number ?? 0) + 1;
    final id = await store.createRound(
      galley.galleyId,
      number: number,
      frames: keys,
      manifest: manifest,
    );
    return (id: id, number: number, resumed: false);
  }

  static String? _repeated(List<PushFile> files) {
    final seen = <String>{};
    return files.map((f) => f.path).where((p) => !seen.add(p)).firstOrNull;
  }

  /// Whether [stored] lists the same files as [ours], each at the same SHA-256 and size, in
  /// any order: the server need not keep the manifest's order.
  static bool _sameManifest(List<RoundFile> stored, List<RoundFile> ours) =>
      stored.length == ours.length && stored.toSet().containsAll(ours);

  /// Whether the [stored] frames are [ours], in the same order.
  static bool _sameFrames(List<String> stored, List<String> ours) =>
      stored.length == ours.length &&
      [for (var i = 0; i < ours.length; i++) stored[i] == ours[i]].every((same) => same);
}
