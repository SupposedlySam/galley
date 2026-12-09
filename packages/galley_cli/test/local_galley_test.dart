import 'dart:io';

import 'package:galley_cli/galley_cli.dart';
import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

import 'support/round.dart';

/// LocalGalley called directly, as `galley serve` calls it: what the CLI checks before it ever
/// gets here (a blank `--by`) is still checked here, because the server does not have the CLI.
void main() {
  late Directory dir;
  late GalleyDirectory g;
  final at = DateTime.utc(2026, 11, 26, 9, 30);
  var ids = 0;

  LocalGalley local() =>
      LocalGalley(g, repository: dir.path, now: () => at, newId: () => 'm${++ids}');

  setUp(() {
    dir = Directory.systemTemp.createTempSync('local_galley_');
    // A `.` in the galley's path, as `--app .` gives: work items must not carry it.
    g = GalleyDirectory('${dir.path}/./galley');
    ids = 0;
    writeRound(g);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('a mark pinned by node is at its centre, stamped with the clock', () async {
    final raised = await local().raise(
      frame: drawn,
      target: const AtNode([0]),
      note: 'too tight',
      by: 'r',
    );
    expect(raised.node.type, 'Card');
    expect((raised.mark.pin.dx, raised.mark.pin.dy), (0.5, 0.5));
    expect(raised.mark.at, at);
    expect(g.mark('m1')!.at, at);
  });

  test('a mark pinned by node and point is where it was dropped, on the edge too', () async {
    // Card is (0, 0, 200, 100). Its right edge is on it; one pixel past is not.
    for (final (x, y, dx, dy) in [(50.0, 25.0, 0.25, 0.25), (200.0, 100.0, 1.0, 1.0)]) {
      final raised = await local().raise(
        frame: drawn,
        target: AtNode(const [0], at: (x: x, y: y)),
        note: 'here',
        by: 'r',
      );
      expect(raised.node.type, 'Card');
      expect(raised.mark.pin.dx, dx, reason: '$x,$y');
      expect(raised.mark.pin.dy, dy, reason: '$x,$y');
    }
    // Past each edge in turn: right, then bottom.
    for (final (x, y) in [(201.0, 50.0), (100.0, 101.0)]) {
      await expectLater(
        local().raise(
          frame: drawn,
          target: AtNode(const [0], at: (x: x, y: y)),
          note: 'n',
          by: 'r',
        ),
        throwsA(
          isA<Refused>()
              .having((r) => r.kind, 'kind', RefusalKind.invalid)
              .having((r) => r.message, 'message', '0 at $x,$y is outside Card in frame $drawn'),
        ),
      );
    }
    expect([for (final m in g.marks()) m.id], ['m1', 'm2']);
  });

  test('a mark raised while a pack carries waits for the carry, and goes into the round', () async {
    // Round 1 is carried. Round 2 has finished rendering and is being carried, under the pack
    // lock, as `galley pack` does between its render and its placements.
    await local().raise(frame: drawn, target: const AtNode([0]), note: 'before', by: 'r');
    writeRoundAt(g.roundPath(2));
    late Future<({Mark mark, WidgetNode node, int round})> raised;
    await g.packing(() async {
      raised = local().raise(frame: drawn, target: const AtNode([0]), note: 'now', by: 'r');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(g.mark('m2'), isNull, reason: 'raised into a round still being carried');
      await g.locked(() async {
        final last = g.lastPlaced();
        g.savePlacements(2, Placements([for (final p in last) p.carried]));
      });
    });
    expect((await raised).round, 2);
    // Both are in round 2: the one carried, and the one raised after the carry, not over it.
    expect([for (final c in g.placements(2)!.carried) c.mark.id], ['m1', 'm2']);
    expect(g.placements(2)!.of('m2')!.placement, isA<Raised>());
    expect([for (final c in g.placements(1)!.carried) c.mark.id], ['m1']);
  });

  test('a blank author is refused here too, and takes no id', () async {
    for (final by in ['', '  ']) {
      await expectLater(
        local().raise(frame: drawn, target: const AtNode([0]), note: 'x', by: by),
        throwsA(isA<Refused>().having((r) => r.message, 'message', 'a mark says who raised it')),
      );
    }
    expect(ids, 0);
    expect(g.marks(), isEmpty);
  });

  test('a note past the limit is refused, on a mark or an event, and nothing is written', () async {
    final long = 'x' * (maxNoteLength + 1);
    await expectLater(
      local().raise(frame: drawn, target: const AtNode([0]), note: long, by: 'r'),
      throwsA(isA<Refused>().having((r) => r.message, 'message', contains('4001 characters'))),
    );
    expect(g.marks(), isEmpty);

    final raised = await local().raise(frame: drawn, target: const AtNode([0]), note: 'n', by: 'r');
    await expectLater(
      local().record(raised.mark.id, (at) => Withdrawn(long, by: 'r', at: at)),
      throwsA(
        isA<Refused>()
            .having((r) => r.kind, 'kind', RefusalKind.invalid)
            .having((r) => r.message, 'message', contains("a withdrawal's note")),
      ),
    );
    expect(g.mark(raised.mark.id)!.history, isEmpty);
    // The same event with a note within the limit is recorded: the limit, not the event, refused.
    await local().record(raised.mark.id, (at) => Withdrawn('dupe', by: 'r', at: at));
    expect(g.mark(raised.mark.id)!.status, MarkStatus.withdrawn);
  });

  test('reads a round\'s feature from its feature.json alone: none without one, and refused, '
      'naming the round, when it does not read (DESIGN D33)', () async {
    expect(await local().feature(1), isNull, reason: 'a round pushed for no feature');
    GalleyDirectory.writeFeature(g.roundPath(1), RoundFeature('cart', pr: '#12'));
    // The index broken: the round does not read whole, and its feature still does.
    File('${g.roundPath(1)}/index.json').writeAsStringSync('{');
    await expectLater(local().round(1), throwsA(isA<Refused>()));
    expect((await local().feature(1))?.toJson(), RoundFeature('cart', pr: '#12').toJson());
    File('${g.roundPath(1)}/feature.json').writeAsStringSync('{');
    await expectLater(
      local().feature(1),
      throwsA(
        isA<Refused>()
            .having((r) => r.kind, 'kind', RefusalKind.damaged)
            .having((r) => r.message, 'message', startsWith('round 1: ')),
      ),
    );
  });

  test('a work item names its image by a clean absolute path, or null when it has none', () async {
    await local().raise(frame: drawn, target: const AtNode([0]), note: 'a', by: 'r');
    await local().raise(frame: blank, target: const AtNode([0]), note: 'b', by: 'r');
    final WorkItems(:items, :damaged) = await workItems(local());
    expect(damaged, isEmpty, reason: 'a local galley that reads has no mark that does not');
    expect([for (final i in items) i['id']], ['m1', 'm2']);
    final image = items[0]['image']! as String;
    expect(image, isNot(contains('/./')));
    expect(image, endsWith('/galley/rounds/1/frames/drawn.png'));
    expect(File(image).isAbsolute, isTrue);
    expect(items[1]['image'], isNull);
  });

  group('a visit', () {
    test('is kept per reviewer: a first visit has nothing before it, a newer round the one '
        'opened before, and a reload the same', () async {
      writeRoundAt(g.roundPath(2));
      writeRoundAt(g.roundPath(3));
      final galley = local();
      expect(await galley.opened(1, by: 'Rae'), isNull);
      expect(await galley.opened(1, by: 'Rae'), isNull, reason: 'a reload of the first');
      expect(await galley.opened(3, by: ' Rae '), 1, reason: 'by the name, trimmed');
      expect(await galley.opened(3, by: 'Rae'), 1, reason: 'a reload');
      expect(await galley.opened(2, by: 'Rae'), 1, reason: 'an older round moves nothing');
      // Another reviewer's visits are their own.
      expect(await galley.opened(3, by: 'Kit'), isNull);
      expect(await galley.opened(3, by: 'Rae'), 1);
      expect(
        {for (final MapEntry(:key, :value) in g.visits().entries) key: value.toJson()},
        {
          'Rae': {'latest': 3, 'before': 1},
          'Kit': {'latest': 3},
        },
      );
    });

    test('a reload writes nothing', () async {
      final galley = local();
      await galley.opened(1, by: 'Rae');
      final file = File('${g.path}/visits.json');
      final written = file.lastModifiedSync();
      file.setLastModifiedSync(DateTime(2001));
      await galley.opened(1, by: 'Rae');
      expect(file.lastModifiedSync(), DateTime(2001));
      expect(written, isNot(DateTime(2001)));
    });

    test('is refused for nobody, and for a round that has not finished, and writes '
        'nothing', () async {
      await expectLater(
        local().opened(1, by: '  '),
        throwsA(isA<Refused>().having((e) => e.kind, 'kind', RefusalKind.invalid)),
      );
      await expectLater(
        local().opened(2, by: 'Rae'),
        throwsA(
          isA<Refused>()
              .having((e) => e.kind, 'kind', RefusalKind.missing)
              .having((e) => e.message, 'message', contains('no finished round 2')),
        ),
      );
      expect(File('${g.path}/visits.json').existsSync(), isFalse);
      expect(await local().opened(1, by: 'Rae'), isNull, reason: 'the control: it does write');
      expect(File('${g.path}/visits.json').existsSync(), isTrue);
    });

    test('a visits file that does not read is refused as damaged, naming it', () async {
      File('${g.path}/visits.json').writeAsStringSync('{"Rae": {"latest": 2, "before": 2}}');
      await expectLater(
        local().opened(1, by: 'Kit'),
        throwsA(
          isA<Refused>()
              .having((e) => e.kind, 'kind', RefusalKind.damaged)
              .having((e) => e.message, 'message', contains('visits.json.Rae')),
        ),
      );
    });
  });

  group('a place tried', () {
    Tried tried(FrameKey frame, String widget, {String by = 'Rae', int round = 1}) =>
        Tried(round: round, frame: frame, place: TriedWidget(widget), by: by);

    test('is kept once per place and reviewer, however often it is tapped, in the order first '
        'tried', () async {
      final galley = local();
      for (var i = 0; i < 50; i++) {
        await galley.tried(tried(drawn, 'lib/a.dart:1:1'));
      }
      await galley.tried(tried(blank, 'lib/a.dart:1:1'));
      await galley.tried(tried(drawn, 'lib/a.dart:1:1', by: 'Kit'));
      await galley.tried(tried(drawn, 'lib/a.dart:1:1'));
      expect(
        [for (final t in await galley.tries()) '${t.screen} ${t.by}'],
        ['drawn Rae', 'blank Rae', 'drawn Kit'],
      );
      // Read back from the file, not from memory: a new galley over the same directory.
      expect(
        [for (final t in await local().tries()) t.toJson()],
        [for (final t in await galley.tries()) t.toJson()],
      );
    });

    test('a place tried again writes nothing', () async {
      final galley = local();
      await galley.tried(tried(drawn, 'lib/a.dart:1:1'));
      final file = File('${g.path}/tried.json');
      file.setLastModifiedSync(DateTime(2001));
      await galley.tried(tried(drawn, 'lib/a.dart:1:1'));
      expect(file.lastModifiedSync(), DateTime(2001));
      // The control: another place does write.
      await galley.tried(tried(drawn, 'lib/a.dart:2:2'));
      expect(file.lastModifiedSync(), isNot(DateTime(2001)));
    });

    test('none before the first', () async {
      expect(await local().tries(), isEmpty);
      expect(File('${g.path}/tried.json').existsSync(), isFalse);
    });

    test('is refused for a round that has not finished, or a frame it does not have, and '
        'writes nothing', () async {
      await expectLater(
        local().tried(tried(drawn, 'lib/a.dart:1:1', round: 2)),
        throwsA(
          isA<Refused>()
              .having((e) => e.kind, 'kind', RefusalKind.missing)
              .having((e) => e.message, 'message', contains('no finished round 2')),
        ),
      );
      await expectLater(
        local().tried(tried(FrameKey({'screen': 'elsewhere'}), 'lib/a.dart:1:1')),
        throwsA(
          isA<Refused>()
              .having((e) => e.kind, 'kind', RefusalKind.invalid)
              .having((e) => e.message, 'message', contains('round 1 has no frame')),
        ),
      );
      expect(File('${g.path}/tried.json').existsSync(), isFalse);
    });

    test('a tried file that does not read is refused as damaged, naming it', () async {
      File('${g.path}/tried.json').writeAsStringSync('[{"round": 0}]');
      await expectLater(
        local().tries(),
        throwsA(
          isA<Refused>()
              .having((e) => e.kind, 'kind', RefusalKind.damaged)
              .having((e) => e.message, 'message', contains('tried.json[0]')),
        ),
      );
    });
  });

  group('a verdict (DESIGN D34)', () {
    File file() => File('${g.path}/verdicts.json');
    Matcher refused(RefusalKind kind, String message) => throwsA(
      isA<Refused>()
          .having((e) => e.kind, 'kind', kind)
          .having((e) => e.message, 'message', contains(message)),
    );
    setUp(() => local().changeReviewers(add: ['Rae', 'Cy'], remove: [], by: 'Owner'));

    test('is kept at the galley\'s time, appended in the order given, and read back from the '
        'file', () async {
      final galley = local();
      final asked = await galley.giveVerdict(
        round: 1,
        kind: VerdictKind.changesAsked,
        by: ' Rae ',
        note: 'still clipped',
      );
      expect(
        asked,
        RoundVerdict(
          round: 1,
          kind: VerdictKind.changesAsked,
          by: 'Rae',
          at: at,
          note: 'still clipped',
        ),
      );
      await galley.giveVerdict(round: 1, kind: VerdictKind.approved, by: 'Rae');
      await galley.giveVerdict(round: 1, kind: VerdictKind.approved, by: 'Cy');
      expect(
        [for (final v in await local().verdicts()) '${v.by} ${v.kind.json}'],
        ['Rae changes_asked', 'Rae approved', 'Cy approved'],
      );
    });

    test('none before the first', () async {
      expect(await local().verdicts(), isEmpty);
      expect(file().existsSync(), isFalse);
    });

    test('is refused as the request\'s mistake, or as a conflict on a replaced round, and '
        'writes nothing', () async {
      // The population: each way a verdict is refused here, and the kind each is.
      final cases = <String, (int, String, String?, RefusalKind, String)>{
        'a blank reviewer': (1, ' ', null, RefusalKind.invalid, 'must say who'),
        'no round': (0, 'Rae', null, RefusalKind.invalid, 'is not a round'),
        'a round not yet pushed': (2, 'Rae', null, RefusalKind.invalid, 'not the newest'),
        'a note too long': (1, 'Rae', 'x' * (maxNoteLength + 1), RefusalKind.invalid, '4001'),
      };
      for (final MapEntry(key: why, value: (round, by, note, kind, message)) in cases.entries) {
        await expectLater(
          local().giveVerdict(round: round, kind: VerdictKind.approved, by: by, note: note),
          refused(kind, message),
          reason: why,
        );
      }
      expect(file().existsSync(), isFalse);
      // Once round 2 is pushed, a verdict on round 1 came too late: a conflict, as the server
      // answers it, not a malformed request.
      writeRoundAt(g.roundPath(2));
      await expectLater(
        local().giveVerdict(round: 1, kind: VerdictKind.approved, by: 'Rae'),
        refused(RefusalKind.conflict, 'round 1 is not the newest finished round, 2'),
      );
      expect(file().existsSync(), isFalse);
      // The control: the newest is given one.
      await local().giveVerdict(round: 2, kind: VerdictKind.approved, by: 'Rae');
      expect(await local().verdicts(), hasLength(1));
    });

    test('is given on the newest round of its feature while another feature\'s is newer '
        '(DESIGN D40)', () async {
      // Rounds 1 and 3 of cart, 2 of menu, 4 of none.
      GalleyDirectory.writeFeature(g.roundPath(1), RoundFeature('cart'));
      for (final n in [2, 3, 4]) {
        writeRoundAt(g.roundPath(n));
      }
      GalleyDirectory.writeFeature(g.roundPath(2), RoundFeature('menu'));
      GalleyDirectory.writeFeature(g.roundPath(3), RoundFeature('cart'));
      // The population: each round, and which may be given one.
      final cases = <int, String?>{
        1: 'round 1 is not the newest finished round, 4, nor the newest of its feature "cart", 3',
        2: null,
        3: null,
        4: null,
      };
      for (final MapEntry(key: n, value: refusal) in cases.entries) {
        final given = local().giveVerdict(round: n, kind: VerdictKind.approved, by: 'Rae');
        await expectLater(
          given,
          refusal == null ? completes : refused(RefusalKind.conflict, refusal),
          reason: 'round $n',
        );
      }
      expect([for (final v in await local().verdicts()) v.round], [2, 3, 4]);
      final approvals = Approvals.of(await local().verdicts());
      expect(
        [
          for (final n in [1, 2, 3, 4]) approvals.approved(n),
        ],
        [false, true, true, true],
      );

      File('${g.roundPath(4)}/feature.json').writeAsStringSync('{');
      await expectLater(
        local().giveVerdict(round: 2, kind: VerdictKind.approved, by: 'Cy'),
        refused(RefusalKind.conflict, 'whether it is the newest of its feature is not known'),
        reason: 'round 4 might be of menu',
      );
    });

    test('a verdicts file that does not read is refused as damaged, naming it', () async {
      file().writeAsStringSync('[{"round": 1, "verdict": "fine"}]');
      await expectLater(local().verdicts(), refused(RefusalKind.damaged, 'verdicts.json[0]'));
      await expectLater(
        local().giveVerdict(round: 1, kind: VerdictKind.approved, by: 'Rae'),
        refused(RefusalKind.damaged, 'verdicts.json[0]'),
      );
    });
  });

  group('who reviews it (DESIGN D50)', () {
    File file() => File('${g.path}/reviewers.json');
    Matcher refused(RefusalKind kind, String message) => throwsA(
      isA<Refused>()
          .having((e) => e.kind, 'kind', kind)
          .having((e) => e.message, 'message', contains(message)),
    );

    test('is unknown until its owner names one, and then no verdict is taken from anyone '
        'else', () async {
      expect(
        (await local().reviewers()),
        isA<Unrecorded<List<String>>>().having(
          (u) => u.reason,
          'reason',
          contains('galley reviewers --add'),
        ),
      );
      // Unknown is not "everyone": no verdict is taken until one is named.
      await expectLater(
        local().giveVerdict(round: 1, kind: VerdictKind.approved, by: 'Rae'),
        refused(RefusalKind.invalid, 'who reviews this galley is not known'),
      );
      expect(await local().changeReviewers(add: ['Rae', 'Cy'], remove: [], by: 'Owner'), [
        'Cy',
        'Rae',
      ]);
      expect((await local().reviewers()).toJson(), {
        'value': ['Cy', 'Rae'],
      });
      // The population: an agent under its own name, a name in another case, and a reviewer.
      final cases = <String, String?>{
        'crawler-3': 'crawler-3 is not one of this galley\'s: Cy, Rae',
        'rae': 'rae is not one of this galley\'s',
        ' Rae ': null,
      };
      for (final MapEntry(key: by, value: refusal) in cases.entries) {
        await expectLater(
          local().giveVerdict(round: 1, kind: VerdictKind.approved, by: by),
          refusal == null ? completes : refused(RefusalKind.invalid, refusal),
          reason: by,
        );
      }
      expect([for (final v in await local().verdicts()) v.by], ['Rae']);
    });

    test(
      'a verdict an agent gives for a reviewer counts as theirs, and says which agent',
      () async {
        await local().changeReviewers(add: ['Rae'], remove: [], by: 'Owner');
        final given = await local().giveVerdict(
          round: 1,
          kind: VerdictKind.approved,
          by: 'Rae',
          via: ' claude ',
        );
        expect(given.via, 'claude');
        expect('$given', 'Rae (via claude) approved round 1');
        final kept = await local().verdicts();
        expect(kept.single.toJson()['via'], 'claude');
        expect(Approvals.of(kept).approved(1), isTrue);
        // The agent's own name is not a reviewer's, with or without --via.
        await expectLater(
          local().giveVerdict(round: 1, kind: VerdictKind.approved, by: 'claude', via: 'claude'),
          refused(RefusalKind.invalid, 'claude is not one of'),
        );
      },
    );

    test('a removed reviewer is a change kept, not a name erased, and gives no more '
        'verdicts', () async {
      await local().changeReviewers(add: ['Rae', 'Cy'], remove: [], by: 'Owner');
      await local().giveVerdict(round: 1, kind: VerdictKind.approved, by: 'Cy');
      expect(await local().changeReviewers(add: [], remove: ['Cy'], by: 'Owner'), ['Rae']);
      await expectLater(
        local().giveVerdict(round: 1, kind: VerdictKind.approved, by: 'Cy'),
        refused(RefusalKind.invalid, 'Cy is not one of this galley\'s: Rae'),
      );
      // Cy's verdict stays, as a revoked reviewer's does on a server (D36).
      expect([for (final v in await local().verdicts()) v.by], ['Cy']);
      expect(await local().changeReviewers(add: [], remove: ['Rae'], by: 'Owner'), isEmpty);
      // Named and all removed is known and empty, not unknown.
      expect((await local().reviewers()).toJson(), {'value': <String>[]});
      await expectLater(
        local().giveVerdict(round: 1, kind: VerdictKind.approved, by: 'Rae'),
        refused(RefusalKind.invalid, 'this galley has none'),
      );
      expect(
        [for (final c in await local().reviewerChanges()) '$c'],
        [
          'Owner named Rae as a reviewer',
          'Owner named Cy as a reviewer',
          'Owner removed Cy as a reviewer',
          'Owner removed Rae as a reviewer',
        ],
      );
      expect([for (final c in await local().reviewerChanges()) c.at], everyElement(at));
    });

    test('a change that would change nothing it says is refused, and writes nothing', () async {
      // The population: each way a change is refused before any is written.
      final cases = <String, (List<String>, List<String>, String, String)>{
        'nothing named': ([], [], 'Owner', 'name a reviewer to add or remove'),
        'a blank name': ([' '], [], 'Owner', 'must name the reviewer'),
        'nobody changing it': (['Rae'], [], ' ', 'must say who changed the list'),
        'one name both ways': (['Rae'], ['Rae'], 'Owner', 'Rae cannot be both'),
        'removing one not named': ([], ['Cy'], 'Owner', 'Cy is not a reviewer of this galley'),
      };
      for (final MapEntry(key: why, value: (add, remove, by, message)) in cases.entries) {
        await expectLater(
          local().changeReviewers(add: add, remove: remove, by: by),
          refused(RefusalKind.invalid, message),
          reason: why,
        );
      }
      expect(file().existsSync(), isFalse);
      // Adding one already named records nothing for them; a name given twice, once.
      await local().changeReviewers(add: ['Rae', 'Rae'], remove: [], by: 'Owner');
      await local().changeReviewers(add: ['Rae', 'Cy'], remove: [], by: 'Owner');
      expect([for (final c in await local().reviewerChanges()) c.name], ['Rae', 'Cy']);
    });

    test('a reviewers file that does not read is refused as damaged, naming it, and takes no '
        'verdict', () async {
      file().writeAsStringSync('[{"name": "Rae", "change": "promoted"}]');
      await expectLater(local().reviewers(), refused(RefusalKind.damaged, 'reviewers.json[0]'));
      await expectLater(
        local().giveVerdict(round: 1, kind: VerdictKind.approved, by: 'Rae'),
        refused(RefusalKind.damaged, 'reviewers.json[0]'),
      );
    });
  });
}
