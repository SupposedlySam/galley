import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:galley_core/galley_core.dart';
import 'package:galley_server/galley_server.dart';
import 'package:galley_server/testing.dart';
import 'package:test/test.dart';

import 'round_fixture.dart';

// ServerGalley against a server held in memory. What the server itself refuses (its rules and
// hooks) is tested against a real one, through galley_cli's; these test what the client makes
// of what it is answered.

void main() {
  late MemoryServer server;
  late String g;
  late Session owner, rae;
  FileCache? kept;
  ServerGalley as(Session session) => ServerGalley(server.as(session), galleyId: g, cache: kept);
  setUp(() {
    kept = null;
    server = MemoryServer();
    owner = server.user('owner@x.test', id: 'u1');
    g = server.galley('Notes', owner: owner, alias: 'Owner');
    server.user('rae@x.test', id: 'u2');
    rae = server.reviewer(g, 'rae@x.test', alias: 'Rae');
  });

  test('lists the finished rounds of its galley, in number order, and no other\'s', () async {
    server
      ..round(g, 2, roundFiles())
      ..round(g, 1, roundFiles())
      ..round(g, 3, roundFiles(), finished: false);
    final other = server.galley('Other', owner: rae, alias: 'Rae');
    server.round(other, 1, roundFiles());
    expect(await as(rae).rounds(), [1, 2]);
  });

  test('reads a round, every JSON file checked against the manifest\'s SHA-256', () async {
    final files = roundFiles();
    String sha(String path) => '${sha256.convert(files[path]!)}';
    server.round(g, 1, files);
    final galley = as(rae);
    expect(() => galley.file(1, 'frames/0.png'), throwsA(isA<Refused>()), reason: 'not read');
    final stored = await galley.round(1);
    expect(stored.frames.map((f) => f.record.key), [home]);
    expect(stored.frames.single.tree!.nodes.map((n) => n.type), ['App', 'FilledButton']);
    // The JSON files only, once each: index, record, tree. The image is the canvas's to read.
    expect(server.reads, {
      for (final p in ['index.json', 'records/0.json', 'trees/0.json']) sha(p): 1,
    });
    final image = galley.file(1, 'frames/0.png');
    expect('${image.url}', 'memory:///files/${sha('frames/0.png')}');
    expect(image.headers, {'Authorization': rae.token}, reason: 'never in the URL (D19)');
    expect(() => galley.file(1, 'frames/9.png'), throwsA(isA<Refused>()));
    expect(() => galley.file(2, 'frames/0.png'), throwsA(isA<Refused>()));
  });

  test('reads a file two rounds share once, and fetches again one whose fetch failed', () async {
    final files = roundFiles();
    final feature = utf8.encode(jsonEncode(RoundFeature('cart').toJson()));
    String sha(List<int> bytes) => '${sha256.convert(bytes)}';
    server
      ..round(g, 1, files)
      ..round(g, 2, {...files, 'feature.json': feature});
    var failing = true;
    server.before = (name, _) async {
      if (name == 'bytes' && failing) {
        failing = false;
        throw const Refused.environment('the network, for a moment');
      }
    };
    final galley = as(rae);
    await expectLater(galley.round(1), throwsA(isA<Refused>()));
    expect((await galley.round(1)).frames.map((f) => f.record.key), [home]);
    final second = await galley.round(2);
    expect(second.frames.map((f) => f.record.key), [home]);
    expect(second.feature?.name, 'cart');
    // Round 2 lists round 1's files and one of its own: that one is fetched, and no other again.
    expect(server.reads, {
      for (final p in ['index.json', 'records/0.json', 'trees/0.json']) sha(files[p]!): 1,
      sha(feature): 1,
    });
  });

  group('with a cache', () {
    late Map<String, List<int>> files;
    late _Cache cache;
    String sha(String path) => '${sha256.convert(files[path]!)}';
    final read = ['index.json', 'records/0.json', 'trees/0.json'];
    setUp(() {
      files = roundFiles();
      kept = cache = _Cache();
      server.round(g, 1, files);
    });

    test('a second galley over the same cache fetches nothing the first read, and reads what '
        'it kept', () async {
      final first = await as(rae).round(1);
      expect(server.reads, {for (final p in read) sha(p): 1});
      expect(cache.kept.keys, unorderedEquals([for (final p in read) sha(p)]));
      expect(cache.kept[sha('trees/0.json')], files['trees/0.json']);

      server.reads.clear();
      cache.asked.clear();
      final second = await as(rae).round(1);
      expect(server.reads, isEmpty, reason: 'every file was in the cache');
      expect(cache.asked, unorderedEquals([for (final p in read) sha(p)]));
      expect(second.frames.map((f) => f.record.key), first.frames.map((f) => f.record.key));
      expect(second.frames.single.tree!.nodes.map((n) => n.type), ['App', 'FilledButton']);
    });

    test('bytes the cache keeps that are not the file are fetched again, and kept right', () async {
      cache.kept[sha('trees/0.json')] = utf8.encode('{"bounds": "x"}');
      final stored = await as(rae).round(1);
      expect(stored.frames.single.tree!.nodes.map((n) => n.type), ['App', 'FilledButton']);
      expect(server.reads, {for (final p in read) sha(p): 1});
      expect(cache.kept[sha('trees/0.json')], files['trees/0.json']);
    });

    test('a cache that throws is the server\'s to answer, and refuses no read', () async {
      cache.throwing = true;
      final stored = await as(rae).round(1);
      expect(stored.frames.map((f) => f.record.key), [home]);
      expect(server.reads, {for (final p in read) sha(p): 1});
      expect(cache.asked, unorderedEquals([for (final p in read) sha(p)]));
      expect(cache.kept, isEmpty);
    });

    test('a file the server sends wrong is refused, and not kept', () async {
      server.round(g, 2, roundFiles(), tamper: {'trees/0.json': utf8.encode('{"bounds": "y"}')});
      await expectLater(as(rae).round(2), throwsA(isA<Refused>()));
      expect(cache.kept.keys, isNot(contains(sha('trees/0.json'))));
      expect(cache.kept, isNotEmpty, reason: 'the files it checked are kept');
    });
  });

  test('reads a round\'s feature from its feature.json alone, checked against the manifest, '
      'and none when it has none (DESIGN D33)', () async {
    final feature = RoundFeature('cart', pr: '#12');
    final files = {...roundFiles(), 'feature.json': utf8.encode(jsonEncode(feature.toJson()))};
    server
      ..round(g, 1, files)
      ..round(g, 2, roundFiles())
      // Its own bytes: files are kept by their hash, so tampering round 1's would tamper both.
      ..round(
        g,
        3,
        {...roundFiles(), 'feature.json': utf8.encode(jsonEncode(RoundFeature('menu').toJson()))},
        tamper: {'feature.json': utf8.encode('{"name": "search"}')},
      );
    final galley = as(rae);
    expect((await galley.feature(1))?.toJson(), feature.toJson());
    expect(await galley.feature(2), isNull);
    expect(
      server.reads,
      {'${sha256.convert(files['feature.json']!)}': 1},
      reason:
          'no record '
          'or tree fetched for it, and nothing for a round with no feature.json',
    );
    await expectLater(
      galley.feature(3),
      throwsA(
        isA<Refused>()
            .having((r) => r.kind, 'kind', RefusalKind.damaged)
            .having((r) => r.message, 'message', contains('feature.json')),
      ),
    );
  });

  test('a file that is not what the manifest lists is refused, naming it', () async {
    final files = roundFiles();
    server.round(g, 1, files, tamper: {'trees/0.json': utf8.encode('{"bounds": "x"}')});
    await expectLater(
      as(rae).round(1),
      throwsA(
        isA<Refused>()
            .having((r) => r.kind, 'kind', RefusalKind.damaged)
            .having((r) => r.message, 'message', contains('trees/0.json'))
            .having(
              (r) => r.message,
              'message',
              contains('${sha256.convert(files['trees/0.json']!)}'),
            ),
      ),
    );
  });

  group('raise', () {
    test('pins the widget on the newest finished round, as the signed-in member', () async {
      server.round(g, 1, roundFiles());
      final r2 = server.round(g, 2, roundFiles());
      final raised = await as(rae)
          .raise(frame: home, target: const AtPoint(20, 20), note: 'too tight', by: 'Rae');
      expect(raised.round, 2);
      expect(raised.node.type, 'FilledButton');
      expect(raised.mark.by, 'Rae');
      expect(raised.mark.at, DateTime.utc(2026, 11, 27, 14, 34, 47, 123));
      expect(server.marks, hasLength(1));
      expect(server.marks.single, containsPair('round', r2));
      expect(server.marks.single, containsPair('author', 'u2'));
      expect(server.marks.single, containsPair('frame', '$home'));
    });

    test('is refused before anything is sent for another member\'s alias, a frame the round '
        'lacks, a miss, or a blank note', () async {
      server.round(g, 1, roundFiles());
      final reviewer = as(rae);
      Future<void> refused(Future<Object?> raise, String why) => expectLater(
        raise,
        throwsA(isA<Refused>().having((r) => r.message, 'message', contains(why))),
      );
      await refused(
        reviewer.raise(frame: home, target: const AtPoint(20, 20), note: 'x', by: 'Owner'),
        'as Rae, not Owner',
      );
      await refused(
        reviewer.raise(
          frame: FrameKey({'screen': 'away'}),
          target: const AtPoint(1, 1),
          note: 'x',
          by: 'Rae',
        ),
        'has no frame screen=away',
      );
      await refused(
        reviewer.raise(frame: home, target: const AtNode([7]), note: 'x', by: 'Rae'),
        'in frame screen=home',
      );
      await refused(
        reviewer.raise(frame: home, target: const AtPoint(20, 20), note: ' ', by: 'Rae'),
        'says what is wrong',
      );
      await refused(
        as(server.user('stranger@x.test'))
            .raise(frame: home, target: const AtPoint(1, 1), note: 'x', by: 'S'),
        'not a member',
      );
      expect(server.marks, isEmpty);
    });
  });

  group('marks', () {
    test('each where it was last placed, with its events in order, scoped to the galley', () async {
      server.round(g, 1, roundFiles());
      final reviewer = as(rae), owning = as(owner);
      final m = (await reviewer.raise(
        frame: home,
        target: const AtPoint(20, 20),
        note: 'tight',
        by: 'Rae',
      )).mark;
      // Not yet carried: Raised, in the round it was raised on.
      var placed = (await owning.marks()).placed;
      expect(placed.map((p) => (p.mark.id, p.round, p.raisedIn, p.carried.placement.name)), [
        (m.id, 1, 1, 'raised'),
      ]);

      // Round 2 carries it.
      server.round(
        g,
        2,
        roundFiles(),
        placements: Placements([Carried(m, const Unplaced('its frame has no tree'), m.anchor)])
            .toJson(),
      );
      final answered = await owning.record(
        m.id,
        (at) => Answered(
          Answer.wontFix(note: 'by design'),
          by: 'Owner',
          at: at,
        ),
      );
      expect(answered.status, MarkStatus.answered);
      expect(answered.history.single.by, 'Owner');
      await reviewer.record(m.id, (at) => Reopened('still tight', by: 'Rae', at: at));

      placed = (await reviewer.marks()).placed;
      expect(placed.map((p) => (p.mark.id, p.round, p.raisedIn, p.carried.placement.name)), [
        (m.id, 2, 1, 'unplaced'),
      ]);
      expect(placed.single.mark.history.map((e) => (e.runtimeType, e.by)), [
        (Answered, 'Owner'),
        (Reopened, 'Rae'),
      ]);
      expect(server.events.map((e) => e['seq']), [1, 2]);
      expect(server.events.map((e) => e['author']), ['u1', 'u2']);
    });

    test('are only its own galley\'s, of a member of two', () async {
      server.round(g, 1, roundFiles());
      final other = server.galley('Other', owner: rae, alias: 'Rae');
      server.round(other, 1, roundFiles());
      Future<Mark> raise(String galley, String note) async => (await ServerGalley(
        server.as(rae),
        galleyId: galley,
      ).raise(frame: home, target: const AtPoint(20, 20), note: note, by: 'Rae')).mark;
      final here = await raise(g, 'here'), there = await raise(other, 'there');
      await ServerGalley(server.as(rae), galleyId: other).record(
        there.id,
        (at) => Answered(
          Answer.wontFix(note: 'by design'),
          by: 'Rae',
          at: at,
        ),
      );
      final read = await as(owner).marks();
      expect(read.placed.map((p) => p.mark.id), [here.id], reason: 'not ${there.id}');
      expect(read.placed.single.mark.history, isEmpty, reason: 'nor its event');
      expect(server.marks, hasLength(2), reason: 'the control: both were raised');
    });

    test('a list the server refuses is that refusal, whichever of the four it is', () async {
      server.round(g, 1, roundFiles());
      for (final c in ['members', 'rounds', 'marks', 'events']) {
        server.signedOut
          ..clear()
          ..add(c);
        await expectLater(
          as(owner).marks(),
          throwsA(
            isA<Refused>()
                .having((r) => r.kind, 'kind', RefusalKind.environment)
                .having((r) => r.message, 'message', contains('sign in again')),
          ),
          reason: c,
        );
      }
      server.signedOut.clear();
      final control = await as(owner).marks();
      expect(control.placed, isEmpty, reason: 'the control');
      expect(control.damaged, isEmpty, reason: 'the control');
    });

    group('a mark that does not read', () {
      // Three marks raised on round 1 and carried into round 2; then one of them is made to not
      // read in each way a row can, and the other two are read.
      Future<List<Mark>> three() async {
        server.round(g, 1, roundFiles());
        final reviewer = as(rae);
        final marks = [
          for (final note in ['tight', 'small', 'grey'])
            (await reviewer.raise(
              frame: home,
              target: const AtPoint(20, 20),
              note: note,
              by: 'Rae',
            )).mark,
        ];
        server.round(
          g,
          2,
          roundFiles(),
          placements: Placements([
            for (final m in marks) Carried(m, const Unplaced('its frame has no tree'), m.anchor),
          ]).toJson(),
        );
        return marks;
      }

      Future<(List<(String, int?)>, List<(String, String)>)> read() async {
        final r = await as(owner).marks();
        return (
          [for (final p in r.placed) (p.mark.id, p.round)],
          [for (final d in r.damaged) (d.id, d.why)],
        );
      }

      test('by someone who is not a member is listed damaged, and the rest are read', () async {
        final [a, b, c] = await three();
        server.marks[1]['author'] = 'u7';
        final (placed, damaged) = await read();
        expect(placed, [(a.id, 2), (c.id, 2)], reason: 'round 2 still places the other two');
        expect(damaged, [(b.id, 'u7, who wrote to mark ${b.id}, is not a member')]);
      });

      test('with an event by someone who is not a member, likewise', () async {
        final [a, b, c] = await three();
        await as(owner).record(
          c.id,
          (at) => Answered(
            Answer.wontFix(note: 'by design'),
            by: 'Owner',
            at: at,
          ),
        );
        server.events.single['author'] = 'u7';
        final (placed, damaged) = await read();
        expect(placed, [(a.id, 2), (b.id, 2)]);
        expect(damaged, [(c.id, 'u7, who wrote to mark ${c.id}, is not a member')]);
      });

      test('whose row does not read, likewise', () async {
        final [a, b, c] = await three();
        server.marks[0]['pin'] = 'not a pin';
        final (placed, damaged) = await read();
        expect(placed, [(b.id, 2), (c.id, 2)]);
        expect(damaged.single.$1, a.id);
        expect(damaged.single.$2, startsWith("the server's mark ${a.id} does not read: "));
      });

      test('raised on a round that is not finished, and placed by none, likewise', () async {
        server.round(g, 1, roundFiles());
        final reviewer = as(rae);
        final [a, b] = [
          for (final note in ['tight', 'small'])
            (await reviewer.raise(
              frame: home,
              target: const AtPoint(20, 20),
              note: note,
              by: 'Rae',
            )).mark,
        ];
        server.marks[1]['round'] = server.round(g, 2, roundFiles(), finished: false);
        final (placed, damaged) = await read();
        expect(placed, [(a.id, 1)]);
        expect(damaged, [(b.id, 'mark ${b.id} was raised on a round that is not finished')]);
      });

      test(
        'placed by a round that names a mark the galley does not have refuses the read',
        () async {
          final [a, _, _] = await three();
          server.marks.removeAt(0);
          await expectLater(
            as(owner).marks(),
            throwsA(
              isA<Refused>()
                  .having((r) => r.kind, 'kind', RefusalKind.damaged)
                  .having((r) => r.message, 'message', contains(a.id)),
            ),
          );
        },
      );
    });
  });

  group('a mark pinned again (DESIGN D24)', () {
    late Mark m;
    setUp(() async {
      server.round(g, 1, roundFiles());
      m = (await as(
        rae,
      ).raise(frame: home, target: const AtPoint(20, 20), note: 'tight', by: 'Rae')).mark;
      server.round(
        g,
        2,
        roundFiles(),
        frames: [home],
        placements: Placements([Carried(m, const Retired(), m.anchor, frame: home)]).toJson(),
      );
    });

    test('by any member is listed where it was pinned, its status unchanged', () async {
      final owning = as(owner);
      final round2 = (await owning.round(2)).round;
      final pinned = await owning.record(
        m.id,
        repinTarget(round2, 2, frame: home, target: const AtPoint(20, 20), by: 'Owner').event,
      );
      expect(pinned.status, MarkStatus.open);
      expect(server.events.single, containsPair('kind', 'repinned'));
      final placed = (await as(rae).marks()).placed.single;
      expect((placed.round, placed.raisedIn, placed.carried.placement.name), (2, 1, 'repinned'));
      expect(placed.carried.frame, home);
      expect(placed.mark.history.single.by, 'Owner');
    });

    test('is refused before anything is sent off the newest round or its frames', () async {
      final owning = as(owner);
      final round2 = (await owning.round(2)).round;
      // A pin built against round 1, though round 2 is the newest: what a reviewer whose
      // canvas is behind sends. A frame the round lacks is refused as the pin is built.
      for (final (n, frame, why) in [
        (1, home, 'round 1 is not the newest finished round, 2; pin it in that'),
        (2, FrameKey({'screen': 'away'}), 'round 2 has no frame screen=away'),
      ]) {
        await expectLater(
          () async => owning.record(
            m.id,
            repinTarget(round2, n, frame: frame, target: const AtPoint(20, 20), by: 'O').event,
          ),
          throwsA(
            isA<Refused>()
                .having((r) => r.kind, 'kind', RefusalKind.invalid)
                .having((r) => r.message, 'message', why),
          ),
        );
      }
      expect(server.events, isEmpty);
    });
  });

  group('a place tried', () {
    final miss = Tried(
      round: 1,
      frame: home,
      place: const TriedWidget('lib/home.dart:4:9', type: 'Text'),
      by: 'Rae',
    );
    final dead = Tried(
      round: 1,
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

    test('is kept once per place and reviewer, however often tapped, and read back by every '
        'member in the order first tried', () async {
      final r1 = server.round(g, 1, roundFiles(), frames: [home]);
      final reviewer = as(rae);
      for (var i = 0; i < 50; i++) {
        await reviewer.tried(miss);
        await reviewer.tried(dead);
      }
      // The owner tries Rae's place: their own, not Rae's again.
      final mine = Tried(round: 1, frame: home, place: miss.place, by: 'Owner');
      await as(owner).tried(mine);
      expect(server.tries, hasLength(3));
      expect(server.tries.first, {
        'round': r1,
        'frame': '$home',
        'screen': 'home',
        'place': 'widget lib/home.dart:4:9',
        'tapped': {'widget': 'lib/home.dart:4:9', 'type': 'Text'},
        'galley': g,
        'id': isA<String>(),
        'author': 'u2',
        'created': '2026-11-27T14:34:47.123Z',
      });
      for (final galley in [reviewer, as(owner)]) {
        expect(
          [for (final t in await galley.tries()) t.toJson()],
          [miss.toJson(), dead.toJson(), mine.toJson()],
        );
      }
    });

    test('is refused before anything is sent for another member\'s alias, a round not '
        'finished, or a frame the round lacks', () async {
      server
        ..round(g, 1, roundFiles(), frames: [home])
        ..round(g, 2, roundFiles(), frames: [home], finished: false);
      final reviewer = as(rae);
      Future<void> refused(Tried t, RefusalKind kind, String why) => expectLater(
        reviewer.tried(t),
        throwsA(
          isA<Refused>()
              .having((r) => r.kind, 'kind', kind)
              .having((r) => r.message, 'message', contains(why)),
        ),
      );
      Tried from(Tried t, {int? round, FrameKey? frame, String? by}) =>
          Tried(round: round ?? t.round, frame: frame ?? t.frame, place: t.place, by: by ?? t.by);
      await refused(from(miss, by: 'Owner'), RefusalKind.invalid, 'as Rae, not Owner');
      await refused(from(miss, round: 2), RefusalKind.missing, 'no finished round 2');
      await refused(
        from(miss, frame: FrameKey({'screen': 'away'})),
        RefusalKind.invalid,
        'round 1 has no frame screen=away',
      );
      await expectLater(
        as(server.user('stranger@x.test')).tried(from(miss, by: 'S')),
        throwsA(isA<Refused>().having((r) => r.message, 'message', contains('not a member'))),
      );
      expect(server.tries, isEmpty);
      // The control: the same try, as it should be, is kept.
      await reviewer.tried(miss);
      expect(server.tries, hasLength(1));
    });

    test('a conflict is taken for "kept already" only when the place is read back', () async {
      server.round(g, 1, roundFiles(), frames: [home]);
      final reviewer = as(rae);
      // A conflict the server gives for something else: the place is not kept, so it is said.
      server.before = (member, _) async {
        if (member == 'createTried') throw const Refused.conflict('the round changed');
      };
      await expectLater(
        reviewer.tried(miss),
        throwsA(isA<Refused>().having((r) => r.message, 'message', 'the round changed')),
      );
      // Another tab of Rae's keeps it first: this tab's conflict is the place kept.
      server.before = (member, asking) async {
        if (member != 'createTried') return;
        server.before = null;
        await server.as(asking).createTried(triedRow(miss, round: server.rounds.single.id));
      };
      await reviewer.tried(miss);
      expect(server.tries, hasLength(1));
    });

    test('a row that does not read is refused as damage, naming it, never left out', () async {
      server.round(g, 1, roundFiles(), frames: [home]);
      await as(rae).tried(miss);
      final kept = {...server.tries.single};
      for (final (change, says) in [
        ({'place': 'widget lib/other.dart:1:1'}, 'place: is not what was tapped'),
        ({'screen': 'menu'}, 'screen: is not'),
        ({'author': 'u9'}, 'u9 is not a member'),
        ({'round': 'r9'}, 'round r9 is not finished'),
        ({'tapped': 'x'}, 'tapped: expected an object'),
      ]) {
        server.tries[0] = {...kept, ...change};
        await expectLater(
          as(rae).tries(),
          throwsA(
            isA<Refused>()
                .having((r) => r.kind, 'kind', RefusalKind.damaged)
                .having((r) => r.message, 'message', contains('place tried ${kept['id']}'))
                .having((r) => r.message, 'message', contains(says)),
          ),
          reason: '$change',
        );
      }
      server.tries[0] = kept;
      expect(await as(rae).tries(), hasLength(1));
    });
  });

  group('the reviewers (DESIGN D36)', () {
    test('are the reviewers not revoked, by alias, sorted, as every member reads them, and not '
        'the owner, one invited only, or another galley\'s', () async {
      server
        ..reviewer(g, 'cy@x.test', alias: 'Cy')
        ..reviewer(g, 'ana@x.test', alias: 'Ana')
        ..reviewer(g, 'dee@x.test', alias: 'Dee')
        ..invites.add((galley: g, email: 'zed@x.test', accepted: false));
      final other = server.galley('Other', owner: rae, alias: 'Rae');
      server.reviewer(other, 'eve@x.test', alias: 'Eve');
      final dee = server.members.singleWhere((m) => m.alias == 'Dee');
      await server.as(owner).setRevoked(dee.id, revoked: true);
      for (final galley in [as(owner), as(rae)]) {
        final known = await galley.reviewers();
        expect(known, isA<Known<List<String>>>());
        expect((known as Known<List<String>>).value, ['Ana', 'Cy', 'Rae']);
      }
    });

    test('are refused, not listed as none, to someone not a member or revoked', () async {
      await expectLater(
        as(server.user('stranger@x.test')).reviewers(),
        throwsA(isA<Refused>().having((r) => r.message, 'message', contains('not a member'))),
      );
      final mine = server.members.singleWhere((m) => m.alias == 'Rae');
      await server.as(owner).setRevoked(mine.id, revoked: true);
      await expectLater(
        as(rae).reviewers(),
        throwsA(isA<Refused>().having((r) => r.message, 'message', contains('revoked'))),
      );
    });
  });

  group('a verdict (DESIGN D34)', () {
    test('is kept with the server\'s time, and read back by every member in the order '
        'given', () async {
      final r1 = server.round(g, 1, roundFiles(), frames: [home]);
      final reviewer = as(rae);
      final asked = await reviewer.giveVerdict(
        round: 1,
        kind: VerdictKind.changesAsked,
        by: 'Rae',
        note: ' the buy button is clipped ',
      );
      final approved = await reviewer.giveVerdict(round: 1, kind: VerdictKind.approved, by: 'Rae');
      expect(server.verdicts.first, {
        'round': r1,
        'verdict': 'changes_asked',
        'note': 'the buy button is clipped',
        'galley': g,
        'id': isA<String>(),
        'author': 'u2',
        'created': '2026-11-27T14:34:47.123Z',
      });
      expect(server.verdicts.last['note'], '', reason: 'no note is "", as for an event');
      // The server's time, not this machine's.
      expect(asked.at, DateTime.utc(2026, 11, 27, 14, 34, 47, 123));
      for (final galley in [reviewer, as(owner)]) {
        expect(await galley.verdicts(), [asked, approved]);
      }
      expect(Approvals.of([asked, approved]).approved(1), isTrue, reason: 'the newest counts');
    });

    test('is refused before anything is sent for another alias, the owner, no round, or a round '
        'a newer one replaced', () async {
      final reviewer = as(rae);
      Future<void> refused(
        Galley galley,
        RefusalKind kind,
        String why, {
        int round = 1,
        String by = 'Rae',
      }) => expectLater(
        galley.giveVerdict(round: round, kind: VerdictKind.approved, by: by),
        throwsA(
          isA<Refused>()
              .having((r) => r.kind, 'kind', kind)
              .having((r) => r.message, 'message', why),
        ),
      );
      await refused(
        reviewer,
        RefusalKind.invalid,
        'the galley has no finished round to give a '
        'verdict on',
      );
      server
        ..round(g, 1, roundFiles(), frames: [home])
        ..round(g, 2, roundFiles(), frames: [home]);
      await refused(
        reviewer,
        RefusalKind.invalid,
        'rae@x.test gives verdicts in this galley as Rae, not Cy',
        round: 2,
        by: 'Cy',
      );
      await refused(
        as(owner),
        RefusalKind.invalid,
        'only a reviewer of the galley gives a verdict on a round',
        round: 2,
        by: 'Owner',
      );
      await refused(
        reviewer,
        RefusalKind.conflict,
        'round 1 is not the newest finished round, 2, and names no feature; give the verdict on '
        'that',
      );
      await refused(
        reviewer,
        RefusalKind.invalid,
        'round 3 is not the newest finished round, 2, and names no feature; give the verdict on '
        'that',
        round: 3,
      );
      await expectLater(
        as(server.user('stranger@x.test'))
            .giveVerdict(round: 2, kind: VerdictKind.approved, by: 'S'),
        throwsA(isA<Refused>().having((r) => r.message, 'message', contains('not a member'))),
      );
      // Which agent gave it is not stored on a server, so it is refused, not dropped (D50).
      await expectLater(
        reviewer.giveVerdict(round: 2, kind: VerdictKind.approved, by: 'Rae', via: 'claude'),
        throwsA(
          isA<Refused>()
              .having((r) => r.kind, 'kind', RefusalKind.invalid)
              .having((r) => r.message, 'message', contains('without --via')),
        ),
      );
      expect(server.verdicts, isEmpty);
      // The control: the same verdict, on the newest round, is kept; a blank via is none.
      await reviewer.giveVerdict(round: 2, kind: VerdictKind.approved, by: 'Rae', via: ' ');
      expect(server.verdicts, hasLength(1));
    });

    test('on the newest round of its feature, is sent on that round, as the server judges it '
        '(DESIGN D40)', () async {
      List<int> named(String name) => utf8.encode(jsonEncode(RoundFeature(name).toJson()));
      server
        ..round(g, 1, {...roundFiles(), 'feature.json': named('cart')}, frames: [home])
        ..round(g, 2, {...roundFiles(), 'feature.json': named('menu')}, frames: [home])
        ..round(g, 3, {...roundFiles(), 'feature.json': named('menu')}, frames: [home]);
      final reviewer = as(rae);
      await expectLater(
        reviewer.giveVerdict(round: 2, kind: VerdictKind.approved, by: 'Rae'),
        throwsA(
          isA<Refused>()
              .having((r) => r.kind, 'kind', RefusalKind.conflict)
              .having((r) => r.message, 'message', contains('nor the newest of its feature')),
        ),
      );
      expect(server.verdicts, isEmpty);
      // This memory server keeps what it is sent unjudged: a served galley's judge refuses
      // this one too, as it knows no round's feature (judge_test.dart).
      final given = await reviewer.giveVerdict(round: 1, kind: VerdictKind.approved, by: 'Rae');
      expect(given.round, 1);
      final roundOne = server.rounds.singleWhere((r) => r.galley == g && r.number == 1);
      expect(server.verdicts.single['round'], roundOne.id, reason: 'not the newest round\'s');
      expect((await reviewer.verdicts()).single.round, 1);
    });

    test('a row that does not read is refused as damage, naming it, never left out', () async {
      server.round(g, 1, roundFiles(), frames: [home]);
      await as(rae).giveVerdict(round: 1, kind: VerdictKind.approved, by: 'Rae');
      final kept = {...server.verdicts.single};
      for (final (change, says) in [
        ({'verdict': 'ok'}, 'unknown verdict "ok"'),
        ({'author': 'u9'}, 'u9 is not a member'),
        ({'round': 'r9'}, 'round r9 is not finished'),
        ({'created': '2026-11-27T14:34:47'}, '.at: '),
      ]) {
        server.verdicts[0] = {...kept, ...change};
        await expectLater(
          as(rae).verdicts(),
          throwsA(
            isA<Refused>()
                .having((r) => r.kind, 'kind', RefusalKind.damaged)
                .having((r) => r.message, 'message', contains('verdict ${kept['id']}'))
                .having((r) => r.message, 'message', contains(says)),
          ),
          reason: '$change',
        );
      }
      server.verdicts[0] = kept;
      expect(await as(rae).verdicts(), hasLength(1));
    });
  });
}

/// A [FileCache] in memory that says what it was asked, and throws when [throwing].
final class _Cache implements FileCache {
  final kept = <String, List<int>>{};
  final asked = <String>[];
  var throwing = false;

  @override
  Future<Uint8List?> read(String sha256) async {
    asked.add(sha256);
    if (throwing) throw const FormatException('the disk, damaged');
    return switch (kept[sha256]) {
      final bytes? => Uint8List.fromList(bytes),
      null => null,
    };
  }

  @override
  Future<void> write(String sha256, Uint8List bytes) async {
    if (throwing) throw const FormatException('the disk, full');
    kept[sha256] = bytes;
  }
}
