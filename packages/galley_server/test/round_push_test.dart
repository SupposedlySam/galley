import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:galley_core/galley_core.dart';
import 'package:galley_server/galley_server.dart';
import 'package:galley_server/testing.dart';
import 'package:test/test.dart';

import 'round_fixture.dart';

// RoundPush against a server held in memory: what it sends, and what it does with what it is
// answered. That the server refuses a push out of turn is galley_zonai's rules, tested against
// zonai serving them.

void main() {
  late MemoryServer server;
  late String g;
  late Session owner, rae;
  ServerGalley as(Session session) => ServerGalley(server.as(session), galleyId: g);
  setUp(() {
    server = MemoryServer();
    owner = server.user('owner@x.test');
    g = server.galley('Notes', owner: owner, alias: 'Owner');
    rae = server.reviewer(g, 'rae@x.test', alias: 'Rae');
  });

  String sha(List<int> bytes) => '${sha256.convert(bytes)}';

  Future<(Pushed, List<String>)> push(Map<String, List<int>> content) async {
    final (:frames, :files, :round) = await pushable(content);
    final uploaded = <String>[];
    final pushed = await RoundPush(as(owner))
        .push(frames: frames, files: files, round: round, uploaded: uploaded.add);
    return (pushed, uploaded);
  }

  test('makes round 1, stores every file once, and finishes it, carrying nothing', () async {
    final content = roundFiles();
    final (pushed, uploaded) = await push(content);
    expect((pushed.number, pushed.resumed), (1, false));
    expect(pushed.carried, isEmpty);
    expect(uploaded, unorderedEquals(content.keys));
    final made = server.rounds.single;
    expect((made.number, made.finished), (1, true));
    expect(made.frames, ['$home']);
    expect(server.files[made.id]!.toSet(), made.manifest.toSet());
    expect(server.writes, {for (final b in content.values) sha(b): 1});
    expect(await as(rae).rounds(), [1], reason: 'a reviewer sees it once it is finished');
  });

  test('writes every file\'s row in one request, before any bytes', () async {
    final content = roundFiles();
    final calls = <String>[];
    server.before = (member, _) async => calls.add(member);
    await push(content);
    final made = server.rounds.single;
    expect(server.files[made.id]!.length, content.length, reason: 'a row for every file');
    expect(content.length, greaterThan(1), reason: 'so one request is not one file');
    expect(calls.where((c) => c == 'addFiles'), hasLength(1));
    expect(calls.indexOf('addFiles'), lessThan(calls.indexOf('putBytes')));
  });

  test('a resumed push writes only the missing rows, and none when every row is there', () async {
    final content = roundFiles();
    final (:frames, files: _, round: _) = await pushable(content);
    final store = server.as(owner);
    final manifest = [
      for (final MapEntry(:key, :value) in content.entries)
        RoundFile(path: key, sha256: sha(value), size: value.length),
    ];
    final id = await store.createRound(
      g,
      number: 1,
      frames: [for (final f in frames) '$f'],
      manifest: manifest,
    );
    await store.addFiles(id, manifest);
    final calls = <String>[];
    server.before = (member, _) async => calls.add(member);
    final (pushed, uploaded) = await push(content);
    expect(pushed.resumed, isTrue);
    expect(calls, isNot(contains('addFiles')), reason: 'every row was written already');
    expect(calls.where((c) => c == 'putBytes'), hasLength(content.length));
    expect(uploaded, unorderedEquals(content.keys), reason: 'their bytes were sent');
    expect(server.rounds.single.finished, isTrue);
  });

  test('addFiles refuses the whole list when one file is not in the manifest', () async {
    final content = roundFiles();
    final store = server.as(owner);
    final manifest = [
      for (final MapEntry(:key, :value) in content.entries)
        RoundFile(path: key, sha256: sha(value), size: value.length),
    ];
    final id = await store.createRound(g, number: 1, frames: ['$home'], manifest: manifest);
    final stray = RoundFile(path: 'stray.png', sha256: sha([1]), size: 1);
    await expectLater(
      store.addFiles(id, [manifest.first, stray]),
      throwsA(isA<Refused>().having((r) => r.kind, 'kind', RefusalKind.invalid)),
    );
    expect(server.files[id], isEmpty, reason: 'not even the file that was listed');
    await expectLater(
      store.addFiles(id, [manifest.first, manifest.first]),
      throwsA(
        isA<Refused>()
            .having((r) => r.kind, 'kind', RefusalKind.invalid)
            .having((r) => r.message, 'message', contains('twice')),
      ),
    );
    expect(server.files[id], isEmpty);
    await store.addFiles(id, manifest);
    expect(server.files[id]!.toSet(), manifest.toSet());
    // A row stored already is a stale list, which reading again mends: a conflict.
    await expectLater(
      store.addFiles(id, [manifest.first]),
      throwsA(
        isA<Refused>()
            .having((r) => r.kind, 'kind', RefusalKind.conflict)
            .having((r) => r.message, 'message', contains('already')),
      ),
    );
    expect(server.files[id]!.toSet(), manifest.toSet());
  });

  test('a second push stores only the bytes that changed, and carries every mark', () async {
    await push(roundFiles());
    final m = (await as(
      rae,
    ).raise(frame: home, target: const AtPoint(20, 20), note: 'tight', by: 'Rae')).mark;
    final second = roundFiles(note: 'brighter');
    final (pushed, uploaded) = await push(second);
    expect((pushed.number, pushed.resumed), (2, false));
    expect(uploaded, unorderedEquals(second.keys), reason: 'round 2 lists every file');
    final png = sha(second['frames/0.png']!);
    expect(server.writes[png], 1, reason: 'the image that changed');
    expect(
      {
        for (final MapEntry(:key, :value) in server.writes.entries)
          if (key != png) key: value,
      },
      {for (final b in roundFiles().values) sha(b): 1},
      reason: 'the files that did not change are not stored again',
    );
    expect(pushed.carried.map((c) => c.mark.id), [m.id]);
    final read = await as(rae).marks();
    expect(read.placed.map((p) => (p.mark.id, p.round, p.raisedIn)), [(m.id, 2, 1)]);
  });

  test('a mark raised on the screen after a tap follows the tap when an edit moves its line '
      '(DESIGN D23)', () async {
    await push(roundFiles(guideLine: 40));
    final m = (await as(
      rae,
    ).raise(frame: guideSheet(40), target: const AtPoint(20, 20), note: 'small', by: 'Rae')).mark;
    final (pushed, _) = await push(roundFiles(note: 'moved', guideLine: 44));
    expect(
      [for (final c in pushed.carried) (c.mark.id, c.placement.name, c.frame, c.tap?.id)],
      [(m.id, 'exact', guideSheet(44), 'lib/home.dart:44:5#0')],
      reason: 'the tap was read from round 1, where the mark was raised without it',
    );
    final read = await as(rae).marks();
    expect([for (final p in read.placed) (p.round, p.carried.frame)], [(2, guideSheet(44))]);
  });

  test('a retired mark pinned again is carried from where it was pinned (DESIGN D24)', () async {
    await push(roundFiles(guideLine: 40));
    final m = (await as(
      rae,
    ).raise(frame: guideSheet(40), target: const AtPoint(20, 20), note: 'small', by: 'Rae')).mark;
    // The sheet is gone from round 2: the mark is retired there.
    final (retired, _) = await push(roundFiles(note: 'no sheet'));
    expect([for (final c in retired.carried) c.placement.name], ['retired'], reason: 'control');

    final round2 = (await as(rae).round(2)).round;
    await as(rae).record(
      m.id,
      repinTarget(round2, 2, frame: home, target: const AtPoint(20, 20), by: 'Rae').event,
    );
    final (pushed, _) = await push(roundFiles(note: 'round 3'));
    expect(
      [for (final c in pushed.carried) (c.mark.id, c.placement.name, c.frame)],
      [(m.id, 'exact', home)],
    );
    final read = await as(owner).marks();
    expect([for (final p in read.placed) (p.round, p.carried.placement.name)], [(3, 'exact')]);
  });

  test('finishes the round an earlier push of these files began, sending only what is '
      'missing', () async {
    final content = roundFiles();
    final (:frames, files: _, round: _) = await pushable(content);
    final store = server.as(owner);
    final manifest = [
      for (final MapEntry(:key, :value) in content.entries)
        RoundFile(path: key, sha256: sha(value), size: value.length),
    ];
    final id = await store.createRound(
      g,
      number: 1,
      frames: [for (final f in frames) '$f'],
      manifest: manifest,
    );
    final first = manifest.firstWhere((f) => f.path == 'index.json');
    await store.addFiles(id, [first]);
    await store.putBytes(first.sha256, Uint8List.fromList(content['index.json']!));

    final (pushed, uploaded) = await push(content);
    expect((pushed.number, pushed.resumed), (1, true));
    expect(uploaded, unorderedEquals(content.keys.where((p) => p != 'index.json')));
    expect(server.rounds.single.finished, isTrue);
    expect(server.writes.values, everyElement(1), reason: 'index.json was not stored twice');
  });

  test('is refused, naming it, while an unfinished round lists other files', () async {
    final store = server.as(owner);
    await store.createRound(g, number: 1, frames: const [], manifest: const []);
    await expectLater(
      push(roundFiles()),
      throwsA(
        isA<Refused>()
            .having((r) => r.kind, 'kind', RefusalKind.conflict)
            .having((r) => r.message, 'message', contains('round 1 was begun')),
      ),
    );
    expect(server.rounds, hasLength(1), reason: 'no round was made past it');
    expect(server.writes, isEmpty);
  });

  test('a file that changed since the manifest was made is refused, naming it, and not '
      'stored', () async {
    final content = roundFiles();
    final (:frames, :files, :round) = await pushable(content);
    final changed = [
      for (final f in files)
        f.path != 'trees/0.json'
            ? f
            : PushFile(
                path: f.path,
                sha256: f.sha256,
                size: f.size,
                read: () async => Uint8List.fromList([...content[f.path]!, 32]),
              ),
    ];
    await expectLater(
      RoundPush(as(owner)).push(frames: frames, files: changed, round: round),
      throwsA(
        isA<Refused>()
            .having((r) => r.kind, 'kind', RefusalKind.conflict)
            .having((r) => r.message, 'message', contains('trees/0.json changed')),
      ),
    );
    final tree = sha(content['trees/0.json']!);
    expect(server.blobs.containsKey(tree), isFalse);
    expect(server.rounds.single.finished, isFalse);
    // Its row is the manifest's, and stays: the round is unfinished, so nobody but its owner
    // sees it, and a push of the files as the manifest has them stores the bytes and finishes.
    expect(server.files[server.rounds.single.id]!.map((f) => f.path), contains('trees/0.json'));
    final (pushed, _) = await push(content);
    expect(pushed.resumed, isTrue);
    expect(server.blobs[tree], content['trees/0.json']);
    expect(server.rounds.single.finished, isTrue);
  });

  test('bytes are stored only for an unfinished round of the writer\'s that lists them, and '
      'read only by who may read such a row', () async {
    final content = roundFiles();
    final png = content['frames/0.png']!;
    final name = sha(png);
    final store = server.as(owner);
    final stranger = server.user('cy@x.test');
    server.galley('Other', owner: stranger, alias: 'Cy');
    Future<bool?> refused(Future<void> Function() write) async {
      try {
        await write();
        return false;
      } on Refused catch (e) {
        return e.kind == RefusalKind.missing ? true : null;
      }
    }

    // Before any round lists them, nobody may store them: not the owner, not another owner.
    expect(await refused(() => store.putBytes(name, Uint8List.fromList(png))), isTrue);
    expect(
      await refused(() => server.as(stranger).putBytes(name, Uint8List.fromList(png))),
      isTrue,
    );
    final manifest = [
      for (final MapEntry(:key, :value) in content.entries)
        RoundFile(path: key, sha256: sha(value), size: value.length),
    ];
    final id = await store.createRound(g, number: 1, frames: ['$home'], manifest: manifest);
    await store.addFiles(id, [manifest.firstWhere((f) => f.path == 'frames/0.png')]);
    // Listed by the owner's unfinished round: the owner stores them; another owner still not.
    expect(
      await refused(() => server.as(stranger).putBytes(name, Uint8List.fromList(png))),
      isTrue,
    );
    expect(await refused(() => store.putBytes(name, Uint8List.fromList(png))), isFalse);
    expect(server.writes, {name: 1});

    // While the round is unfinished only its owner reads them, and to anyone else they are
    // absent, not refused: nobody learns which hashes are stored.
    Future<(bool, bool)> reach(Session who) async => (
      await server.as(who).hasBytes(name),
      await server.as(who).bytes(name).then((_) => true, onError: (_) => false),
    );
    expect(
      [await reach(owner), await reach(rae), await reach(stranger)],
      [(true, true), (false, false), (false, false)],
    );
    for (final f in manifest.where((f) => f.path != 'frames/0.png')) {
      await store.addFiles(id, [f]);
      await store.putBytes(f.sha256, Uint8List.fromList(content[f.path]!));
    }
    await store.finishRound(id, Placements(const []));
    expect(
      [await reach(owner), await reach(rae), await reach(stranger)],
      [(true, true), (true, true), (false, false)],
      reason: 'a reviewer reads a finished round',
    );
    expect(
      await refused(() => store.putBytes(name, Uint8List.fromList(png))),
      isTrue,
      reason: 'a finished round takes no bytes',
    );
  });

  test('a round that lists a path twice is refused before anything is sent', () async {
    final (:frames, :files, :round) = await pushable(roundFiles());
    await expectLater(
      RoundPush(as(owner)).push(frames: frames, files: [...files, files.first], round: round),
      throwsA(isA<Refused>().having((r) => r.kind, 'kind', RefusalKind.invalid)),
    );
    expect(server.rounds, isEmpty);
    expect(server.writes, isEmpty);
  });

  test('a mark that does not read is refused before a round is made', () async {
    await push(roundFiles());
    await as(rae).raise(frame: home, target: const AtPoint(20, 20), note: 'tight', by: 'Rae');
    server.marks.single['pin'] = 'not a pin';
    await expectLater(push(roundFiles(note: 'x')), throwsA(isA<Refused>()));
    expect(server.rounds.map((r) => r.number), [1], reason: 'no round 2 left unfinished');
  });

  Future<String> raise(String note) async => (await as(
    rae,
  ).raise(frame: home, target: const AtPoint(20, 20), note: note, by: 'Rae')).mark.id;

  test('a mark raised while the round is finished is carried in a second try', () async {
    await push(roundFiles());
    final finishes = <int>[];
    String? raised;
    server.before = (member, _) async {
      if (member != 'finishRound') return;
      finishes.add(finishes.length + 1);
      // Raised after the push read the marks it carries: the first finish places none, and the
      // server refuses it.
      if (finishes.length == 1) {
        server.before = null;
        raised = await raise('raised mid-push');
        server.before = (member, _) async {
          if (member == 'finishRound') finishes.add(finishes.length + 1);
        };
      }
    };
    final (pushed, _) = await push(roundFiles(note: 'second'));
    expect(finishes, [1, 2]);
    expect(pushed.number, 2);
    expect(pushed.carried.map((c) => c.mark.id), [raised]);
    expect(server.rounds.map((r) => (r.number, r.finished)), [(1, true), (2, true)]);
  });

  test('a finish refused for another reason is not tried again', () async {
    await push(roundFiles());
    await raise('kept');
    var finishes = 0;
    server.before = (member, _) async {
      if (member == 'finishRound' && ++finishes == 1) server.signedOut.add('finishRound');
    };
    await expectLater(
      push(roundFiles(note: 'second')),
      throwsA(isA<Refused>().having((r) => r.kind, 'kind', RefusalKind.environment)),
    );
    expect(finishes, 1, reason: 'no mark was raised under it, so nothing was carried again');
  });

  test('a mark that stops reading while the files upload refuses the finish; mended, the '
      'same push finishes the round and carries it', () async {
    await push(roundFiles());
    final id = await raise('grey');
    final row = server.marks.single;
    final pin = row['pin'];
    final asked = <String>[];
    server.before = (member, _) async {
      asked.add(member);
      // Read whole before the round is made, damaged as the first bytes land: only the read
      // at the finish can see it.
      if (member == 'putBytes' && row['pin'] == pin) row['pin'] = 'not a pin';
    };
    await expectLater(
      push(roundFiles(note: 'second')),
      throwsA(
        isA<Refused>()
            .having((r) => r.kind, 'kind', RefusalKind.damaged)
            .having((r) => r.message, 'message', contains('mark $id does not read')),
      ),
    );
    expect(asked, contains('putBytes'), reason: 'the damage landed while the files uploaded');
    // Refused by the galley before the finish is asked of the server, which would refuse it
    // only as "not placed", without the reason.
    expect(asked, isNot(contains('finishRound')));
    expect(server.rounds.map((r) => (r.number, r.finished)), [(1, true), (2, false)]);

    server.before = null;
    row['pin'] = pin;
    final (pushed, uploaded) = await push(roundFiles(note: 'second'));
    expect((pushed.number, pushed.resumed), (2, true));
    expect(uploaded, isEmpty, reason: 'every file landed before the refusal');
    expect(pushed.carried.map((c) => c.mark.id), [id]);
  });

  test('a push cut off partway is finished by the same files, sending only what is '
      'missing', () async {
    var puts = 0;
    server.before = (member, _) async {
      if (member == 'putBytes' && ++puts == 3) {
        throw const Refused.environment('the connection dropped');
      }
    };
    await expectLater(
      push(roundFiles()),
      throwsA(isA<Refused>().having((r) => r.message, 'message', contains('dropped'))),
    );
    server.before = null;
    expect(await as(rae).rounds(), isEmpty, reason: 'begun and not finished: no reviewer sees it');
    final stored = server.writes.length;
    expect(stored, inInclusiveRange(1, roundFiles().length - 1));

    final (resumed, uploaded) = await push(roundFiles());
    expect((resumed.number, resumed.resumed), (1, true));
    expect(uploaded, hasLength(roundFiles().length - stored));
    expect(server.writes.values, everyElement(1), reason: 'nothing was stored twice');
    expect(await as(rae).rounds(), [1]);
  });

  // Observed on the adopting app's server (2026-12-02): a request of rows outlasted the front
  // door's wait and landed after it, and the resumed push listed the round's rows while that
  // request was still being written, so it sent them again and was refused, and stopped. The
  // rows it read were stale, and a stale read is mended by reading again.
  test('rows that land after the push listed them are listed again, and only the rest are '
      'sent', () async {
    final content = roundFiles();
    var adds = 0;
    late List<RoundFile> landedEarlier;
    server.before = (member, _) async {
      if (member != 'addFiles' || adds++ > 0) return;
      // The earlier push's request, landing between this push's list and its write.
      final round = server.rounds.single;
      landedEarlier = round.manifest.take(2).toList();
      server.files[round.id]!.addAll(landedEarlier);
    };
    final (pushed, _) = await push(content);
    expect((pushed.number, pushed.resumed), (1, false));
    expect(adds, 2, reason: 'refused once as stale, then sent again');
    final rows = server.files[server.rounds.single.id]!;
    expect(rows.map((f) => f.path), unorderedEquals(content.keys), reason: 'each file once');
    expect(rows.take(2), landedEarlier, reason: 'the rows that landed first stand');
    expect(server.rounds.single.finished, isTrue);
  });

  test('a stale refusal that does not mend on reading again is not tried forever', () async {
    final content = roundFiles();
    var adds = 0;
    server.before = (member, _) async {
      if (member != 'addFiles') return;
      adds++;
      // Another row lands each time: the list is stale however often it is read.
      final round = server.rounds.single;
      final rows = server.files[round.id]!;
      final next = round.manifest.firstWhere((f) => !rows.contains(f));
      rows.add(next);
    };
    await expectLater(
      push(content),
      throwsA(isA<Refused>().having((r) => r.kind, 'kind', RefusalKind.conflict)),
    );
    expect(adds, RoundPush.addTries);
    expect(server.rounds.single.finished, isFalse);
  });

  test('a reviewer\'s push is refused, and makes nothing', () async {
    final (:frames, :files, :round) = await pushable(roundFiles());
    await expectLater(
      RoundPush(as(rae)).push(frames: frames, files: files, round: round),
      throwsA(isA<Refused>()),
    );
    expect(server.rounds, isEmpty);
    expect(server.writes, isEmpty);
    expect((await push(roundFiles())).$1.number, 1, reason: 'the owner\'s is not refused');
  });
}
