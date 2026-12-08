import 'package:galley_core/galley_core.dart';
import 'package:galley_server/judge.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

/// What [judge] said: null for [Allowed], else the reason, after "stale: " for a [Stale] write.
/// So every refusal a test expects is also one that is or is not stale.
String? said(Write write) => switch (judge(write)) {
  Allowed() => null,
  Stale(:final why) => 'stale: $why',
  Rejected(:final why) => why,
};

/// A membership as `Member.fromRow` reads it, for an event's writer.
Member member(String alias, MemberRole role) => Member(
  id: 'mb-$alias',
  galley: 'g1',
  user: 'u-$alias',
  alias: alias,
  role: role,
  revoked: false,
);

final sha = 'a' * 64;

/// Round 1 with [frames], as written, and one file.
RoundWrite push0(List<Object?> frames) =>
    RoundWrite(number: 1, frames: frames, manifest: [entry('index.json')], newest: null);
JsonMap entry(String path, [int size = 10]) => {'path': path, 'sha256': sha, 'size': size};

void main() {
  group('a new mark', () {
    MarkWrite raise({
      JsonMap? mark,
      int number = 4,
      bool finished = true,
      int? newest = 4,
      List<String>? frames,
    }) {
      final m = mark ?? markRow('m1');
      return MarkWrite(
        frame: m['frame']! as String,
        anchor: m['anchor'],
        pin: m['pin'],
        note: m['note']! as String,
        round: ServerRound(number: number, finished: finished, frames: frames ?? ['$home']),
        newestFinished: newest,
      );
    }

    test('on a frame of the newest finished round is taken', () {
      expect(said(raise()), isNull);
    });

    test('is refused, saying why, on any other round, frame or note', () {
      expect(
        [
          said(raise(number: 3)),
          said(raise(finished: false, newest: 3)),
          said(raise(frames: ['screen=settings'])),
          said(raise(mark: {...markRow('m1'), 'note': ' '})),
          said(raise(mark: {...markRow('m1'), 'note': 'x' * (maxNoteLength + 1)})),
        ],
        [
          'stale: round 3 is out: round 4 is the newest; reload',
          'round 4 is still being pushed',
          'round 4 has no frame $home',
          'a mark says what is wrong',
          "a mark's note is 4001 characters, more than 4000",
        ],
      );
    });

    test('is refused, naming the field, when its anchor, pin or frame does not read', () {
      expect(
        [
          said(
            raise(
              mark: {
                ...markRow('m1'),
                'pin': {'dx': 1.5, 'dy': 0},
              },
            ),
          ),
          said(
            raise(
              mark: {
                ...markRow('m1'),
                'anchor': {'type': 'X'},
              },
            ),
          ),
          said(raise(mark: {...markRow('m1'), 'frame': 'nope'})),
        ],
        [
          startsWith('mark.pin: dx and dy are fractions in 0..1'),
          startsWith('mark.anchor.path: missing'),
          startsWith('mark.frame: frame key part "nope"'),
        ],
      );
    });
  });

  group('an event', () {
    EventWrite record(
      JsonMap event, {
      String role = 'reviewer',
      String by = 'Rae',
      List<JsonMap> history = const [],
      int? seq,
      ServerRound? newest,
    }) => EventWrite(
      mark: markRow('m1'),
      history: history,
      seq: seq ?? history.length + 1,
      kind: event['kind']! as String,
      answer: event['answer'] as String? ?? '',
      commit: event['commit'] as String? ?? '',
      note: event['note'] as String? ?? '',
      place: event['place'] as String? ?? '',
      writer: member(by, MemberRole.values.byName(role)),
      newestFinished: newest,
    );
    final answered = [eventRow0('answered', answer: 'wont_fix', note: 'by design')];
    final wontFix = {'kind': 'answered', 'answer': 'wont_fix', 'note': 'by design', 'commit': ''};

    test("the mark's history allows is taken, from whoever it allows", () {
      expect(
        [
          said(record(wontFix, role: 'owner', by: 'Owner')),
          said(record({'kind': 'verified'}, history: answered)),
          // The owner may verify their own answer (DESIGN D15).
          said(record({'kind': 'verified'}, role: 'owner', by: 'Owner', history: answered)),
          said(record({'kind': 'reopened', 'note': 'it is not'}, history: answered)),
          said(record({'kind': 'withdrawn', 'note': 'dupe'})),
        ],
        [null, null, null, null, null],
      );
    });

    test('is refused, in the core\'s words, when the history does not allow it', () {
      expect(
        [
          said(record({'kind': 'verified'})),
          said(record(wontFix, role: 'owner', by: 'Owner', history: answered)),
          said(record({'kind': 'withdrawn', 'note': 'mine now'}, by: 'Owner', role: 'owner')),
          said(record({'kind': 'reopened', 'note': ''}, history: answered)),
        ],
        [
          'mark m1 is open, and cannot be verified now',
          'mark m1 is answered, and cannot be answered now',
          'mark m1 was raised by Rae, and only they can withdraw it',
          'event.note: missing, expected a string',
        ],
      );
    });

    test('is taken only as the next in the history, so one judged on a stale one is not', () {
      final verify = {'kind': 'verified'};
      expect(
        [
          said(record(verify, history: answered)),
          said(record(verify, history: answered, seq: 1)),
          said(record(verify, history: answered, seq: 3)),
          said(record(wontFix, role: 'owner', by: 'Owner', seq: 0)),
        ],
        [
          null,
          'stale: event 1 is not next: the mark has 1; reload',
          'stale: event 3 is not next: the mark has 1; reload',
          'stale: event 0 is not next: the mark has 0; reload',
        ],
      );
    });

    test('an answer is refused from a reviewer, and one past the limit from anyone', () {
      expect(said(record(wontFix)), "only the galley's owner answers a mark");
      expect(
        said(record({...wontFix, 'note': 'x' * (maxNoteLength + 1)}, role: 'owner', by: 'O')),
        "an answer's note is 4001 characters, more than 4000",
      );
      expect(
        said(record({'kind': 'answered', 'answer': 'fixed', 'commit': 'nothex'}, role: 'owner')),
        contains('commit'),
      );
    });

    test('is signed as its writer, and refused from someone with no membership', () {
      // Signed as Owner, so Owner may not withdraw what Rae raised.
      expect(
        said(record({'kind': 'withdrawn', 'note': 'dupe'}, by: 'Owner')),
        'mark m1 was raised by Rae, and only they can withdraw it',
      );
      final stranger = EventWrite(
        mark: markRow('m1'),
        history: const [],
        seq: 1,
        kind: 'withdrawn',
        answer: '',
        commit: '',
        note: 'dupe',
        place: '',
        writer: null,
        newestFinished: null,
      );
      expect(said(stranger), 'only a member of the galley writes to its marks');
    });

    group('pinned again (DESIGN D24)', () {
      final menu = FrameKey({'screen': 'menu', 'device': 'pixel7'});
      final round2 = ServerRound(number: 2, finished: true, frames: ['$home', '$menu']);
      JsonMap repin(int round, FrameKey frame) => eventRow(
        Repinned(
          round: round,
          frame: frame,
          anchor: Anchor.fromJson(anchor, 'anchor'),
          pin: const PinOffset(0.25, 1),
          by: 'ignored',
          at: DateTime.utc(2026),
        ),
      );

      test('is taken from any member onto a frame of the newest finished round, and a history '
          'holding it folds', () {
        expect(
          [
            said(record(repin(2, menu), newest: round2)),
            said(record(repin(2, home), by: 'Owner', role: 'owner', newest: round2)),
            said(record(repin(2, menu), by: 'Sam', newest: round2, history: answered)),
          ],
          [null, null, null],
        );
        final held = eventRow0('repinned', by: 'Sam', place: '${repin(2, menu)['place']}');
        expect(said(record({'kind': 'verified'}, history: [...answered, held])), isNull);
      });

      test('is refused off the newest round, off its frames, before any round, on a final mark, '
          'and with a place that does not read', () {
        final verified = [...answered, eventRow0('verified', by: 'Rae')];
        expect(
          [
            said(record(repin(1, menu), newest: round2)),
            said(record(repin(3, menu), newest: round2)),
            said(record(repin(2, FrameKey({'screen': 'gone'})), newest: round2)),
            said(record(repin(1, menu))),
            said(record(repin(2, menu), newest: round2, history: verified)),
            said(record({'kind': 'repinned', 'place': 'not json'}, newest: round2)),
            said(record({'kind': 'repinned', 'place': '[]'}, newest: round2)),
            said(record({'kind': 'repinned'}, newest: round2)),
          ],
          [
            'stale: round 1 is not the newest finished round, 2; pin it in that',
            'round 3 is not the newest finished round, 2; pin it in that',
            'round 2 has no frame screen=gone',
            'the galley has no finished round to pin a mark in',
            'mark m1 is verified, and cannot be pinned again now',
            startsWith('event.place: not JSON'),
            'event.place: expected an object',
            startsWith('event.round: missing'),
          ],
        );
      });
    });

    test('on a mark whose stored history does not fold is refused, naming it', () {
      expect(
        said(record({'kind': 'withdrawn', 'note': 'x'}, history: [eventRow0('verified')])),
        'event.mark.history: mark m1, event 0: is open, and cannot be verified now',
      );
    });
  });

  group('a round', () {
    RoundWrite push(int number, int? newest, [List<JsonMap>? manifest, List<Object?>? frames]) =>
        RoundWrite(
          number: number,
          frames: frames ?? ['$home'],
          manifest: manifest ?? [entry('index.json')],
          newest: newest,
        );

    test('is the next number, from 1', () {
      expect([said(push(1, null)), said(push(5, 4))], [null, null]);
      expect(
        [said(push(2, null)), said(push(4, 4)), said(push(7, 4))],
        [
          'round 2 is not next: the next round is 1',
          'round 4 is not next: the next round is 5',
          'round 7 is not next: the next round is 5',
        ],
      );
    });

    test('lists only safe relative paths, each once, with a SHA-256 and a size in the limit', () {
      final refusals = [
        for (final m in [
          [entry('../escape.png')],
          [entry('/abs.png')],
          [entry('frames//a.png')],
          [entry('frames/./a.png')],
          [entry(r'frames\a.png')],
          [entry('')],
          [entry('a.png'), entry('a.png')],
          [
            {...entry('a.png'), 'sha256': 'A' * 64},
          ],
          [entry('a.png', -1)],
          [entry('a.png', maxFileBytes + 1)],
          [for (var i = 0; i <= maxManifestFiles; i++) entry('f$i')],
        ])
          said(push(1, null, m)),
      ];
      expect(refusals, [
        'round.manifest[0].path: "../escape.png" is not a relative path inside the round',
        'round.manifest[0].path: "/abs.png" is not a relative path inside the round',
        'round.manifest[0].path: "frames//a.png" is not a relative path inside the round',
        'round.manifest[0].path: "frames/./a.png" is not a relative path inside the round',
        'round.manifest[0].path: "frames\\a.png" is not a relative path inside the round',
        'round.manifest[0].path: "" is not a relative path inside the round',
        'round.manifest[1].path: a.png is listed twice',
        'round.manifest[0].sha256: expected 64 lower-case hex digits',
        'round.manifest[0].size: -1 bytes, outside 0 to $maxFileBytes',
        'round.manifest[0].size: ${maxFileBytes + 1} bytes, outside 0 to $maxFileBytes',
        'round.manifest: ${maxManifestFiles + 1} files, more than $maxManifestFiles',
      ]);
      // At the limits, taken.
      expect(
        said(
          push(1, null, [
            entry('frames/a b.png', maxFileBytes),
            for (var i = 1; i < maxManifestFiles; i++) entry('f$i', 0),
          ]),
        ),
        isNull,
      );
    });
  });

  test('a round whose frames do not read is refused, naming the frame', () {
    expect(
      [
        said(push0(['$home', 3])),
        said(push0(['nope'])),
      ],
      ['round.frames[1]: expected a string', startsWith('round.frames[0]: frame key part "nope"')],
    );
  });

  group('a file', () {
    FileWrite upload(
      String path,
      int size, {
      bool finished = false,
      bool filed = false,
      String? sha256,
    }) => FileWrite(
      round: ServerRound(
        number: 2,
        finished: finished,
        manifest: [entry('index.json', 10), entry('frames/a.png', 99)],
      ),
      path: path,
      sha256: sha256 ?? sha,
      size: size,
      filed: filed,
    );

    test('is one the manifest lists, at its size, not yet uploaded, before the finish', () {
      expect(said(upload('frames/a.png', 99)), isNull);
      expect(
        [
          said(upload('frames/b.png', 99)),
          said(upload('frames/a.png', 98)),
          said(upload('frames/a.png', 99, filed: true)),
          said(upload('frames/a.png', 99, finished: true)),
          said(upload('frames/a.png', 99, sha256: 'b' * 64)),
        ],
        [
          "the round's manifest does not list frames/b.png",
          'frames/a.png is 98 bytes, and the manifest says 99',
          // Stale: a push that stopped while this row was written lists the round's rows again
          // and sends only what is missing (RoundPush).
          'stale: the round already has frames/a.png',
          'the round is finished, and a finished round is not changed',
          'frames/a.png hashes to ${'b' * 64}, and the manifest says $sha',
        ],
      );
    });

    // The judge keeps a manifest it has read with its list, as the server hands it the same
    // list for each of a round's files (GalleyFacts.round). What is kept must not change what
    // is said: each file is judged by its own entry, and a manifest that does not read is
    // refused as often as it is asked.
    test('of one manifest list is judged by its own entry, each time', () {
      final manifest = [entry('index.json', 10), entry('frames/a.png', 99)];
      final round = ServerRound(number: 2, finished: false, manifest: manifest);
      String? put(String path, int size) =>
          said(FileWrite(round: round, path: path, sha256: sha, size: size, filed: false));
      expect(
        [put('index.json', 10), put('frames/a.png', 99), put('index.json', 99), put('x', 1)],
        [
          isNull,
          isNull,
          'index.json is 99 bytes, and the manifest says 10',
          "the round's manifest does not list x",
        ],
      );
    });

    test('of a manifest that does not read is refused each time it is asked', () {
      final bad = ServerRound(
        number: 2,
        finished: false,
        manifest: [entry('index.json', 10), entry('../out.json', 1)],
      );
      final file = FileWrite(round: bad, path: 'index.json', sha256: sha, size: 10, filed: false);
      final refusal = startsWith('round.manifest[1].path: "../out.json"');
      expect([said(file), said(file)], [refusal, refusal]);
    });
  });

  group('the finish', () {
    // Any placement but Raised: which one is the carry's business, not the finish's.
    final retired = {'kind': 'retired'};
    FinishWrite finish({
      List<String> files = const ['index.json', 'frames/a.png'],
      List<JsonMap>? placements,
      List<String> marks = const ['m1', 'm2'],
      bool finished = false,
      List<JsonMap>? manifest,
    }) => FinishWrite(
      round: ServerRound(
        number: 5,
        finished: finished,
        manifest: manifest ?? [entry('index.json'), entry('frames/a.png')],
      ),
      files: files,
      marks: [for (final id in marks) markRow(id)],
      // In the form the round stores them, Placements.toJson's.
      placements: {
        'placements':
            placements ??
            [
              for (final id in marks) {'mark': id, 'placement': retired, 'anchor': anchor},
            ],
      },
    );

    test('is taken with every file uploaded and every earlier mark placed', () {
      expect(said(finish()), isNull);
      expect(said(finish(marks: const [])), isNull, reason: 'a first round places nothing');
    });

    test('is refused, saying what is missing, when a file or a mark is', () {
      expect(
        [
          said(finish(files: ['index.json'])),
          said(
            finish(
              placements: [
                {'mark': 'm1', 'placement': retired, 'anchor': anchor},
              ],
            ),
          ),
          said(finish(finished: true)),
        ],
        [
          'round 5 is missing 1 of its files: frames/a.png',
          'round 5 does not place m2; carry every mark again',
          'round 5 is already finished',
        ],
      );
    });

    test('is refused when a placement names no earlier mark, or says one was raised here', () {
      expect(
        [
          said(
            finish(
              placements: [
                {'mark': 'm1', 'placement': retired, 'anchor': anchor},
                {'mark': 'm2', 'placement': retired, 'anchor': anchor},
                {'mark': 'm9', 'placement': retired, 'anchor': anchor},
              ],
            ),
          ),
          said(
            finish(
              placements: [
                {
                  'mark': 'm1',
                  'placement': {'kind': 'raised'},
                  'anchor': anchor,
                },
                {'mark': 'm2', 'placement': retired, 'anchor': anchor},
              ],
            ),
          ),
        ],
        [
          'finish.placements.placements[2].mark: no mark "m9"',
          'mark m1 was raised on an earlier round, not 5',
        ],
      );
    });

    test('is refused when a placement places a mark twice', () {
      expect(
        said(
          finish(
            placements: [
              {'mark': 'm1', 'placement': retired, 'anchor': anchor},
              {'mark': 'm2', 'placement': retired, 'anchor': anchor},
              {'mark': 'm1', 'placement': retired, 'anchor': anchor},
            ],
          ),
        ),
        'finish.placements.placements: mark "m1" places this mark twice',
      );
    });

    test('names at most three missing files, and how many there are', () {
      String? missing(int count) => said(
        finish(files: const [], manifest: [for (var i = 0; i < count; i++) entry('f$i.png')]),
      );
      expect(
        [missing(3), missing(4), missing(5)],
        [
          'round 5 is missing 3 of its files: f0.png, f1.png, f2.png',
          'round 5 is missing 4 of its files: f0.png, f1.png, f2.png, ...',
          'round 5 is missing 5 of its files: f0.png, f1.png, f2.png, ...',
        ],
      );
    });
  });

  group('an alias', () {
    String? accept(String alias, [List<String> aliases = const ['Owner', 'Sam  Lee']]) =>
        said(MemberWrite(alias: alias, aliases: aliases));

    test("is letters, digits, spaces, '.', '-' or \"'\", 1 to 40 of them", () {
      expect(
        [
          for (final a in ['Rae', 'Zoë', "D'Arcy-Lee Jr.", '王小明', 'a' * 40, 'R2']) accept(a),
        ],
        [null, null, null, null, null, null],
      );
      expect(
        [
          for (final a in [
            '',
            'a' * 41,
            'Rae\n',
            'Rae\u0007',
            '<b>Rae</b>',
            'Rae@x',
            ' Rae',
            'Rae ',
          ])
            accept(a),
        ],
        [
          for (final a in ['', 'a' * 41, 'Rae\n', 'Rae\u0007', '<b>Rae</b>', 'Rae@x'])
            'an alias is 1 to 40 letters, digits, spaces, ".", "-" or "\'": "$a" is not',
          'an alias does not start or end with a space',
          'an alias does not start or end with a space',
        ],
      );
    });

    test("is not another member's, ignoring case and runs of spaces", () {
      expect(
        [accept('owner'), accept('sam lee'), accept('SAM   LEE'), accept('Sam Lees')],
        [
          'a member of this galley is already "owner"',
          'a member of this galley is already "sam lee"',
          'a member of this galley is already "SAM   LEE"',
          null,
        ],
      );
    });
  });

  group('a visit', () {
    String? visit(JsonMap visit, {JsonMap? kept, List<int> finished = const [1, 2, 3]}) => said(
      VisitWrite(
        latest: visit['latest']! as int,
        before: visit['before'] as int?,
        kept: kept == null ? null : Visit.fromJson(kept, 'kept'),
        finished: finished,
      ),
    );

    test('is a first visit, or the round opened after the one kept, to a finished round', () {
      expect(
        [
          visit({'latest': 1}),
          visit({'latest': 3, 'before': 1}, kept: {'latest': 1}),
          visit({'latest': 3, 'before': 2}, kept: {'latest': 2, 'before': 1}),
        ],
        [null, null, null],
      );
    });

    test('is refused, saying why, out of order, to a round not finished, or not newer', () {
      expect(
        [
          visit({'latest': 4}),
          visit({'latest': 2, 'before': 1}),
          visit({'latest': 3}, kept: {'latest': 2}),
          visit({'latest': 3, 'before': 1}, kept: {'latest': 2, 'before': 1}),
          visit({'latest': 2, 'before': 1}, kept: {'latest': 2, 'before': 1}),
          visit({'latest': 2}, kept: {'latest': 3, 'before': 1}),
          visit({'latest': 3, 'before': 3}),
        ],
        [
          'the galley has no finished round 4',
          'a visit to round 2 after none is before none, not 1',
          'a visit to round 3 after round 2 is before 2, not none',
          'a visit to round 3 after round 2 is before 2, not 1',
          'round 2 is no newer than round 2, opened already',
          'round 2 is no newer than round 3, opened already',
          startsWith('visit: '),
        ],
      );
    });
  });

  group('a place tried', () {
    final tried = Tried(
      round: 4,
      frame: home,
      place: const TriedWidget('lib/home.dart:4:9', type: 'Text'),
      by: 'Rae',
    );
    String? tries(
      JsonMap change, {
      bool finished = true,
      List<String>? frames,
      Member? writer,
      bool stranger = false,
    }) => said(
      TriedWrite(
        row: {
          ...triedRow(tried, round: 'r4'),
          ...change,
        },
        round: ServerRound(number: 4, finished: finished, frames: frames ?? ['$home']),
        writer: stranger ? null : writer ?? member('Rae', MemberRole.reviewer),
      ),
    );

    test('is a place the core reads, on a frame of a finished round', () {
      expect(tries(const {}), isNull);
      // A hotspot, and a frame of another device of the screen: the same columns, read alike.
      final hotspot = Tried(
        round: 4,
        frame: home,
        place: TriedHotspot(
          Hotspot(
            id: 'lib/home.dart:7:3#0',
            rect: const LogicalRect(0, 0, 9, 9),
            leads: const StaysHere(),
          ),
        ),
        by: 'Rae',
      );
      expect(tries(triedRow(hotspot, round: 'r4')), isNull);
    });

    test('is refused, saying why, for each way it cannot be', () {
      expect(
        [
          tries(const {}, stranger: true),
          tries(const {}, finished: false),
          tries(const {}, frames: ['screen=menu']),
          tries(const {'screen': 'menu'}),
          tries(const {'place': 'widget lib/other.dart:1:1'}),
          tries(const {'place': 'hotspot lib/home.dart:4:9'}),
          tries(const {'tapped': 'lib/home.dart:4:9'}),
          tries(const {'tapped': <String, Object?>{}}),
          tries(const {'frame': 'nope'}),
          tries({
            'tapped': {'widget': 'x' * maxTriedLength},
            'place': 'widget ${'x' * maxTriedLength}',
          }),
        ],
        [
          'only a member of the galley tries its places',
          'round 4 is still being pushed',
          'round 4 has no frame $home',
          'tried.screen: is not $home\'s screen, home',
          'tried.place: is not what was tapped, widget lib/home.dart:4:9',
          'tried.place: is not what was tapped, widget lib/home.dart:4:9',
          'tried.tapped: expected an object',
          contains('exactly one of "hotspot" and "widget"'),
          startsWith('tried.frame: '),
          startsWith('a place tried is '),
        ],
      );
    });
  });

  group('a verdict (DESIGN D34)', () {
    final given = RoundVerdict(
      round: 3,
      kind: VerdictKind.changesAsked,
      by: 'Rae',
      at: DateTime.utc(2026),
      note: 'the buy button is clipped',
    );
    String? verdict(
      JsonMap change, {
      bool finished = true,
      int? newest = 3,
      Member? writer,
      bool stranger = false,
    }) => said(
      RoundVerdictWrite(
        row: {
          ...verdictRow(given, round: 'r3'),
          ...change,
        },
        round: ServerRound(number: 3, finished: finished, frames: ['$home']),
        newestFinished: newest,
        writer: stranger ? null : writer ?? member('Rae', MemberRole.reviewer),
      ),
    );

    test('is a reviewer\'s, on the newest finished round, with or without a note', () {
      expect(
        [
          verdict(const {}),
          verdict(const {'verdict': 'approved', 'note': ''}),
        ],
        [null, null],
      );
    });

    test('is refused, saying why, for each way it cannot be; stale only on an older round', () {
      expect(
        [
          verdict(const {}, stranger: true),
          verdict(const {}, writer: member('Owner', MemberRole.owner)),
          verdict(const {}, finished: false),
          verdict(const {}, newest: 4),
          verdict(const {'verdict': 'ok'}),
          verdict(const {'verdict': 3}),
          verdict({'note': 'x' * (maxNoteLength + 1)}),
        ],
        [
          'only a reviewer of the galley gives a verdict on a round',
          'only a reviewer of the galley gives a verdict on a round',
          'round 3 is still being pushed',
          // The server does not know rounds' features (DESIGN D40), so the newest of a feature
          // that is not the galley's newest is refused, saying so.
          'stale: round 3 is not the newest finished round, 4, and whether it is the newest of '
              'its feature is not known (the server does not read rounds\' features when it '
              'judges a verdict); give the verdict on round 4',
          'verdict.verdict: unknown verdict "ok"',
          startsWith('verdict.verdict: '),
          "a verdict's note is ${maxNoteLength + 1} characters, more than $maxNoteLength",
        ],
      );
    });
  });
}
