import 'dart:io';

import 'package:galley_core/galley_core.dart';

import 'galley_directory.dart';

/// A [Galley] on this machine, in `.galley/` (D12). The `galley` commands and `galley serve`
/// both call this, so a mark raised from the canvas is the same as one raised from the command
/// line.
final class LocalGalley implements Galley {
  /// The galley in [directory] of the app whose git repository is at [repository], with [now]
  /// for event times and [newId] for new marks.
  LocalGalley(this.directory, {required this.repository, required this.now, required this.newId});

  /// Where the galley is kept.
  final GalleyDirectory directory;

  /// The app's git repository, where a fix's commit must be.
  final String repository;

  /// The time an event is recorded at.
  final DateTime Function() now;

  /// A new mark's id.
  final String Function() newId;

  @override
  Future<List<int>> rounds() async => directory.rounds();

  @override
  Future<StoredRound> round(int n) => directory.readRound(n);

  @override
  Future<RoundFeature?> feature(int n) => directory.readFeature(n);

  @override
  FileAt file(int n, String path) => FileAt(Uri.file(_absolute('${directory.roundPath(n)}/$path')));

  @override
  Future<GalleyMarks> marks() async => GalleyMarks(directory.lastPlaced());

  /// The latest finished round. Refused when there is none.
  int latestRound() {
    final rounds = directory.rounds();
    if (rounds.isEmpty) {
      throw Refused.conflict('${directory.path} has no rounds yet: run `galley pack`');
    }
    return rounds.last;
  }

  /// Everything is checked before an id is taken or a file written, so a refused mark leaves
  /// no trace.
  @override
  Future<({Mark mark, WidgetNode node, int round})> raise({
    required FrameKey frame,
    required PinTarget target,
    required String note,
    required String by,
  }) async {
    while (true) {
      final raised = await directory.locked(() async {
        final n = latestRound();
        // A round with no placements yet is one a pack is carrying marks into, or one whose
        // carry died. Into the first, a mark would be written over when the carry lands, so it
        // waits for the carry and goes into the round carried. Into the second, as before.
        if (directory.placements(n) == null && directory.isPacking) return null;
        return _raise(n, frame: frame, target: target, note: note, by: by);
      });
      if (raised != null) return raised;
      await directory.packDone();
    }
  }

  Future<({Mark mark, WidgetNode node, int round})> _raise(
    int n, {
    required FrameKey frame,
    required PinTarget target,
    required String note,
    required String by,
  }) async {
    final (:node, :pin) = raiseTarget(
      (await directory.readRound(n)).round,
      n,
      frame: frame,
      target: target,
      note: note,
      by: by,
    );
    final mark = Mark(
      id: newId(),
      frame: frame,
      anchor: Anchor.of(node),
      pin: pin,
      note: note,
      by: by,
      at: now().toUtc(),
    );
    final placements = directory.placements(n) ?? Placements(const []);
    directory
      ..saveMark(mark)
      ..savePlacements(n, placements.plus([Carried.raised(mark)]));
    return (mark: mark, node: node, round: n);
  }

  /// Refused when there is no such mark, or when its status does not allow the event; and a
  /// [Repinned] as [_judgeRepin] says.
  @override
  Future<Mark> record(String id, MarkEvent Function(DateTime at) event) =>
      directory.locked(() => _record(id, event));

  Future<Mark> _record(String id, MarkEvent Function(DateTime at) event) async {
    final mark = directory.mark(id);
    if (mark == null) throw Refused.missing('no mark "$id" in ${directory.path}');
    final e = event(now().toUtc());
    if (eventRefusal(e) case final why?) throw Refused.invalid(why);
    if (e is Repinned) await _judgeRepin(e);
    final Mark next;
    try {
      next = mark.record(e);
    } on StateError catch (e) {
      // The core says why, in the event's own words: a status that does not allow it, or a
      // withdrawal by someone who did not raise the mark.
      throw Refused.conflict(e.message);
    }
    directory.saveMark(next);
    return next;
  }

  /// Refused as [repinRefusal] says: a pin goes only onto a frame of the newest finished round.
  Future<void> _judgeRepin(Repinned repin) async {
    final newest = directory.rounds().lastOrNull;
    final frames = newest == null
        ? const <FrameKey>[]
        : [for (final f in (await directory.readRound(newest)).frames) f.record.key];
    if (repinRefusal(repin, newest: newest, frames: frames) case final why?) {
      throw Refused.invalid(why);
    }
  }

  /// Refused for a round that has not finished, and for a blank [by]: a visit by nobody is
  /// nobody's to be shown.
  ///
  /// Nothing is written when the visit does not change (a reload), so reading the canvas does
  /// not rewrite the file.
  @override
  Future<int?> opened(int n, {required String by}) => directory.locked(() async {
    final name = by.trim();
    if (name.isEmpty) throw const Refused.invalid('a visit says who opened the round');
    if (!directory.rounds().contains(n)) {
      throw Refused.missing('${directory.path} has no finished round $n');
    }
    final visits = directory.visits();
    final kept = visits[name];
    final next = visitTo(n, kept);
    if (next != kept) directory.saveVisits({...visits, name: next});
    return next.before;
  });

  /// Refused for a round that has not finished, and as [triedRefusal] says. Nothing is
  /// written for a place kept already, so a reviewer tapping it again does not rewrite the file.
  @override
  Future<void> tried(Tried tried) => directory.locked(() async {
    final n = tried.round;
    if (!directory.rounds().contains(n)) {
      throw Refused.missing('${directory.path} has no finished round $n');
    }
    final frames = [for (final f in (await directory.readRound(n)).frames) f.record.key];
    if (triedRefusal(tried, frames) case final why?) throw Refused.invalid(why);
    final kept = directory.tries();
    final next = withTried(kept, tried);
    if (!identical(next, kept)) directory.saveTries(next);
  });

  @override
  Future<List<Tried>> tries() async => directory.tries();

  /// Refused unless [by] is one of the [reviewers] its owner named ([verdictByRefusal], D50).
  /// Refused as [verdictRefusal] says, with the rounds' features read here ([featureOfRound]):
  /// as a conflict when a newer round has been pushed since the reviewer read theirs, which
  /// reading again mends, as the server answers it. The verdict is appended to those kept, with
  /// this galley's time.
  @override
  Future<RoundVerdict> giveVerdict({
    required int round,
    required VerdictKind kind,
    required String by,
    String? note,
    String? via,
  }) async {
    // Stamped under the lock, as every other write is: a verdict stamped before it waited
    // would be stored after a later-stamped write, which `galley changes` reads by time
    // (DESIGN D41).
    return directory.locked(() async {
      final RoundVerdict verdict;
      try {
        verdict = RoundVerdict(
          round: round,
          kind: kind,
          by: by,
          at: now().toUtc(),
          note: note,
          via: via,
        );
      } on ArgumentError catch (e) {
        throw Refused.invalid('a verdict ${e.message}');
      }
      if (verdictByRefusal(verdict.by, await reviewers()) case final why?) {
        throw Refused.invalid(why);
      }
      final finished = directory.rounds();
      final newest = finished.lastOrNull;
      final of = await featureOfRound(round, finished, feature);
      if (verdictRefusal(verdict, newest: newest, feature: of) case final why?) {
        throw round < (newest ?? 0) ? Refused.conflict(why) : Refused.invalid(why);
      }
      directory.saveVerdicts([...directory.verdicts(), verdict]);
      return verdict;
    });
  }

  @override
  Future<List<RoundVerdict>> verdicts() async => directory.verdicts();

  /// The names its owner gave with `galley reviewers --add` and has not removed (D50), sorted.
  /// Unknown until the first is named ([noReviewers]): before then a reviewer was whatever name
  /// was typed (D36), so no list could be told from a list that is short.
  @override
  Future<Recorded<List<String>>> reviewers() async => switch (directory.reviewerChanges()) {
    null => Unrecorded(noReviewers),
    final changes => Known(reviewersAfter(changes)),
  };

  /// Why a galley on this machine whose owner has named no reviewer does not know them.
  static const noReviewers = 'its owner has not named them: run `galley reviewers --add <name>`';

  /// Every change to who reviews the galley, oldest first; empty before the first.
  Future<List<ReviewerChange>> reviewerChanges() async => directory.reviewerChanges() ?? const [];

  /// Records that [by] named each of [add] a reviewer and each of [remove] no longer one, and
  /// returns the reviewers now (D50).
  ///
  /// Refused, with nothing written, when a name is blank, is both added and removed, or is
  /// removed while not a reviewer: a removal that changed nothing would read as one that did.
  /// Adding a reviewer already named records nothing for them, so the list's history holds only
  /// what changed.
  Future<List<String>> changeReviewers({
    required Iterable<String> add,
    required Iterable<String> remove,
    required String by,
  }) => directory.locked(() async {
    final at = now().toUtc();
    final List<ReviewerChange> asked;
    try {
      asked = [
        for (final n in add) ReviewerChange(name: n, added: true, by: by, at: at),
        for (final n in remove) ReviewerChange(name: n, added: false, by: by, at: at),
      ];
    } on ArgumentError catch (e) {
      throw Refused.invalid('a reviewer ${e.message}');
    }
    if (asked.isEmpty) throw const Refused.invalid('name a reviewer to add or remove');
    final adding = {
      for (final c in asked)
        if (c.added) c.name,
    };
    final both = {
      for (final c in asked)
        if (!c.added) c.name,
    }.intersection(adding);
    if (both.isNotEmpty) {
      throw Refused.invalid('${both.join(', ')} cannot be both added and removed');
    }
    final kept = directory.reviewerChanges() ?? const <ReviewerChange>[];
    final named = reviewersAfter(kept);
    final current = named.toSet();
    final notThere = [
      for (final c in asked)
        if (!c.added && !current.contains(c.name)) c.name,
    ];
    if (notThere.isNotEmpty) {
      throw Refused.invalid(
        '${notThere.join(', ')} ${notThere.length == 1 ? 'is' : 'are'} not a reviewer of this '
        'galley${named.isEmpty ? '' : ': ${named.join(', ')}'}',
      );
    }
    final seen = <String>{};
    final once = [
      for (final c in asked)
        if (c.added != current.contains(c.name) && seen.add(c.name)) c,
    ];
    if (once.isNotEmpty) directory.saveReviewerChanges([...kept, ...once]);
    return reviewersAfter([...kept, ...once]);
  });

  /// [path] made absolute with no `.` or `..` in it. `--app` defaults to `.`, and an agent
  /// handed `app/./.galley/...` has a path that works and reads as a mistake.
  static String _absolute(String path) => File(path).absolute.uri.normalizePath().toFilePath();

  /// The full SHA of [given], which must be a commit in [repository].
  ///
  /// Stored in full: a short SHA that is unique today can be ambiguous next year. Checked,
  /// because "fixed in a commit that does not exist" cannot be verified by anyone.
  String fullCommit(String given) {
    final r = Process.runSync('git', [
      'rev-parse',
      '--verify',
      '--quiet',
      '$given^{commit}',
    ], workingDirectory: repository);
    if (r.exitCode != 0) {
      throw Refused.invalid('$given is not a commit in the repository at $repository');
    }
    return '${r.stdout}'.trim();
  }
}
