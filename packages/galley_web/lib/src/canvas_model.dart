import 'package:galley_core/galley_core.dart';
import 'package:material_ui/material_ui.dart';

import 'board.dart';
import 'frame_images.dart';

/// What the canvas shows, and what a reviewer does on it, apart from how it is drawn.
///
/// The latest round is shown: it is the one marks are raised on (`galley serve` raises on it),
/// and the one the last answers were checked against. A mark last placed in an earlier round,
/// or on no widget of this one, is listed with why, never left off (DESIGN: an unknown is never
/// nothing).
final class CanvasModel extends ChangeNotifier {
  /// A canvas over [api], acting as [reviewer] (who marks are raised by).
  CanvasModel(this.api, {String reviewer = '', DateTime Function()? now, FrameImages? images})
    : _reviewer = reviewer.trim(),
      signedIn = null,
      _now = now ?? DateTime.now,
      images = images ?? FrameImages();

  /// A canvas over a galley on a server, acting as the member [signedIn] is: the reviewer is
  /// their alias, and is not changed here.
  CanvasModel.signedIn(
    this.api,
    SignedIn this.signedIn, {
    DateTime Function()? now,
    FrameImages? images,
  }) : _reviewer = signedIn.alias,
       _now = now ?? DateTime.now,
       images = images ?? FrameImages();

  /// Where rounds and marks come from.
  final Galley api;

  /// What fetches the frames' images, for the whole canvas.
  final FrameImages images;

  /// Who is signed in, on a galley on a server; null on `galley serve`'s, where the reviewer
  /// says who they are.
  ///
  /// The server keeps who wrote a mark or event by their account, and reads it back as their
  /// alias (DESIGN D15); a `by` that is not the alias is refused (ServerGalley.raise). Rejected:
  /// a name field here, whose every other value would be refused.
  final SignedIn? signedIn;

  final DateTime Function() _now;

  /// What there is to show: nothing yet, a refusal, or a round.
  CanvasState get state => _state;
  CanvasState _state = const Loading();

  /// Who is reviewing: the `by` of every mark raised and every event recorded here. Empty until
  /// the reviewer says.
  String get reviewer => _reviewer;
  String _reviewer;
  set reviewer(String name) {
    if (signedIn != null) {
      throw StateError('the reviewer is the member signed in, ${signedIn!.alias}');
    }
    final next = name.trim();
    // A visit is another reviewer's once the name changes, so what was said is not kept; the
    // field asks again when the name is given (Enter), not on every keystroke of it.
    if (next != _reviewer) _since = const SinceUnasked();
    _reviewer = next;
    notifyListeners();
  }

  /// What changed in the round shown since the reviewer last opened one (DESIGN D17).
  Since get since => _since;
  Since _since = const SinceUnasked();

  /// How [frame] of the round shown compares with the round the reviewer opened before, or
  /// null when that is not known yet ([since] says why).
  FrameChange? changeOf(FrameKey frame) => switch (_since) {
    ChangesSince(:final byFrame) => byFrame[frame],
    _ => null,
  };

  /// Records that the reviewer opened the round shown, and reads what changed since the round
  /// they opened before it. [load] does this when the reviewer is known; a typed name does it
  /// when it is given.
  ///
  /// Recorded when the round is shown, not when the reviewer acts: opening it is what makes
  /// its frames seen. Rejected: recording on the first mark or verify, which would show a
  /// reviewer who only looked the same changes again on every visit.
  Future<void> visit() async {
    final shown = _state;
    final by = _reviewer;
    if (shown is! Shown) return;
    if (by.isEmpty) {
      _since = const SinceUnasked();
      return notifyListeners();
    }
    _since = const SinceAsking();
    notifyListeners();
    Since since;
    try {
      since = switch (await api.opened(shown.n, by: by)) {
        null => const FirstVisit(),
        final m => await _inRound(
          m,
          (before) => ChangesSince(
            m,
            changesSince(before.frames, shown.round.frames, sinceN: m, shownN: shown.n),
          ),
          SinceUnknown.new,
        ),
      };
    } on Refused catch (e) {
      since = SinceUnknown(e.message);
    } on FormatException catch (e) {
      since = SinceUnknown('the galley sent what does not read: ${e.message}');
    }
    _said(by, shown, since);
  }

  // What was found is said only while it is still about who is reviewing and the round shown:
  // a name changed or a reload while the galley was asked makes it someone else's answer.
  void _said(String by, Shown asked, Since since) {
    final now = _state;
    if (by != _reviewer || now is! Shown || now.n != asked.n) return;
    _since = since;
    notifyListeners();
  }

  /// The mark whose thread is open, or null.
  String? get selected => _selected;
  String? _selected;

  /// How many times a thread was asked open ([select] with a mark), the one open included.
  ///
  /// On a phone the panel opens for each ask: a tap on the pin of the comment already open,
  /// once its "Show on board" has shown the board, asks to read it again. Rejected: opening the
  /// panel when [selected] changes, as it did, which left that tap doing nothing on the first
  /// adopter; and closing and reopening in [select], which would notify a closed thread first.
  int get opened => _opened;
  int _opened = 0;

  /// Opens [id]'s thread, or closes it with null.
  void select(String? id) {
    if (id == null) {
      _selected = null;
    } else {
      _open(id);
    }
    notifyListeners();
  }

  /// Opens [id]'s thread, counted in [opened]; the caller notifies.
  void _open(String id) {
    _selected = id;
    _opened++;
  }

  /// The selected mark, or null.
  PlacedMark? get selectedMark => switch ((_state, _selected)) {
    (final Shown s, final id?) => s.marks.where((m) => m.mark.id == id).firstOrNull,
    _ => null,
  };

  /// Reads the latest round and every mark.
  Future<void> load() async {
    _state = const Loading();
    _feature = const FeatureNone();
    _onlyFeature = false;
    _against = null;
    _finished = const [];
    notifyListeners();
    try {
      final rounds = await api.rounds();
      _finished = List.unmodifiable(rounds);
      if (rounds.isEmpty) {
        _state = Unavailable(
          'This galley has no rounds yet. Its owner makes one with '
          '${signedIn == null ? '`galley pack`' : '`galley push`'} in the app.',
        );
      } else {
        final n = rounds.last;
        final round = await api.round(n);
        _state = Shown(n, round, Board.of(round.frames), await api.marks());
      }
      notifyListeners();
      await _readReview();
      await _readFeature();
      if (_reviewer.isNotEmpty) await visit();
      return;
    } on Refused catch (e) {
      _state = Unavailable(e.message);
    } on FormatException catch (e) {
      _state = Unavailable('The galley sent something the canvas cannot read: ${e.message}');
    }
    notifyListeners();
  }

  /// What the reviewers said of the rounds (DESIGN D34): whether the round shown is approved,
  /// and each reviewer's newest verdict on it. Read after the round, apart from it, so a
  /// galley that cannot say still shows its round, and says why it cannot ([ReviewUnknown]).
  RoundReview get review => _review;
  RoundReview _review = const ReviewUnread();

  /// Reads every verdict into [review], while the round shown is the one read for.
  Future<void> _readReview() async {
    final shown = _state;
    if (shown is! Shown) return;
    _review = const ReviewReading();
    notifyListeners();
    RoundReview review;
    try {
      review = ReviewRead(Approvals.of(await api.verdicts()), await _reviewers());
    } on Refused catch (e) {
      review = ReviewUnknown(e.message);
    } on FormatException catch (e) {
      review = ReviewUnknown('the galley sent what does not read: ${e.message}');
    }
    // A reload while the galley was asked makes it another round's answer.
    if (_state case Shown(:final n) when n == shown.n) {
      _review = review;
      notifyListeners();
    }
  }

  /// Who may give a verdict (DESIGN D36), or why that is not known. Unknown when it does not
  /// read, rather than the verdicts not read with it: what was said stands without knowing who
  /// else could say it. Rejected: an empty list on a refusal, which reads as nobody waited on.
  Future<Recorded<List<String>>> _reviewers() async {
    try {
      return await api.reviewers();
    } on Refused catch (e) {
      return Unrecorded(e.message);
    } on FormatException catch (e) {
      return Unrecorded('the galley sent what does not read: ${e.message}');
    }
  }

  /// What the feature of the round shown touched (DESIGN D37): its frames compared with the
  /// round it is based on ([featureBase]), or why they are not.
  FeatureView get feature => _feature;
  FeatureView _feature = const FeatureNone();

  /// Whether the board shows only the frames the feature touched ([FeatureCompared.touched]).
  /// Off until the reviewer turns it on, and off again for each round read: the board a
  /// reviewer opens is the whole round, as it was before D37, so a frame the feature did not
  /// touch is never hidden from someone who did not ask.
  bool get onlyFeature => _onlyFeature;
  bool _onlyFeature = false;
  set onlyFeature(bool only) {
    if (only && _feature is! FeatureCompared) {
      throw StateError('only the frames a feature touched are shown once they are known');
    }
    _onlyFeature = only;
    notifyListeners();
  }

  /// The finished rounds before the round shown, newest first: the rounds its feature's round
  /// may be compared with instead ([compareWith]). Empty while no round is shown.
  ///
  /// Every one, the feature's own rounds too, as they were when the round shown was read:
  /// "what changed since its last round" is a question the base declines by default
  /// ([featureBase]) and a reviewer may still ask.
  List<int> get earlier => switch (_state) {
    Shown(:final n) => [
      for (final r in _finished.reversed)
        if (r < n) r,
    ],
    _ => const [],
  };
  List<int> _finished = const [];

  /// The round a reviewer chose to compare the feature's round with ([ChosenRound]), or null
  /// while it is compared with its base. Null again for each round read.
  int? get comparedWith => _against;
  int? _against;

  /// Compares the round shown's feature with round [n] of [earlier], or with its base again
  /// when [n] is null (DESIGN D37), and reads what it touched against that.
  ///
  /// Shows every frame again: the frames a feature touched against another round are other
  /// frames, and a board that changed what it hides without being asked would hide a frame
  /// from someone who did not ask, as [onlyFeature] promises it never does. Not kept in the
  /// address or across a reload: a link opens the round as the rule compares it, the same for
  /// everyone who follows it.
  Future<void> compareWith(int? n) async {
    if (n != null && !earlier.contains(n)) {
      throw ArgumentError.value(n, 'n', 'not a finished round before the round shown');
    }
    _against = n;
    _onlyFeature = false;
    await _readFeature();
  }

  /// The board as it is drawn: the round's, or the frames its feature touched while
  /// [onlyFeature] is on. Null while no round is shown.
  ///
  /// Only the drawing is filtered. [Shown.board] stays the whole round's, so a comment on a
  /// frame left out is still named by its column, and the Changes tab still counts the round.
  Board? get board => switch ((_state, _feature)) {
    (Shown(), FeatureCompared(:final board)) when _onlyFeature => board,
    (Shown(:final board), _) => board,
    _ => null,
  };

  /// Reads which round the round shown's feature is compared with, and compares them, while
  /// the round shown is the one read for, and the round chosen to compare with ([comparedWith])
  /// is the one read against. A round with no feature has nothing to read.
  ///
  /// After the verdicts: the base is the newest approved round ([featureBase]), so a galley
  /// whose verdicts were not read cannot say which, and says so rather than compare with an
  /// older round as if none were approved.
  Future<void> _readFeature() async {
    final shown = _state;
    if (shown is! Shown) return;
    final name = shown.round.feature?.name;
    if (name == null) return;
    final against = _against;
    _feature = const FeatureReading();
    notifyListeners();
    FeatureView view;
    switch (_review) {
      case ReviewRead(:final approvals):
        // The rounds are read one after another, so the one that failed is the last asked.
        // A feature is asked of the galley alone, not kept: only the base is read whole.
        int? asked;
        Future<StoredRound> read(int n) => _roundAt(asked = n);
        Future<RoundFeature?> featureOf(int n) => api.feature(asked = n);
        try {
          final touched = await featureTouched(
            await api.rounds(),
            approvals,
            shownN: shown.n,
            shown: shown.round,
            featureOf: featureOf,
            read: read,
            against: against,
          );
          view = switch (touched) {
            null => const FeatureNone(),
            final t => FeatureCompared(t, shown.round.frames),
          };
        } on Refused catch (e) {
          // Read again next time, as [_inRound] does: a refusal may pass.
          _rounds.remove(asked)?.ignore();
          view = FeatureUnknown(e.message);
        } on FormatException catch (e) {
          _rounds.remove(asked)?.ignore();
          view = FeatureUnknown('the galley sent what does not read: ${e.message}');
        }
      case ReviewUnknown(:final why):
        view = FeatureUnknown(
          'the verdicts were not read, so the approved round is not known: $why',
        );
      case ReviewUnread() || ReviewReading():
        return;
    }
    // A round chosen while this one was read makes it the answer to another question.
    if (_state case Shown(:final n) when n == shown.n && _against == against) {
      _feature = view;
      notifyListeners();
    }
  }

  /// Gives the reviewer's verdict [kind] on the round shown, saying [note], and reads every
  /// verdict again. Returns why not, or null when it was kept.
  ///
  /// Only on the round shown, which is the newest finished: the galley refuses one on any
  /// other ([verdictRefusal]), and a round pushed since the canvas loaded is refused as a
  /// conflict, in the galley's words. Read again rather than added here, so a verdict another
  /// reviewer gave meanwhile is shown with it. On a server only a reviewer gives one, and the
  /// owner who pushed the round is refused in the server's words. Rejected: hiding the buttons
  /// from the owner, which the canvas cannot tell apart from a reviewer before it asks.
  Future<String?> giveVerdict(VerdictKind kind, {String note = ''}) async {
    final shown = _state;
    if (shown is! Shown) return 'There is no round shown to give a verdict on.';
    if (_reviewer.isEmpty) return 'Say who you are first: a verdict is kept as whose it was.';
    try {
      await api.giveVerdict(round: shown.n, kind: kind, by: _reviewer, note: note);
    } on Refused catch (e) {
      return e.message;
    } on ArgumentError catch (e) {
      return '${e.message}';
    }
    await _readReview();
    return null;
  }

  /// Raises a mark on [node] of [frame], pinned at [at], and opens its thread. Returns why not,
  /// or null when it was raised.
  Future<String?> raise({
    required FrameKey frame,
    required WidgetNode node,
    required ({double x, double y}) at,
    required String note,
  }) => _act(() async {
    final raised = await api.raise(
      frame: frame,
      target: AtNode(node.indexPath, at: at),
      note: note,
      by: _reviewer,
    );
    _open(raised.mark.id);
  });

  /// Whether [m] may be pinned again (DESIGN D24): a comment not closed that is not drawn in
  /// the round shown, the newest finished, which is the one a pin is taken in. The reviewer must
  /// have said who they are, as for every event.
  ///
  /// Not offered on a comment drawn here: one drawn in the wrong place is moved through the
  /// compare, not from the list. Rejected: offering it on every comment, which put "Pin again"
  /// under every comment whose pin was right.
  bool offersPin(PlacedMark m) =>
      _reviewer.isNotEmpty &&
      !m.mark.status.isFinal &&
      switch (_state) {
        final Shown s => s.notDrawn(m) != null,
        _ => false,
      };

  /// Pins mark [id] again on [node] of [frame] in the round shown, at [at], and keeps its
  /// thread open. Returns why not, or null when it was pinned.
  ///
  /// The event is built from the round already read ([repinTarget]), and refused there in the
  /// core's words before anything is sent; the galley judges it again ([repinRefusal]).
  Future<String?> repin(
    String id, {
    required FrameKey frame,
    required WidgetNode node,
    required ({double x, double y}) at,
  }) => _act(() async {
    final shown = _state;
    if (shown is! Shown) throw const Refused.conflict('there is no round shown to pin it in');
    final (:event, node: _) = repinTarget(
      shown.round.round,
      shown.n,
      frame: frame,
      target: AtNode(node.indexPath, at: at),
      by: _reviewer,
    );
    await api.record(id, event);
    _selected = id;
  });

  /// Keeps [place] on [frame] of the round shown as a place the reviewer tried and the preview
  /// had nowhere to go from (DESIGN D22). Returns why not, or null when it was kept or was
  /// already.
  ///
  /// Sent once a place, however often it is tapped: a place this canvas sent already, or is
  /// sending, is not sent again, by the core's own rule ([withTried]). The galley keeps it once
  /// too, so this only spares the requests: 50 taps on a dead button are one request, not 50
  /// answered "kept already". A place refused is forgotten here, so the next tap sends it
  /// again. Nothing is sent before the reviewer says who they are: a place is kept as one
  /// reviewer's, and the owner reads who expected what. Rejected: keeping it as nobody's,
  /// which would make every unnamed reviewer one.
  Future<String?> tried(FrameKey frame, TriedPlace place) async {
    final shown = _state;
    if (shown is! Shown) return 'There is no round shown to have tried it on.';
    if (_reviewer.isEmpty) return 'Say who you are first: a place tried is kept as whose it was.';
    final Tried tried;
    try {
      tried = Tried(round: shown.n, frame: frame, place: place, by: _reviewer);
    } on ArgumentError catch (e) {
      return '${e.message}';
    }
    final next = withTried(_tried, tried);
    if (identical(next, _tried)) return null;
    _tried = next;
    try {
      await api.tried(tried);
      return null;
    } on Refused catch (e) {
      _tried = [
        for (final t in _tried)
          if (!identical(t, tried)) t,
      ];
      return e.message;
    }
  }

  /// The places [tried] sent, or is sending.
  List<Tried> _tried = const [];

  /// Records the event [event] builds on [mark]. Returns why not, or null when it was
  /// recorded. The galley gives the time ([Galley.record]).
  ///
  /// A mark taken from [queue] opens the next one in it, or the list when it was the last: a
  /// reviewer works through what waits on them without going back between each.
  Future<String?> record(Mark mark, MarkEvent Function(DateTime at) event) {
    final queued = queue.any((m) => m.mark.id == mark.id);
    return _act(
      () => api.record(mark.id, event),
      then: () {
        if (!queued) return;
        switch (queue.firstOrNull) {
          case final next?:
            _open(next.mark.id);
          case null:
            _selected = null;
        }
      },
    );
  }

  /// What waits on the reviewer: the marks they raised that were answered, oldest answer
  /// first, so the one waiting longest is checked first. Empty until the reviewer says who
  /// they are (a hand-written mark naming nobody is nobody's), or while no round is shown.
  ///
  /// Only their own marks: anyone may verify an answer (MarkEvent.apply), but the person who
  /// raised a mark is the one who knows what they meant. Rejected: every answered mark, which
  /// in a galley of three reviewers would put two thirds of the queue in front of someone who
  /// cannot say whether it is what was asked for.
  List<PlacedMark> get queue {
    final shown = _state;
    if (shown is! Shown || _reviewer.isEmpty) return const [];
    return [
      for (final m in shown.marks)
        if (m.mark.status == MarkStatus.answered && m.mark.by == _reviewer) m,
    ]..sort((a, b) => _answeredAt(a.mark).compareTo(_answeredAt(b.mark)));
  }

  static DateTime _answeredAt(Mark m) => m.history.whereType<Answered>().last.at;

  /// The frame [m] was raised on, as it was then: what the reviewer marked, to check the answer
  /// against. Each round is read once, however many marks were raised on it.
  Future<Before> before(PlacedMark m) async {
    final n = m.raisedIn;
    if (n == null) return const BeforeUnknown('the round it was raised on is not recorded');
    return _inRound(n, (round) {
      final frame = round.round.frame(m.mark.frame);
      if (frame == null) return BeforeUnknown('round $n has no frame ${m.mark.frame}');
      return BeforeIn(n, frame.record);
    }, BeforeUnknown.new);
  }

  /// What [read] makes of round [n], or what [unknown] makes of why it was not read. A round
  /// not read is read again next time: a refusal may pass, and a file cut short may not be.
  Future<T> _inRound<T>(
    int n,
    T Function(StoredRound round) read,
    T Function(String why) unknown,
  ) async {
    try {
      return read(await _roundAt(n));
    } on Refused catch (e) {
      _rounds.remove(n)?.ignore();
      return unknown('round $n was not read: ${e.message}');
    } on FormatException catch (e) {
      _rounds.remove(n)?.ignore();
      return unknown('round $n does not read: ${e.message}');
    }
  }

  /// Round [n]: the one shown, or read once however many marks and visits ask for it.
  Future<StoredRound> _roundAt(int n) async => switch (_state) {
    Shown(n: final shown, :final round) when shown == n => round,
    _ => await (_rounds[n] ??= api.round(n)),
  };

  final _rounds = <int, Future<StoredRound>>{};

  /// Verified by the reviewer: what [record] takes for "looks right".
  MarkEvent Function(DateTime at) verified() =>
      (at) => Verified(by: _reviewer, at: at);

  /// Reopened by the reviewer, saying [note].
  MarkEvent Function(DateTime at) reopened(String note) =>
      (at) => Reopened(note, by: _reviewer, at: at);

  /// Withdrawn by the reviewer, saying [note].
  MarkEvent Function(DateTime at) withdrawn(String note) =>
      (at) => Withdrawn(note, by: _reviewer, at: at);

  /// Whether the reviewer may [review] [mark] now, by the core's own rule ([MarkEvent.apply]),
  /// which the backend checks again: so a button the canvas offers is one the backend takes.
  ///
  /// It is asked before the reviewer has written a note, and a reopen or withdrawal refuses an
  /// empty one, so the event is built with a stand-in note. [MarkEvent.apply] reads only the
  /// status, who raised the mark and who acts. Rejected: a second copy of those rules here,
  /// which would drift from the backend's the first time either changed.
  bool offers(Mark mark, Review review) {
    if (_reviewer.isEmpty) return false;
    const note = 'offered';
    final event = switch (review) {
      Review.verify => verified(),
      Review.reopen => reopened(note),
      Review.withdraw => withdrawn(note),
    }(_now().toUtc());
    return event.apply(mark.status, raisedBy: mark.by) != null;
  }

  Future<String?> _act(Future<void> Function() action, {void Function()? then}) async {
    if (_reviewer.isEmpty) {
      return 'Say who you are first: a mark and its thread name who said what.';
    }
    try {
      await action();
    } on Refused catch (e) {
      return e.message;
    } on ArgumentError catch (e) {
      return '${e.message}';
    }
    await _refreshMarks(then);
    return null;
  }

  Future<void> _refreshMarks(void Function()? then) async {
    if (_state case final Shown s) {
      try {
        _state = s.withMarks(await api.marks());
        then?.call();
      } on Refused catch (e) {
        _state = Unavailable(e.message);
      }
      notifyListeners();
    }
  }
}

/// What a reviewer can do to a mark from its thread. Answering is the app's, from `galley
/// answer`, so it is not here.
enum Review {
  /// The answer looks right.
  verify,

  /// The answer does not fix it.
  reopen,

  /// Taking back one's own mark.
  withdraw,
}

/// What the canvas has to show.
sealed class CanvasState {
  const CanvasState();
}

/// Still reading.
final class Loading extends CanvasState {
  /// Reading.
  const Loading();
}

/// Nothing can be shown, and [message] says why: the galley refused, or sent what does not read.
final class Unavailable extends CanvasState {
  /// Unavailable, because of [message].
  const Unavailable(this.message);

  /// Why.
  final String message;
}

/// Round [n] on [board], with every mark.
final class Shown extends CanvasState {
  /// A round shown.
  Shown(this.n, this.round, this.board, GalleyMarks marks)
    : marks = marks.placed,
      damaged = marks.damaged;

  /// Which round.
  final int n;

  /// The round as read.
  final StoredRound round;

  /// Where its frames are.
  final Board board;

  /// Every mark, wherever it was last placed.
  final List<PlacedMark> marks;

  /// The marks the galley holds and could not read: listed with why, never left out, so a
  /// reviewer does not take a mark that does not read for a mark that was never raised.
  final List<DamagedMark> damaged;

  /// The marks drawn on [frame]: placed in this round, on a widget there.
  List<PlacedMark> pinnedOn(FrameKey frame) => [
    for (final m in marks)
      if (m.round == n && m.carried.frame == frame && m.carried.pin != null) m,
  ];

  /// Why [m] is not drawn on this round, or null when it is.
  String? notDrawn(PlacedMark m) => switch (m) {
    PlacedMark(round: null) => 'not placed in any round yet',
    PlacedMark(:final round?) when round != n => 'last placed in round $round, not this one',
    PlacedMark(carried: Carried(placement: Unplaced(:final reason))) => 'unplaced: $reason',
    PlacedMark(carried: Carried(placement: Reanchored(result: Lost()))) =>
      'lost: its widget was not found in this round',
    PlacedMark(carried: Carried(placement: Retired())) => 'retired: this round has no such frame',
    _ => null,
  };

  /// The same round with [marks] as they are now.
  Shown withMarks(GalleyMarks marks) => Shown(n, round, board, marks);
}

/// What the reviewers said of the rounds (DESIGN D34), or why that is not known.
sealed class RoundReview {
  const RoundReview();
}

/// Not read: no round is shown.
final class ReviewUnread extends RoundReview {
  /// Not read.
  const ReviewUnread();
}

/// Being read.
final class ReviewReading extends RoundReview {
  /// Reading.
  const ReviewReading();
}

/// Every verdict, as [approvals] adds them up, and who may give one.
final class ReviewRead extends RoundReview {
  /// Read.
  const ReviewRead(this.approvals, this.reviewers);

  /// Each reviewer's newest word on each round, and which rounds that leaves approved.
  final Approvals approvals;

  /// The galley's reviewers (DESIGN D36), or why they are not known.
  final Recorded<List<String>> reviewers;
}

/// Not known, because of [why]: never shown as "nobody has said".
final class ReviewUnknown extends RoundReview {
  /// Unknown, because of [why].
  const ReviewUnknown(this.why);

  /// Why.
  final String why;
}

/// What the feature of the round shown touched (DESIGN D37), or why that is not known.
sealed class FeatureView {
  const FeatureView();
}

/// Nothing to compare: no round is shown, or the round shown names no feature.
final class FeatureNone extends FeatureView {
  /// None.
  const FeatureNone();
}

/// Being read.
final class FeatureReading extends FeatureView {
  /// Reading.
  const FeatureReading();
}

/// What the feature of the round shown touched ([touched]), and the [board] of those frames.
final class FeatureCompared extends FeatureView {
  /// [touched], of the round shown's [frames].
  factory FeatureCompared(FeatureTouched touched, List<RoundFrame> frames) {
    final keys = touched.touched.toSet();
    final ofIt = [
      for (final f in frames)
        if (keys.contains(f.record.key)) f,
    ];
    return FeatureCompared._(
      touched,
      ofIt,
      narrows: ofIt.isNotEmpty && ofIt.length < frames.length,
    );
  }

  FeatureCompared._(this.touched, List<RoundFrame> frames, {required this.narrows})
    : board = Board.of(frames);

  /// Every frame compared with the base round, and which the feature touched.
  final FeatureTouched touched;

  /// The frames the feature touched, laid out as the round's board lays them out.
  final Board board;

  /// Whether showing only [board] would show fewer frames than the round, and more than none.
  /// Offering "Show only the 12 frames it touched" when the round has those 12 frames and no
  /// other is a switch that changes nothing, reported by the first adopter, whose feature
  /// touched every frame of its round.
  final bool narrows;
}

/// Not known, because of [why]: never shown as "the feature touched nothing".
final class FeatureUnknown extends FeatureView {
  /// Unknown, because of [why].
  const FeatureUnknown(this.why);

  /// Why.
  final String why;
}

/// The frame a mark was raised on, as it was then, or why it cannot be shown.
sealed class Before {
  const Before();
}

/// Raised on [record]'s frame in round [n].
final class BeforeIn extends Before {
  /// In round [n], as [record] kept it.
  const BeforeIn(this.n, this.record);

  /// The round.
  final int n;

  /// The frame there.
  final FrameRecord record;
}

/// Not shown, because of [why]: said, so an empty box is never read as "nothing was there".
final class BeforeUnknown extends Before {
  /// Unknown, because of [why].
  const BeforeUnknown(this.why);

  /// Why.
  final String why;
}

/// What changed since the reviewer's last visit, or why that is not said.
sealed class Since {
  const Since();
}

/// Not asked: the reviewer has not said who they are, or no round is shown.
final class SinceUnasked extends Since {
  /// Not asked.
  const SinceUnasked();
}

/// Being asked.
final class SinceAsking extends Since {
  /// Asking.
  const SinceAsking();
}

/// The reviewer had opened no round before: every frame is new to them.
final class FirstVisit extends Since {
  /// A first visit.
  const FirstVisit();
}

/// Every frame of the round shown as it compares with round [n], the one the reviewer opened
/// before it: [changes], in the order [changesSince] gives them.
final class ChangesSince extends Since {
  /// [changes] since round [n].
  ChangesSince(this.n, this.changes) : byFrame = {for (final c in changes) c.key: c};

  /// The round opened before.
  final int n;

  /// One per frame of either round.
  final List<FrameChange> changes;

  /// [changes] by frame.
  final Map<FrameKey, FrameChange> byFrame;
}

/// Not said, because of [why]: never shown as "nothing changed".
final class SinceUnknown extends Since {
  /// Unknown, because of [why].
  const SinceUnknown(this.why);

  /// Why.
  final String why;
}

/// The member a canvas on a server acts as, and how they sign out.
final class SignedIn {
  /// [alias], signed in as [email], the galley's owner when [owns]; [signOut] ends the session
  /// on this browser.
  const SignedIn({
    required this.email,
    required this.alias,
    required this.signOut,
    this.owns = false,
  });

  /// What they signed in with.
  final String email;

  /// What the galley signs their marks and events with.
  final String alias;

  /// Whether they own the galley. An owner gives no verdict: a round is approved by its
  /// reviewers (DESIGN D34), and the server refuses an owner's.
  final bool owns;

  /// Forgets the session on this browser and goes back to signing in.
  final void Function() signOut;
}
