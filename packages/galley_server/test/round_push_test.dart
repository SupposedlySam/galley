import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:galley_core/galley_core.dart';
import 'package:galley_server/galley_server.dart';
import 'package:galley_server/testing.dart';
import 'package:test/test.dart';

import 'round_fixture.dart';

// RoundPush against a server held in memory: what it sends, and what it does with what it is
// answered. That the server refuses a push out of turn is tested against a real one, through
// galley_cli's.

void main() {
  late MemoryServer server;
  late String g;
  late Session owner, rae;
  ServerGalley as(Session session) => ServerGalley(server.as(session), galleyId: g);
  setUp(() {
    server = MemoryServer();
    owner = server.user('owner@x.test');
    g = server.galley('Brew', owner: owner, alias: 'Owner');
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
    await store.putBytes(first.sha256, Uint8List.fromList(content['index.json']!));
    await store.addFile(id, first);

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
    expect(
      server.files[server.rounds.single.id]!.map((f) => f.path),
      isNot(contains('trees/0.json')),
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
}
