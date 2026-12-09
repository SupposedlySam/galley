import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:galley_core/galley_core.dart';

/// A galley kept as a directory: every mark, and every round with where each mark is in it.
///
/// ```
/// <galley>/
///   marks/<id>.json              one Mark each, its history only ever appended to
///   rounds/<n>/                  a round as the packer wrote it: round.json, index.json,
///                                records/, frames/, trees/
///   rounds/<n>/placements.json   where every mark is in that round
///   visits.json                  each reviewer's last two rounds opened, by name (D17)
///   .lock, .pack.lock            held while writing, and while packing ([locked], [packing])
/// ```
///
/// A mark is one file so that two people answering two marks never write the same file.
/// Placements are per round because the next round is carried from the last one (DESIGN D12).
///
/// A stored file that does not read is [Refused.damaged], naming it: never a FormatException,
/// which callers take as a bad request or bad input. Observed on the adopting app: a mark file
/// deleted by hand, with a round's placements still naming it, made every POST a 400 that
/// blamed the request.
final class GalleyDirectory {
  /// The galley at [path]. Nothing is created until something is written.
  GalleyDirectory(this.path);

  /// Where the galley is.
  final String path;

  String get _marks => '$path/marks';
  String get _rounds => '$path/rounds';

  /// The directory of round [n].
  String roundPath(int n) => '$_rounds/$n';

  // ---- locks ----

  /// Runs [body] holding this galley's write lock: every read-modify-write of its files goes
  /// through here, so two writers never lose each other's change.
  ///
  /// Observed before it: a raise reads a round's placements, adds its mark and writes them
  /// back, so two agents marking at once kept one mark of the two, and the other mark's file
  /// named a placement no round held. The lock is a file lock, `.galley/.lock`, for writers in
  /// other processes (an agent's `galley mark` beside `galley serve`), and a queue in this one,
  /// because a file lock is held per process and `galley serve` handles requests concurrently.
  /// Rejected: a lock-free merge on write. Placements are rewritten whole by a carry, and a
  /// merge that guessed which side won would erase a mark, which nothing may (DESIGN.md).
  Future<T> locked<T>(Future<T> Function() body) => _hold('.lock', body);

  /// Runs [body] holding this galley's pack lock: from taking the next round's number to
  /// carrying every mark into it. A second pack waits for the first, so two never take the
  /// same number. Held for the whole render, apart from [locked], so marking goes on meanwhile.
  Future<T> packing<T>(Future<T> Function() body) => _hold('.pack.lock', body);

  /// Whether a pack holds the pack lock now, in this process or another.
  bool get isPacking {
    if (_held.containsKey(_lockKey('.pack.lock'))) return true;
    final f = _openLock('.pack.lock');
    try {
      f.lockSync(FileLock.exclusive);
      f.unlockSync();
      return false;
    } on FileSystemException {
      return true;
    } finally {
      f.closeSync();
    }
  }

  /// Waits until no pack holds the pack lock, without taking it for longer than a moment.
  Future<void> packDone() => packing(() async {});

  /// The tail of each lock's queue in this process, by the lock file's absolute path.
  static final _held = <String, Future<void>>{};

  String _lockKey(String name) => File('$path/$name').absolute.uri.normalizePath().toFilePath();

  RandomAccessFile _openLock(String name) {
    Directory(path).createSync(recursive: true);
    return File('$path/$name').openSync(mode: FileMode.append);
  }

  Future<T> _hold<T>(String name, Future<T> Function() body) async {
    final key = _lockKey(name);
    final before = _held[key];
    final done = Completer<void>();
    _held[key] = done.future;
    try {
      if (before != null) await before;
      final f = _openLock(name);
      try {
        await f.lock(FileLock.blockingExclusive);
        return await body();
      } finally {
        // Closing the file releases its lock too; unlocking first says so.
        f
          ..unlockSync()
          ..closeSync();
      }
    } finally {
      done.complete();
      // The removed tail is the one just completed: nothing is left to wait for.
      if (identical(_held[key], done.future)) unawaited(_held.remove(key));
    }
  }

  // ---- marks ----

  /// Every mark, oldest first.
  List<Mark> marks() {
    final dir = Directory(_marks);
    if (!dir.existsSync()) return const [];
    final marks = [
      for (final f in dir.listSync().whereType<File>().where((f) => f.path.endsWith('.json')))
        _read(f, Mark.fromJson),
    ];
    return marks..sort((a, b) {
      final byTime = a.at.compareTo(b.at);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });
  }

  /// The mark with [id], or null.
  Mark? mark(String id) {
    final f = File(_markFile(id));
    return f.existsSync() ? _read(f, Mark.fromJson) : null;
  }

  /// Writes [mark], new or with events appended. Throws a [StateError] for any other change.
  ///
  /// Nothing is erased (DESIGN.md): the stored mark's note, anchor and every past event must
  /// be in the new one as they were. Rejected: trusting callers to append. A command that
  /// rebuilt a mark from its arguments would drop its history without a word.
  void saveMark(Mark mark) {
    if (!FrameKey.isValidId(mark.id)) {
      throw ArgumentError.value(mark.id, 'mark.id', 'is not usable as a file name');
    }
    final stored = this.mark(mark.id);
    if (stored != null) {
      final before = stored.toJson(), after = mark.toJson();
      final pastEvents = before.remove('history') as List<Object?>;
      final events = after.remove('history') as List<Object?>;
      final kept =
          jsonEncode(before) == jsonEncode(after) &&
          events.length >= pastEvents.length &&
          jsonEncode(pastEvents) == jsonEncode(events.sublist(0, pastEvents.length));
      if (!kept) {
        throw StateError('mark ${mark.id}: a mark is only ever appended to, never rewritten');
      }
    }
    _write(_markFile(mark.id), mark.toJson());
    _signal();
  }

  String _markFile(String id) => '$_marks/$id.json';

  // ---- rounds ----

  /// The numbers of the rounds that finished (that have an `index.json`), lowest first.
  List<int> rounds() => [
    for (final n in _roundNumbers())
      if (File('${roundPath(n)}/index.json').existsSync()) n,
  ];

  /// The number the next round gets: one past every round directory, finished or not, so a
  /// round that died halfway is kept to be looked at, not written over.
  int nextRound() {
    final all = _roundNumbers();
    return all.isEmpty ? 1 : all.last + 1;
  }

  List<int> _roundNumbers() {
    final dir = Directory(_rounds);
    if (!dir.existsSync()) return const [];
    return [
      for (final d in dir.listSync().whereType<Directory>())
        ?int.tryParse(d.uri.pathSegments.where((s) => s.isNotEmpty).last),
    ]..sort();
  }

  /// Copies the round another producer wrote at [from] in as the next round, and returns its
  /// number (open round format § 3.1, step 4).
  ///
  /// Whole or not at all: the copy is made beside the rounds, under a name [rounds] does not
  /// read, and renamed into place, which is atomic on one file system. A copy that dies halfway
  /// leaves no round, and the next adoption clears it. Rejected: moving [from]. The producer's
  /// staging directory is its own, and a move across file systems is a copy anyway.
  ///
  /// Refused when [from] holds a `placements.json`: where marks are in a round is Galley's to
  /// write, after it carries them, never a producer's.
  int adopt(String from) {
    if (File('$from/placements.json').existsSync()) {
      throw Refused.invalid(
        '$from has a placements.json: where marks are is written by Galley, not by a producer',
      );
    }
    final n = nextRound();
    final partial = Directory('$_rounds/.adopting-$n');
    if (partial.existsSync()) partial.deleteSync(recursive: true);
    _copy(Directory(from), partial..createSync(recursive: true));
    partial.renameSync(roundPath(n));
    return n;
  }

  static void _copy(Directory from, Directory to) {
    for (final e in from.listSync(followLinks: false)) {
      final name = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
      switch (e) {
        case Directory():
          _copy(e, Directory('${to.path}/$name')..createSync());
        case File():
          e.copySync('${to.path}/$name');
        default:
          throw Refused.invalid('${e.path} is a link: a round is plain files');
      }
    }
  }

  /// The round rendered at [dir], as files to read: for checking one that is not yet a round.
  static RoundFiles filesAt(String dir) => _DirectoryFiles(dir);

  /// Round [n] as stored.
  Future<StoredRound> readRound(int n) => readRendered(roundPath(n), 'round $n');

  /// The feature round [n] was pushed for, from its `feature.json` alone; null when it named
  /// none. Refused, as [readRound] refuses, when the file does not read.
  Future<RoundFeature?> readFeature(int n) async {
    try {
      return await StoredRound.readFeature(_DirectoryFiles(roundPath(n)));
    } on FormatException catch (e) {
      throw Refused.damaged('round $n: ${e.message}');
    }
  }

  /// The round rendered at [dir], which [name]s in a refusal: a stored round, or a render a
  /// push is sending.
  static Future<StoredRound> readRendered(String dir, String name) async {
    try {
      return await StoredRound.read(_DirectoryFiles(dir));
    } on FormatException catch (e) {
      throw Refused.damaged('$name: ${e.message}');
    } on RoundFileMissing catch (e) {
      throw Refused.damaged('$name in $dir: ${e.path} is listed and not there');
    }
  }

  /// Writes [feature] as the `feature.json` of the round rendered at [dir] (DESIGN D33): after
  /// the packer has run, so a round is named by the CLI whatever the packer's version.
  static void writeFeature(String dir, RoundFeature feature) =>
      _write('$dir/feature.json', feature.toJson());

  /// Where every mark is in round [n], or null when it was never carried (it has no
  /// `placements.json`).
  Placements? placements(int n) {
    final f = File('${roundPath(n)}/placements.json');
    if (!f.existsSync()) return null;
    final byId = {for (final m in marks()) m.id: m};
    // Naming both files: the one that refers to the mark, and the one to put back. The core's
    // FormatException names only the first, which is all a pure reader knows (seen on the first
    // adopting app, whose owner had to work out that the missing file was the mark's).
    Mark markOf(String id) =>
        byId[id] ??
        (throw Refused.damaged(
          'the galley does not hold together: ${f.path} places mark "$id", and there is no '
          'mark "$id": ${_markFile(id)} is not there',
        ));
    return _read(f, (json, context) => Placements.fromJson(json, context, markOf));
  }

  /// Reads every mark and every round's placements, and returns. Refused, naming the file,
  /// when the galley does not hold together, so a server finds it at start, not at a request.
  ///
  /// Records and trees are left to the request that needs them: they are the packer's output,
  /// a round of them is large, and a damaged one is refused when it is read, all the same.
  void check() {
    for (final n in rounds()) {
      placements(n);
    }
    marks();
  }

  /// Writes round [n]'s placements.
  ///
  /// The last write of a pack: a round is finished, for a reader, once it has them.
  void savePlacements(int n, Placements placements) {
    _write('${roundPath(n)}/placements.json', placements.toJson());
    _signal();
  }

  /// Every mark as it was last placed, and in which round: the latest round that placed it, or
  /// no round and as raised when none did (a mark file written by hand); or where it was pinned
  /// again since ([placedNow]). This is what the next round is carried from.
  ///
  /// A round with no `placements.json` is skipped: a pack that died after rendering and before
  /// carrying. Its marks are carried from the round before.
  List<PlacedMark> lastPlaced() {
    final placed = [
      for (final n in rounds().reversed)
        if (placements(n) case final p?) (n, p),
    ];
    return [for (final m in marks()) _lastPlacedOf(m, placed)];
  }

  /// [m] in the newest of [placed] that places it, else as raised in none; with the round
  /// whose placements hold it as Raised, which `raise` writes and no later round does. That
  /// round is null when none does, as for a mark file written by hand.
  static PlacedMark _lastPlacedOf(Mark m, List<(int, Placements)> placed) {
    final raisedIn = [
      for (final (n, p) in placed)
        if (p.of(m.id)?.placement is Raised) n,
    ].firstOrNull;
    for (final (n, p) in placed) {
      if (p.of(m.id) case final c?) return placedNow(PlacedMark(n, c, raisedIn: raisedIn));
    }
    return placedNow(PlacedMark(null, Carried.raised(m), raisedIn: raisedIn));
  }

  // ---- visits ----

  String get _visitsFile => '$path/visits.json';

  /// Each reviewer's [Visit], by the name they review as; empty before the first.
  ///
  /// One file, not one per reviewer: a name is what the reviewer typed, and is not a file
  /// name. Written under [locked], as every file read, changed and written back is.
  Map<String, Visit> visits() {
    final f = File(_visitsFile);
    if (!f.existsSync()) return const {};
    return _read(f, (json, context) {
      if (json is! JsonMap) throw FormatException('$context: expected an object');
      return {
        for (final MapEntry(:key, :value) in json.entries)
          key: Visit.fromJson(value, '$context.$key'),
      };
    });
  }

  /// Writes every reviewer's visit.
  void saveVisits(Map<String, Visit> visits) => _write(_visitsFile, {
    for (final MapEntry(:key, :value) in visits.entries) key: value.toJson(),
  });

  // ---- places tried ----

  String get _triedFile => '$path/tried.json';

  /// Every place tried in the preview (D22), in the order first tried; empty before the first.
  ///
  /// One list, not a file per place: the canvas sends a place once a session, so it stays
  /// short, and only `galley serve` writes it, one request at a time.
  List<Tried> tries() {
    final f = File(_triedFile);
    if (!f.existsSync()) return const [];
    return _read(f, (json, context) {
      if (json is! List<Object?>) throw FormatException('$context: expected a list');
      return [for (final (i, t) in json.indexed) Tried.fromJson(t, '$context[$i]')];
    });
  }

  /// Writes every place tried.
  void saveTries(List<Tried> tries) => _write(_triedFile, [for (final t in tries) t.toJson()]);

  // ---- verdicts ----

  String get _verdictsFile => '$path/verdicts.json';

  /// Every verdict given on a round (D34), oldest first; empty before the first.
  ///
  /// Appended to, never changed: a reviewer who changes their mind gives another.
  List<RoundVerdict> verdicts() {
    final f = File(_verdictsFile);
    if (!f.existsSync()) return const [];
    return _read(f, (json, context) {
      if (json is! List<Object?>) throw FormatException('$context: expected a list');
      return [for (final (i, v) in json.indexed) RoundVerdict.fromJson(v, '$context[$i]')];
    });
  }

  /// Writes every verdict.
  void saveVerdicts(List<RoundVerdict> verdicts) {
    _write(_verdictsFile, [for (final v in verdicts) v.toJson()]);
    _signal();
  }

  // ---- reviewers ----

  String get _reviewersFile => '$path/reviewers.json';

  /// Every change to who reviews the galley (D50), oldest first; null before the first, when
  /// its owner has named nobody, which is not the same as having named and removed everyone.
  ///
  /// Appended to, never changed: a reviewer removed is a change, not a name erased.
  List<ReviewerChange>? reviewerChanges() {
    final f = File(_reviewersFile);
    if (!f.existsSync()) return null;
    return _read(f, (json, context) {
      if (json is! List<Object?>) throw FormatException('$context: expected a list');
      return [for (final (i, c) in json.indexed) ReviewerChange.fromJson(c, '$context[$i]')];
    });
  }

  /// Writes every change to who reviews the galley.
  void saveReviewerChanges(List<ReviewerChange> changes) =>
      _write(_reviewersFile, [for (final c in changes) c.toJson()]);

  /// `.galley/changed`: rewritten by every write `galley changes` reports, a mark, a finished
  /// round's placements or a verdict, so an agent's waker can watch one file and call
  /// `changes --since` only when it moves (DESIGN D41).
  String get changedPath => '$path/changed';

  /// Rewrites [changedPath] with the time, whole, by a rename: its modification time moves, and
  /// so does what it holds, for a watcher that compares either. Rejected: a counter read and
  /// incremented, which a damaged file would stop or reset; and a signal from the commands,
  /// which a write through `galley serve` or a library caller would skip.
  void _signal() {
    final tmp = File('$changedPath.tmp');
    tmp.writeAsStringSync('${DateTime.now().toUtc().toIso8601String()}\n');
    tmp.renameSync(changedPath);
  }

  /// Writes [json] to [path] whole or not at all: a reader never sees half a file.
  static void _write(String path, Object json) {
    final tmp = File('$path.tmp')..parent.createSync(recursive: true);
    tmp.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(json));
    tmp.renameSync(path);
  }

  /// [f] decoded and read by [parse], with the file's path as the context of what it says.
  static T _read<T>(File f, T Function(Object? json, String context) parse) {
    try {
      return parse(_decode(f), f.path);
    } on FormatException catch (e) {
      throw Refused.damaged('the galley does not hold together: ${e.message}');
    }
  }

  static Object? _decode(File f) {
    try {
      return jsonDecode(f.readAsStringSync());
    } on FormatException catch (e) {
      throw FormatException('${f.path}: not JSON (${e.message})');
    }
  }
}

final class _DirectoryFiles implements RoundFiles {
  _DirectoryFiles(this.root);
  final String root;

  @override
  Future<Object?> json(String path) async {
    final f = File('$root/$path');
    if (!f.existsSync()) throw RoundFileMissing(path);
    return GalleyDirectory._decode(f);
  }
}
