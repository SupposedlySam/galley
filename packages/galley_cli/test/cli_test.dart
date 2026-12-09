import 'dart:convert';
import 'dart:io';

import 'package:galley_cli/galley_cli.dart';
import 'package:galley_cli/src/cli.dart' show jsonListsTouched;
import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

final _home = FrameKey({'screen': 'home', 'device': 'pixel-7'});
final _menu = FrameKey({'screen': 'menu', 'device': 'pixel-7'});

/// The app as the fake renderer draws it. A test changes it between packs.
final class _App {
  LogicalRect buy = const LogicalRect(10, 10, 100, 40);
  bool hasMenu = true;
  bool homeErrs = false;
  bool finishes = true;
  int exitCode = 0;

  /// The line the home screen's guide button is built on, whose tap opens a sheet that is a
  /// frame of its own (DESIGN D23); null for no such button.
  int? guideLine;
  RoundProvenance provenance = RoundProvenance(
    commit: Unrecorded('a fixture'),
    dirty: Unrecorded('a fixture'),
    producer: Producer(
      name: Producer.flutter,
      version: Unrecorded('a fixture'),
      runtime: Unrecorded('a fixture'),
    ),
    capabilities: Unrecorded('a fixture'),
    hotspotId: HotspotIdRung.source,
    at: DateTime.utc(2026, 11, 26),
  );
}

/// Writes a round the way the packer does, from [_App], without Flutter.
final class _FakeRenderer implements RoundRenderer {
  _FakeRenderer(this.fake);
  final _App fake;

  @override
  Future<int> render(String outDir) async {
    void write(String path, Object? json) =>
        (File('$outDir/$path')..createSync(recursive: true)).writeAsStringSync(jsonEncode(json));
    FrameTree tree(String type, LogicalRect rect, {List<WidgetNode> children = const []}) =>
        FrameTree(
          bounds: const LogicalRect(0, 0, 400, 800),
          nodes: [
            WidgetNode(indexPath: const [], type: 'App', rect: const LogicalRect(0, 0, 400, 800)),
            WidgetNode(
              indexPath: const [0],
              type: type,
              key: type == 'FilledButton' ? 'buy' : null,
              rect: rect,
              location: const SourceLocation('package:app/screens.dart', 12, 5),
            ),
            ...children,
          ],
        );
    final frames = <String>[];
    void frame(FrameKey key, FrameTree t, {bool error = false, String? named, Hotspot? after}) {
      final name = named ?? '${key.values['screen']}';
      write('trees/$name.json', t.toJson());
      File('$outDir/frames/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync([0x89, 0x50, 0x4e, 0x47]);
      write(
        'records/$name.json',
        FrameRecord(
          key: key,
          scenario: 'base',
          uri: Uri.parse('/$name'),
          landing: LandedAt(Uri.parse('/$name')),
          status: error ? FrameStatus.error : FrameStatus.rendered,
          device: DeviceProfile.pixel7,
          essential: true,
          errors: error ? ['boom'] : const [],
          image: 'frames/$name.png',
          tree: 'trees/$name.json',
          after: after,
        ).toJson(),
      );
      frames.add('records/$name.json');
    }

    frame(_home, tree('FilledButton', fake.buy), error: fake.homeErrs);
    if (fake.guideLine case final line?) {
      final tap = _guide(line);
      frame(
        _home.withValue(FrameKey.afterAxis, (tap.leads as ChangesHere).after!),
        tree('Sheet', const LogicalRect(0, 400, 400, 400)),
        named: 'home-guide',
        after: tap,
      );
    }
    if (fake.hasMenu) {
      // Two children, so that an index path read backwards (1.0 for 0.1) finds nothing.
      frame(
        _menu,
        tree(
          'Row',
          const LogicalRect(20, 100, 200, 20),
          children: [
            WidgetNode(
              indexPath: const [0, 0],
              type: 'Icon',
              rect: const LogicalRect(20, 100, 20, 20),
            ),
            WidgetNode(
              indexPath: const [0, 1],
              type: 'Badge',
              rect: const LogicalRect(50, 100, 20, 20),
            ),
          ],
        ),
      );
    }
    write('round.json', fake.provenance.toJson());
    if (fake.finishes) {
      write(
        'index.json',
        RoundManifest(frames: frames, planned: fake.guideLine == null ? 2 : 3).toJson(),
      );
    }
    return fake.exitCode;
  }
}

/// The home screen's guide button, built on [line], and the sheet its tap opens.
Hotspot _guide(int line) => Hotspot(
  id: 'package:app/screens.dart:$line:5#0',
  rect: const LogicalRect(10, 60, 100, 40),
  label: 'Size guide',
  leads: ChangesHere.captured('line$line'),
);

void main() {
  late Directory dir;
  late _App fake;
  late StringBuffer out, err;
  late int ids;
  late String commit;
  List<String>? renderedWith;

  String git(List<String> args) {
    final r = Process.runSync('git', [
      '-c', 'user.name=galley', '-c', 'user.email=galley@example.invalid',
      '-c', 'commit.gpgsign=false', ...args, //
    ], workingDirectory: dir.path);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    return '${r.stdout}'.trim();
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('galley_cli_');
    fake = _App();
    renderedWith = null;
    out = StringBuffer();
    err = StringBuffer();
    ids = 0;
    git(['init', '-q']);
    File('${dir.path}/main.dart').writeAsStringSync('void main() {}\n');
    git(['add', '.']);
    git(['commit', '-q', '-m', 'one']);
    commit = git(['rev-parse', 'HEAD']);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<int> galley(List<String> args) {
    out.clear();
    err.clear();
    return runGalley(
      ['--app', dir.path, ...args],
      GalleyContext(
        out: out,
        err: err,
        now: () => DateTime.utc(2026, 11, 27, 0, ids),
        newId: () => 'm${++ids}',
        renderer: ({required app, required test, required flutter, required testArgs}) {
          renderedWith = testArgs;
          return _FakeRenderer(fake);
        },
        environment: const {},
      ),
    );
  }

  GalleyDirectory store() => GalleyDirectory('${dir.path}/.galley');

  Future<JsonMap> pull([List<String> more = const []]) async {
    expect(await galley(['pull', '--json', ...more]), 0, reason: '$err');
    return jsonDecode('$out') as JsonMap;
  }

  List<String> placed(JsonMap pulled) => [
    for (final i in (pulled['items']! as List).cast<JsonMap>()) '${i['id']} ${i['placement']}',
  ];

  test('the whole local loop: pack, mark, pack, pull, answer, pack, verify', () async {
    expect(await galley(['pack']), 0, reason: '$err');
    expect(
      '$out',
      contains(
        'Round 1: 2 of 2 planned frames, 0 errors. Rendered from an unknown commit (a fixture), '
        'tree state unknown (a fixture), by flutter unknown (a fixture) on unknown (a fixture).',
      ),
    );
    expect('$out', contains('Marks: 0 carried.'));

    expect(
      await galley(['mark', '--frame', '$_home', '--at', '100,20', '--note', 'tight', '--by', 'r']),
      0,
      reason: '$err',
    );
    expect('$out', contains('m1: raised on FilledButton(buy) at 0 in round 1'));
    final pin = store().mark('m1')!.pin;
    expect((pin.dx, pin.dy), (0.9, 0.25), reason: '100,20 in a button at 10,10 sized 100x40');
    expect(
      await galley(['mark', '--frame', '$_menu', '--node', '0', '--note', 'grey', '--by', 'r']),
      0,
    );
    expect(placed(await pull()), ['m1 raised', 'm2 raised']);

    // Round 2: the button moved, the menu is gone.
    fake
      ..buy = const LogicalRect(10, 300, 100, 40)
      ..hasMenu = false;
    expect(await galley(['pack']), 0, reason: '$err');
    expect('$out', contains('Round 2: 1 of 2 planned frames'));
    expect('$out', contains('Marks: 2 carried. 0 exact, 1 moved, 0 lost, 0 unplaced, 1 retired.'));
    final round2 = await pull();
    expect(round2['latest_round'], 2);
    expect(placed(round2), ['m1 moved', 'm2 retired']);
    final m1 = (round2['items']! as List).cast<JsonMap>().first;
    expect(m1['round'], 2);
    expect(m1['raised_in'], 1, reason: 'raised on round 1, last placed in round 2');
    expect(File(m1['image']! as String).existsSync(), isTrue, reason: '${m1['image']}');
    expect((m1['anchor']! as JsonMap)['location'], {
      'file': 'package:app/screens.dart',
      'line': 12,
      'column': 5,
    });
    final m2 = (round2['items']! as List).cast<JsonMap>().last;
    expect(m2['round'], 2, reason: 'a retired mark is placed in the round it is retired in');

    expect(
      await galley(['answer', 'm1', 'fixed', '--commit', commit.substring(0, 7), '--by', 'claude']),
      0,
      reason: '$err',
    );
    expect('$out', contains('m1: answered'));
    final answered = store().mark('m1')!;
    final answer = (answered.history.single as Answered).answer;
    expect(answer.commit, commit, reason: 'stored in full, not as typed');
    expect(placed(await pull()), ['m2 retired'], reason: 'm1 waits on a reviewer, not on us');
    expect(placed(await pull(['--all'])), ['m1 moved', 'm2 retired']);

    // Round 3: the menu is back and nothing moved. m1 is Exact against where it was last seen;
    // m2 is found again from the anchor it was last found at.
    fake.hasMenu = true;
    expect(await galley(['pack']), 0, reason: '$err');
    expect('$out', contains('2 exact, 0 moved'));

    expect(await galley(['verify', 'm1', '--by', 'r']), 0, reason: '$err');
    expect(store().mark('m1')!.status, MarkStatus.verified);
    expect(store().mark('m1')!.history, hasLength(2), reason: 'the answer is kept');
    expect(store().rounds(), [1, 2, 3]);
  });

  test(
    'with --json, each write prints what it wrote: the mark, and for mark the round and node',
    () async {
      expect(await galley(['pack']), 0, reason: '$err');
      Future<JsonMap> wrote(List<String> args) async {
        expect(await galley([...args, '--json']), 0, reason: '$err');
        return jsonDecode('$out') as JsonMap;
      }

      final raised = await wrote([
        'mark', '--frame', '$_home', '--at', '100,20', '--note', 'tight', '--by', 'r', //
      ]);
      expect(raised.keys, ['mark', 'round', 'node']);
      expect(raised['round'], 1);
      expect(raised['mark'], store().mark('m1')!.toJson());
      expect((raised['node']! as JsonMap)['node'], '0');
      expect((raised['node']! as JsonMap)['key'], 'buy');

      // Each event's mark is the mark as stored after it, its history and all.
      Future<void> after(List<String> args, MarkStatus status) async {
        final json = await wrote(args);
        expect(json.keys, ['mark']);
        expect(json['mark'], store().mark('m1')!.toJson());
        expect(store().mark('m1')!.status, status);
      }

      await after([
        'answer',
        'm1',
        'question',
        '--note',
        'how tight?',
        '--by',
        'c',
      ], MarkStatus.answered);
      await after(['reopen', 'm1', '--note', 'still', '--by', 'r'], MarkStatus.reopened);
      await after([
        'answer',
        'm1',
        'wont-fix',
        '--note',
        'by design',
        '--by',
        'c',
      ], MarkStatus.answered);
      await after(['verify', 'm1', '--by', 'r'], MarkStatus.verified);
      expect(store().mark('m1')!.history, hasLength(4));
      await galley(['mark', '--frame', '$_home', '--node', '0', '--note', 'dup', '--by', 'r']);
      final withdrawn = await wrote(['withdraw', 'm2', '--note', 'a duplicate', '--by', 'r']);
      expect(withdrawn['mark'], store().mark('m2')!.toJson());
      expect(store().mark('m2')!.status, MarkStatus.withdrawn);
    },
  );

  test('a round that errs on a mark\'s frame leaves it Unplaced, and the round is kept', () async {
    await galley(['pack']);
    await galley(['mark', '--frame', '$_home', '--node', '0', '--note', 'x', '--by', 'r']);
    fake
      ..homeErrs = true
      ..exitCode = 1
      ..provenance = RoundProvenance(
        commit: Known(commit),
        dirty: const Known(true),
        producer: Producer(
          name: Producer.flutter,
          version: const Known('3.50.0'),
          runtime: const Known('dart 3.13.3'),
        ),
        capabilities: const Known({Capability.tree, Capability.hotspots}),
        hotspotId: HotspotIdRung.source,
        at: DateTime.utc(2026, 11, 26),
      );
    expect(await galley(['pack']), 0, reason: '$err');
    expect(
      '$out',
      contains(
        'Rendered from ${commit.substring(0, 7)} with uncommitted changes, by flutter 3.50.0 on dart 3.13.3.',
      ),
    );
    expect('$out', contains('1 errors'));
    expect('$out', contains('1 unplaced'));
    expect('$out', contains('The galley test exited 1: each error frame failed its test.'));
    expect(placed(await pull()), ['m1 unplaced']);
  });

  test('a round whose test failed with no error frame says a test failed that the round does '
      'not record', () async {
    fake.exitCode = 1;
    expect(await galley(['pack']), 0, reason: '$err');
    expect('$out', contains('0 errors.'));
    expect('$out', contains('The galley test exited 1, and no frame is an error'));
    expect('$out', contains('The round is kept as it was recorded.'));
    expect('$out', isNot(contains('each error frame failed its test')));

    out.clear();
    fake.exitCode = 0;
    expect(await galley(['pack']), 0, reason: '$err');
    expect('$out', contains('Round 2:'), reason: 'the population looked at');
    expect('$out', isNot(contains('The galley test exited')));
  });

  test(
    'a round that did not finish is refused and kept, and the next one is numbered past it',
    () async {
      fake
        ..finishes = false
        ..exitCode = 1;
      expect(await galley(['pack']), 1);
      expect('$err', contains('round 1 did not finish'));
      expect(Directory('${dir.path}/.galley/rounds/1/records').existsSync(), isTrue);
      expect(store().rounds(), isEmpty);

      fake
        ..finishes = true
        ..exitCode = 0;
      expect(await galley(['pack']), 0, reason: '$err');
      expect('$out', contains('Round 2:'));
      expect(store().rounds(), [2]);
    },
  );

  test('a round that wrote nothing says why by how the test exited: skipped, filtered to '
      'nothing, or failed (issue #4)', () async {
    // Observed with flutter test: a file skipped by a tag exits 0 having written nothing, and a
    // --name that matches no test exits 79.
    const skipped = 'no frame ran: the test was skipped';
    const runSkipped = '`galley pack -- --run-skipped`';
    const filtered = 'matched none of its frames';
    const failed = 'Its output above says why';
    fake.finishes = false;
    for (final (exit, says) in [
      (0, [skipped, runSkipped]),
      (79, [filtered]),
      (1, [failed]),
    ]) {
      err.clear();
      fake.exitCode = exit;
      expect(await galley(['pack']), 1, reason: 'exit $exit');
      expect('$err', contains('the galley test exited $exit and wrote no index.json'));
      for (final phrase in [skipped, runSkipped, filtered, failed]) {
        expect(
          '$err',
          says.contains(phrase) ? contains(phrase) : isNot(contains(phrase)),
          reason: 'exit $exit: "$phrase"',
        );
      }
    }
  });

  test('a mark on the screen after a tap follows the tap when an edit moves its line (DESIGN '
      'D23)', () async {
    fake.guideLine = 40;
    final sheet = _home.withValue(FrameKey.afterAxis, 'line40');
    await galley(['pack']);
    expect(
      await galley(['mark', '--frame', '$sheet', '--node', '0', '--note', 'x', '--by', 'r']),
      0,
    );

    fake.guideLine = 44;
    out.clear();
    expect(await galley(['pack']), 0, reason: '$err');
    final moved = _home.withValue(FrameKey.afterAxis, 'line44');
    expect('$out', contains('m1  exact  $moved'), reason: 'in the frame it is in now');
    expect('$out', isNot(contains('$sheet')), reason: 'not the frame it was raised on');

    // Carried on from the moved frame, the tap it follows is the one it was last seen after.
    fake.guideLine = 50;
    out.clear();
    expect(await galley(['pack']), 0, reason: '$err');
    expect('$out', contains('m1  exact  ${_home.withValue(FrameKey.afterAxis, 'line50')}'));
  });

  test('a retired mark pinned again is listed where it was pinned, and the next pack carries '
      'it from there (DESIGN D24)', () async {
    await galley(['pack']);
    await galley(['mark', '--frame', '$_menu', '--node', '0', '--note', 'grey', '--by', 'r']);
    fake.hasMenu = false;
    await galley(['pack']);
    expect(placed(await pull()), ['m1 retired'], reason: 'the control: retired, as before');

    // The canvas pins it again through `serve`, which calls this galley's record.
    final local = LocalGalley(
      store(),
      repository: dir.path,
      now: () => DateTime.utc(2026, 11, 28),
      newId: () => throw StateError('a pin makes no mark'),
    );
    final round2 = (await store().readRound(2)).round;
    Repinned Function(DateTime) pin(int n) =>
        repinTarget(round2, n, frame: _home, target: const AtNode([0]), by: 'r').event;
    // repinTarget checks the frame against the round it is given, so a frame the round lacks
    // is written by hand: the galley must refuse what a stale or hostile client sends.
    Repinned onMenu(DateTime at) {
      final home = pin(2)(at);
      return Repinned(round: 2, frame: _menu, anchor: home.anchor, pin: home.pin, by: 'r', at: at);
    }

    for (final (event, why) in [
      (pin(1), 'round 1 is not the newest finished round, 2; pin it in that'),
      (onMenu, 'round 2 has no frame $_menu'),
    ]) {
      await expectLater(
        local.record('m1', event),
        throwsA(
          isA<Refused>()
              .having((e) => e.kind, 'kind', RefusalKind.invalid)
              .having((e) => e.message, 'message', why),
        ),
      );
    }
    expect(store().mark('m1')!.history, isEmpty, reason: 'nothing written when refused');

    await local.record('m1', pin(2));
    expect(store().mark('m1')!.status, MarkStatus.open, reason: 'a pin answers nothing');
    final pulled = await pull();
    expect(placed(pulled), ['m1 repinned']);
    final item = (pulled['items']! as List).cast<JsonMap>().single;
    expect((item['round'], item['frame'], item['raised_in']), (2, '$_home', 1));
    expect(File(item['image']! as String).existsSync(), isTrue, reason: '${item['image']}');

    // The menu stays gone; the mark follows the button it was pinned to, which moved.
    fake.buy = const LogicalRect(10, 300, 100, 40);
    expect(await galley(['pack']), 0, reason: '$err');
    expect('$out', contains('m1  moved  $_home'));
    expect(placed(await pull()), ['m1 moved']);
  });

  test('marks are carried from the last round that carried them', () async {
    await galley(['pack']);
    await galley(['mark', '--frame', '$_home', '--node', '0', '--note', 'x', '--by', 'r']);
    fake.buy = const LogicalRect(10, 300, 100, 40);
    await galley(['pack']);
    // A round that rendered but was never carried (a pack killed in between).
    File('${store().roundPath(2)}/placements.json').renameSync('${dir.path}/kept.json');
    expect(store().lastPlaced().single.round, 1);
    final pulled = await pull();
    expect(pulled['latest_round'], 2);
    expect((pulled['items']! as List).cast<JsonMap>().single['round'], 1);
    File('${dir.path}/kept.json').renameSync('${store().roundPath(2)}/placements.json');
    expect(store().lastPlaced().single.round, 2, reason: 'the control');

    expect(
      await galley(['mark', '--frame', '$_home', '--node', '0', '--note', 'y', '--by', 'r']),
      0,
    );
    expect('$out', contains('m2: raised on FilledButton(buy) at 0 in round 2'));
    expect(store().placements(2)!.of('m2'), isNotNull);
    expect(store().placements(1)!.of('m2'), isNull);
    expect(
      [for (final p in store().lastPlaced()) (p.mark.id, p.round, p.raisedIn)],
      [('m1', 2, 1), ('m2', 2, 2)],
    );
    // A mark file written by hand is in no round's placements: raised on no known round.
    final m1 = store().mark('m1')!;
    store().saveMark(
      Mark(
        id: 'm9',
        frame: m1.frame,
        anchor: m1.anchor,
        pin: m1.pin,
        note: 'n',
        by: 'r',
        at: m1.at,
      ),
    );
    expect(
      {for (final p in store().lastPlaced()) (p.mark.id, p.round, p.raisedIn)},
      {('m1', 2, 1), ('m2', 2, 2), ('m9', null, null)},
    );
  });

  test('a mark is only ever appended to', () async {
    await galley(['pack']);
    await galley(['mark', '--frame', '$_home', '--node', '0', '--note', 'x', '--by', 'r']);
    final m = store().mark('m1')!;
    final rewritten = Mark(
      id: m.id,
      frame: m.frame,
      anchor: m.anchor,
      pin: m.pin,
      note: 'something else',
      by: m.by,
      at: m.at,
    );
    expect(() => store().saveMark(rewritten), throwsStateError);
    final answered = m.record(
      Answered(
        Answer.question(note: 'which?'),
        by: 'c',
        at: DateTime.utc(2026, 11, 27),
      ),
    );
    store().saveMark(answered);
    expect(() => store().saveMark(m), throwsStateError, reason: 'dropping an event');
    expect(store().mark('m1')!.history, hasLength(1));
  });

  test('tried lists the places reviewers tried, by round and screen, in the order first '
      'tried', () async {
    expect(await galley(['tried']), 0, reason: '$err');
    expect('$out', 'No places tried.\n');
    await galley(['pack']);
    final local = LocalGalley(
      store(),
      repository: dir.path,
      now: () => DateTime.utc(2026, 11, 30),
      newId: () => 'unused',
    );
    final sheet = Hotspot(
      id: 'package:app/screens.dart:12:5#0',
      rect: const LogicalRect(10, 10, 100, 40),
      label: 'Buy',
      leads: const ChangesHere(),
    );
    final kept = [
      Tried(round: 1, frame: _home, place: TriedHotspot(sheet), by: 'Rae'),
      Tried(round: 1, frame: _menu, place: const TriedWidget('outside the app'), by: 'Rae'),
      Tried(
        round: 1,
        frame: _home,
        place: const TriedWidget('package:app/screens.dart:12:5[<\'buy\'>]', type: 'Card'),
        by: 'Cy',
      ),
    ];
    for (final t in [...kept, ...kept]) {
      await local.tried(t);
    }
    expect(await galley(['tried']), 0, reason: '$err');
    expect('$out'.split('\n'), [
      'round 1, home:',
      '  Buy — changes this screen (Galley did not capture how)  (Rae)',
      '    package:app/screens.dart:12:5#0',
      "  a click on package:app/screens.dart:12:5[<'buy'>] (Card)  (Cy)",
      'round 1, menu:',
      '  a click on outside the app  (Rae)',
      '',
    ]);
    expect(await galley(['tried', '--json']), 0, reason: '$err');
    expect((jsonDecode('$out') as JsonMap)['tries'], [for (final t in kept) t.toJson()]);
  });

  test('status says whether the newest round is approved, and what each reviewer said '
      '(DESIGN D34)', () async {
    expect(await galley(['status']), 0, reason: '$err');
    expect('$out', 'No finished round yet.\n');
    // The commands' clock is minute n after midnight once n ids are given ([galley]), so the
    // marks are raised at 00:01 and 00:02. Rae approves after both, m2 is withdrawn after
    // that, and Cy gives a verdict last: Rae saw two marks open, and Cy one.
    LocalGalley at(DateTime time) =>
        LocalGalley(store(), repository: dir.path, now: () => time, newId: () => 'unused');
    final raeAt = DateTime.utc(2026, 11, 27, 0, 2, 30), cyAt = DateTime.utc(2026, 11, 27, 1);
    await galley(['pack', '--feature', 'checkout-v2']);
    expect(
      await galley(['reviewers', '--add', 'Rae', '--add', 'Cy', '--add', 'Lee', '--by', 'Owner']),
      0,
      reason: '$err',
    );
    for (final note in ['tight', 'grey']) {
      await galley(['mark', '--frame', '$_home', '--node', '0', '--note', note, '--by', 'Rae']);
    }
    await at(raeAt).giveVerdict(round: 1, kind: VerdictKind.approved, by: 'Rae');
    await at(DateTime.utc(2026, 11, 27, 0, 3))
        .record('m2', (at) => Withdrawn('a duplicate', by: 'Rae', at: at));
    // Of the same feature: round 1 is then the newest of neither the galley nor its feature
    // (DESIGN D40).
    await galley(['pack', '--feature', 'checkout-v2']);
    await expectLater(
      at(cyAt).giveVerdict(round: 1, kind: VerdictKind.approved, by: 'Cy'),
      throwsA(
        isA<Refused>().having(
          (e) => e.message,
          'message',
          'round 1 is not the newest finished round, 2, nor the newest of its feature '
              '"checkout-v2", 2; give the verdict on one of those',
        ),
      ),
    );
    await at(cyAt).giveVerdict(
      round: 2,
      kind: VerdictKind.changesAsked,
      by: 'Cy',
      note: ' the buy button is clipped ',
    );
    expect(await galley(['status']), 0, reason: '$err');
    expect('$out'.split('\n'), [
      'Newest: Round 2 (commit not known, checkout-v2), not approved.',
      '  What checkout-v2 touched: Compared with no round (every round before round 2 was pushed '
          'for checkout-v2), so every frame is new to it: 0 changed · 2 new · 0 gone · 0 not '
          'compared · 0 the same.',
      '  --json lists the 2 frames it touched.',
      '  Cy asked for changes on round 2: the buy button is clipped  (1 mark unresolved then)',
      '  Lee has given no verdict on it',
      '  Rae has given no verdict on it',
      'Newest approved: round 1 (commit not known, checkout-v2).',
      'Each reviewer\'s newest verdict:',
      '  Cy asked for changes on round 2: the buy button is clipped  (1 mark unresolved then)',
      '  Rae approved round 1  (2 marks unresolved then)',
      '1 mark unresolved (1 open, 1 withdrawn).',
      '',
    ]);
    expect(await galley(['status', '--json']), 0, reason: '$err');
    final json = jsonDecode('$out') as JsonMap;
    expect(json['newest'], {
      'round': 2,
      'commit': {'unknown': 'a fixture'},
      'feature': {'name': 'checkout-v2'},
    });
    expect(json['approved'], false);
    expect(json['every_reviewer'], {
      'value': [
        {'by': 'Cy', 'on_newest': (json['reviewers'] as List<Object?>).first},
        {'by': 'Lee', 'on_newest': null},
        {'by': 'Rae', 'on_newest': null},
      ],
    });
    expect((json['newest_approved'] as JsonMap)['feature'], {'name': 'checkout-v2'});
    expect(json['reviewers'], [
      {
        'round': 2,
        'verdict': 'changes_asked',
        'by': 'Cy',
        'at': '2026-11-27T01:00:00.000Z',
        'note': 'the buy button is clipped',
        'unresolved_then': 1,
      },
      {
        'round': 1,
        'verdict': 'approved',
        'by': 'Rae',
        'at': '2026-11-27T00:02:30.000Z',
        'unresolved_then': 2,
      },
    ]);
    expect(json['unresolved'], 1);
    // Kept in the order given, the refused one not among them.
    expect([for (final v in store().verdicts()) v.by], ['Rae', 'Cy']);
  });

  test('verdict is given from the command line, on the newest round of a feature while '
      'another\'s is newer, and status --feature reads it (DESIGN D40)', () async {
    // cart on rounds 1 and 3, menu on 2; a mark raised on each of 1 and 2.
    await galley(['reviewers', '--add', 'Rae', '--add', 'Cy', '--by', 'Owner']);
    await galley(['pack', '--feature', 'cart']);
    await galley(['mark', '--frame', '$_home', '--node', '0', '--note', 'tight', '--by', 'Rae']);
    await galley(['pack', '--feature', 'menu']);
    await galley(['mark', '--frame', '$_menu', '--node', '0', '--note', 'grey', '--by', 'Rae']);
    await galley(['pack', '--feature', 'cart']);

    expect(await galley(['verdict', '--by', 'Rae']), 64);
    expect('$err', contains('say which: --approve or --ask-changes'));
    expect(await galley(['verdict', '--approve', '--ask-changes', '--by', 'Rae']), 64);
    expect('$err', contains('--approve or --ask-changes, not both'));
    expect(await galley(['verdict', '--approve', '--round', '1', '--by', 'Rae']), isNot(0));
    expect(
      '$err',
      contains(
        'round 1 is not the newest finished round, 3, nor the newest of its feature "cart", 3',
      ),
    );
    expect(store().verdicts(), isEmpty, reason: 'nothing refused is kept');

    // Menu's newest, round 2, while cart's round 3 is newer; then the newest, by default.
    expect(
      await galley(['verdict', '--approve', '--feature', 'menu', '--note', 'ok', '--by', 'Rae']),
      0,
      reason: '$err',
    );
    expect('$out', 'Rae approved round 2: ok.\n');
    expect(await galley(['verdict', '--ask-changes', '--by', 'Cy', '--json']), 0, reason: '$err');
    final given = (jsonDecode('$out') as JsonMap)['verdict'] as JsonMap;
    expect((given['round'], given['verdict'], given['by']), (3, 'changes_asked', 'Cy'));
    expect([for (final v in store().verdicts()) (v.round, v.by)], [(2, 'Rae'), (3, 'Cy')]);

    expect(await galley(['status', '--feature', 'menu']), 0, reason: '$err');
    expect('$out'.split('\n').first, 'Newest of menu: Round 2 (commit not known, menu), approved.');
    expect('$out', contains('1 mark unresolved of those raised on its rounds (1 open).'));
    expect(await galley(['status', '--feature', 'cart', '--json']), 0, reason: '$err');
    final cart = jsonDecode('$out') as JsonMap;
    expect(
      (cart['feature'], (cart['newest'] as JsonMap)['round'], cart['approved'], cart['unresolved']),
      ('cart', 3, false, 1),
    );
    expect(cart['feature_unknown'], isEmpty);
    expect(await galley(['status', '--json']), 0, reason: '$err');
    final whole = jsonDecode('$out') as JsonMap;
    expect(
      ((whole['newest'] as JsonMap)['round'], whole['approved'], whole['unresolved']),
      (3, false, 2),
    );
    expect(await galley(['status', '--feature', 'checkout']), isNot(0));
    expect('$err', contains('no round names the feature "checkout"'));

    // A mark file written by hand is placed by no round: it may be menu's, and is named apart.
    File('${store().path}/marks/m9.json')
        .writeAsStringSync(jsonEncode(store().mark('m2')!.toJson()..['id'] = 'm9'));
    expect(await galley(['status', '--feature', 'menu']), 0, reason: '$err');
    expect(
      '$out',
      endsWith(
        '1 mark unresolved of those raised on its rounds (1 open).\n'
        '1 mark could be of it, and no count includes them:\n'
        '  m9: the round it was raised on is not recorded\n',
      ),
    );
  });

  test('changes reports what was written since a token, once, and every write moves '
      '.galley/changed (DESIGN D41)', () async {
    await galley(['reviewers', '--add', 'Cy', '--by', 'Owner']);
    await galley(['pack']);
    final changed = File(store().changedPath);
    expect(changed.existsSync(), isTrue, reason: 'a finished round is a change');
    String signal() => changed.readAsStringSync();

    expect(await galley(['changes', '--json']), 0, reason: '$err');
    final start = jsonDecode('$out') as JsonMap;
    expect(start.keys, ['token'], reason: 'without --since, only where the galley is');
    final token = start['token']! as String;

    var before = signal();
    await galley(['mark', '--frame', '$_home', '--node', '0', '--note', 'tight', '--by', 'Rae']);
    expect(signal(), isNot(before), reason: 'a mark raised');
    before = signal();
    expect(await galley(['withdraw', 'm1', '--note', 'mine', '--by', 'Rae']), 0, reason: '$err');
    expect(signal(), isNot(before), reason: 'an event on a mark, which writes the mark alone');
    before = signal();
    await galley(['pack', '--feature', 'cart']);
    expect(signal(), isNot(before), reason: 'a round finished');
    before = signal();
    expect(await galley(['verdict', '--approve', '--round', '1', '--by', 'Cy']), isNot(0));
    expect(signal(), before, reason: 'a refused write is no change');
    expect(await galley(['verdict', '--approve', '--by', 'Cy']), 0, reason: '$err');
    expect(signal(), isNot(before), reason: 'a verdict given');

    expect(await galley(['changes', '--since', token, '--json']), 0, reason: '$err');
    final since = jsonDecode('$out') as JsonMap;
    expect(since['rounds'], [
      {
        'round': 2,
        'feature': {'name': 'cart'},
      },
    ]);
    expect(
      [for (final m in (since['marks']! as List).cast<JsonMap>()) (m['mark'], m['event'], m['by'])],
      [('m1', 'raised', 'Rae'), ('m1', 'withdrawn', 'Rae')],
    );
    expect(
      [for (final v in (since['verdicts']! as List).cast<JsonMap>()) (v['round'], v['by'])],
      [(2, 'Cy')],
    );
    expect(since['damaged'], isEmpty);

    expect(await galley(['changes', '--since', token]), 0, reason: '$err');
    final lines = '$out'.split('\n');
    expect(lines.first, 'round 2 finished, of cart');
    expect(lines[1], startsWith('m1 raised by Rae at '));
    expect(lines[2], startsWith('m1 withdrawn by Rae at '));
    expect(lines[3], startsWith('Cy approved round 2 at '));
    expect(lines[4], 'Next: galley changes --since ${since['token']}');

    expect(await galley(['changes', '--since', since['token']! as String]), 0, reason: '$err');
    expect('$out', 'Nothing changed.\nNext: galley changes --since ${since['token']}\n');

    expect(await galley(['changes', '--since', 'm1']), 1);
    expect('$err', contains('the token is not one `galley changes` gave'));
  });

  test('status says what the newest round\'s feature touched, against which round, and an '
      'agent is given each frame (DESIGN D37)', () async {
    await galley(['pack']);
    await galley(['pack', '--feature', 'cart']);
    expect(await galley(['status']), 0, reason: '$err');
    // The fixture records no digest of its pixels, so no frame is compared, and each is the
    // feature's (an unknown is never nothing).
    expect('$out'.split('\n').take(3), [
      'Newest: Round 2 (commit not known, cart), not approved.',
      '  What cart touched: Compared with round 1, not approved (no earlier round of another '
          'feature, or of none, is approved): 0 changed · 0 new · 0 gone · 2 not compared · 0 '
          'the same.',
      '  --json lists the 2 frames it touched.',
    ]);
    expect(await galley(['status', '--json']), 0, reason: '$err');
    final why = 'round 1 did not record a digest of its pixels: it was packed before 0.3.10';
    expect((jsonDecode('$out') as JsonMap)['newest_feature'], {
      'value': {
        'base': {'round': 1, 'approved': false},
        'counts': {
          'changed': 0,
          'new': 0,
          'gone': 0,
          'uncompared': 2,
          'same': 0,
          'unseen': 0,
          'pixels_alone': 0,
        },
        'touched': [
          for (final f in [_home, _menu]) {'frame': '$f', 'change': 'uncompared', 'why': why},
        ],
      },
    });
  });

  test('status points an agent at --json for the frames a feature touched, and says when it '
      'touched none', () {
    expect(
      [
        for (final n in [0, 1, 2]) jsonListsTouched(n),
      ],
      [
        'It touched no frame.',
        '--json lists the frame it touched.',
        '--json lists the 2 frames it touched.',
      ],
    );
  });

  test('a round names the feature it was packed for, and pull --feature lists the marks raised '
      'on its rounds alone (DESIGN D33)', () async {
    expect(
      await galley(['pack', '--feature', 'checkout-v2', '--pr', '#12', '--branch', 'feat/co']),
      0,
      reason: '$err',
    );
    expect('$out', contains('Feature: checkout-v2 (PR #12, branch feat/co).'));
    expect(jsonDecode(File('${store().roundPath(1)}/feature.json').readAsStringSync()), {
      'name': 'checkout-v2',
      'pr': '#12',
      'branch': 'feat/co',
    });
    await galley(['mark', '--frame', '$_home', '--node', '0', '--note', 'a', '--by', 'r']);

    expect(await galley(['pack']), 0, reason: '$err');
    expect('$out', contains('Round 2:'), reason: 'the population looked at');
    expect('$out', isNot(contains('Feature:')));
    expect((await store().readRound(2)).feature, isNull);
    await galley(['mark', '--frame', '$_home', '--node', '0', '--note', 'b', '--by', 'r']);

    final of = await pull(['--feature', 'checkout-v2']);
    expect(placed(of), ['m1 exact'], reason: 'm2 was raised on round 2, which names none');
    expect(of['feature'], 'checkout-v2');
    expect(of['feature_unknown'], isEmpty);
    expect(of['of_other_features'], 1, reason: 'm2');
    // Round 1 is its newest, with no earlier round to compare with (DESIGN D37).
    expect((of['feature_newest'] as Map)['round'], 1);
    expect(
      ((of['feature_newest'] as Map)['touched'] as Map)['value'],
      containsPair('base', {'none': isA<String>()}),
    );
    expect(placed(await pull()), ['m1 exact', 'm2 raised']);

    expect(await galley(['pull', '--feature', 'checkout-v2']), 0, reason: '$err');
    expect('$out', allOf(contains('m1  open'), isNot(contains('m2'))));
    expect(
      '$out',
      startsWith(
        'What round 1, the newest of feature checkout-v2, touched: Compared with no round',
      ),
    );
    expect('$out', endsWith('\n1 mark of other features, or of none, left out.\n'));
    // A name no round was pushed for, mistyped most often, is refused, and the names the
    // rounds were pushed for are given; with --json too.
    for (final json in [false, true]) {
      expect(await galley(['pull', '--feature', 'checkout v2', if (json) '--json']), 1);
      expect('$out', isEmpty);
      expect(
        '$err',
        'galley: no round was pushed for feature "checkout v2"; the rounds were pushed for '
            'checkout-v2\n',
      );
    }

    // A feature a round was pushed for with nothing waiting says so, under what its newest
    // round touched: against round 2, whose frames have no digest of their pixels here, so
    // none is compared, and each is listed as the feature's rather than as the same.
    expect(await galley(['pack', '--feature', 'search']), 0, reason: '$err');
    const search =
        'What round 3, the newest of feature search, touched: Compared with round 2, not '
        'approved (no earlier round of another feature, or of none, is approved): 0 changed · '
        '0 new · 0 gone · 2 not compared · 0 the same.\n'
        '--json lists the 2 frames it touched.\n';
    expect(await galley(['pull', '--feature', 'search']), 0, reason: '$err');
    expect(
      '$out',
      '${search}No mark of feature search is waiting on an answer.\n'
          '2 marks of other features, or of none, left out.\n',
    );

    // A mark file written by hand is placed by no round, so none says where it was raised: it
    // is named, not dropped.
    File('${store().path}/marks/m9.json')
        .writeAsStringSync(jsonEncode(store().mark('m2')!.toJson()..['id'] = 'm9'));
    expect(await galley(['pull', '--feature', 'search']), 0, reason: '$err');
    expect(
      '$out',
      '${search}m9  may be of feature search: the round it was raised on is not recorded\n'
          '2 marks of other features, or of none, left out.\n',
    );

    // A round that does not read may have been pushed for any feature: it is named, and the
    // name is not said to be absent, only not found. Round 3, pushed for search, is one no mark
    // was raised on or is now placed in, once round 4 is packed.
    expect(await galley(['pack']), 0, reason: '$err');
    File('${store().roundPath(3)}/feature.json').writeAsStringSync('{');
    expect(await galley(['pull', '--feature', 'onboarding']), 1);
    expect(
      '$err',
      allOf(
        startsWith(
          'galley: no round read was pushed for feature "onboarding"; those read were pushed '
          'for checkout-v2. 1 of the 4 rounds did not read, and may have been: round 3, ',
        ),
        endsWith('\n'),
      ),
    );
    // Round 3 may be checkout-v2's newest too: round 1 is found, and what it touched is not
    // said as if it were the newest.
    expect(await galley(['pull', '--feature', 'checkout-v2']), 0, reason: '$err');
    expect(
      '$out',
      startsWith(
        'What round 1, the newest of feature checkout-v2, touched is not known: a newer round '
        'does not read, and may be its newest: round 3, ',
      ),
    );
  });

  test(
    'a feature\'s links without its name, or a blank one, are refused before rendering',
    () async {
      for (final (args, says) in [
        (['--pr', '#12'], '--pr names a link of a feature: give --feature too'),
        (['--feature', 'checkout-v2', '--ticket', ' '], '--ticket is blank'),
        (['--feature', 'two\nlines'], '--feature is more than one line'),
      ]) {
        expect(await galley(['pack', ...args]), 64, reason: '$args');
        expect('$err', contains(says));
        expect(renderedWith, isNull, reason: 'refused before the galley test ran');
      }
      expect(store().nextRound(), 1);
    },
  );

  test('what is refused, and how', () async {
    expect(await galley(['pull']), 0);
    expect('$out', contains('Nothing is waiting on an answer.'));
    expect(
      await galley(['mark', '--frame', '$_home', '--node', '0', '--note', 'x', '--by', 'r']),
      1,
    );
    expect('$err', contains('has no rounds yet'));

    await galley(['pack']);
    expect(await galley(['mark', '--frame', '$_home', '--node', '0', '--note', 'x']), 64);
    expect('$err', contains('--by'));
    expect(await galley(['mark', '--frame', '$_home', '--note', 'x', '--by', 'r']), 64);
    expect(
      await galley(['mark', '--frame', '$_home', '--node', '0', '--note', ' ', '--by', 'r']),
      1,
      reason: 'a blank note is refused by LocalGalley, which galley serve shares',
    );
    expect('$err', contains('a mark says what is wrong'));
    expect(
      await galley(['mark', '--frame', '$_home', '--node', '0', '--note', 'x', '--by', ' ']),
      64,
    );
    expect(store().marks(), isEmpty, reason: 'nothing refused was saved');
    expect(
      await galley(['mark', '--frame', '$_home', '--node', '7', '--note', 'x', '--by', 'r']),
      1,
    );
    expect('$err', contains('no widget at 7'));
    final gone = FrameKey({'screen': 'gone', 'device': 'pixel-7'});
    expect(
      await galley(['mark', '--frame', '$gone', '--node', '0', '--note', 'x', '--by', 'r']),
      1,
    );

    await galley(['mark', '--frame', '$_home', '--node', '0', '--note', 'x', '--by', 'r']);
    expect(await galley(['answer', 'm1', 'fixed', '--commit', 'abcdef1', '--by', 'c']), 1);
    expect('$err', contains('is not a commit'));
    expect(await galley(['answer', 'm1', 'fixed', '--by', 'c']), 64);
    expect(await galley(['answer', 'm1', 'wont-fix', '--by', 'c']), 64, reason: 'needs a note');
    expect(await galley(['answer', 'm9', 'question', '--note', 'q', '--by', 'c']), 1);
    expect(await galley(['verify', 'm1', '--by', 'r']), 1);
    expect('$err', contains('mark m1 is open, and cannot be verified now'));
    expect(await galley(['reopen', 'm1', '--note', 'still', '--by', 'r']), 1);
    expect(store().mark('m1')!.history, isEmpty, reason: 'nothing refused was recorded');

    expect(await galley(['answer', 'm1', 'question', '--note', 'which edge?', '--by', 'c']), 0);
    expect(await galley(['answer', 'm1', 'question', '--note', 'again', '--by', 'c']), 1);
    expect('$err', contains('mark m1 is answered, and cannot be answered now'));
    expect(await galley(['reopen', 'm1', '--by', 'r']), 64, reason: 'a reopen says why');
    expect(await galley(['reopen', 'm1', '--note', 'the left', '--by', 'r']), 0);
    expect(store().mark('m1')!.status, MarkStatus.reopened);

    expect(await galley(['answer', 'm1', 'wont-fix', '--note', 'by design', '--by', 'c']), 0);
    final last = store().mark('m1')!.history.last as Answered;
    expect((last.answer.kind, last.answer.note), (AnswerKind.wontFix, 'by design'));

    expect(
      await galley(['mark', '--frame', '$_menu', '--node', '0.1', '--note', 'x', '--by', 'r']),
      0,
    );
    expect('$out', contains('raised on Badge'));
  });

  test('withdraw takes back a mark by whoever raised it, and keeps it', () async {
    await galley(['pack']);
    await galley(['mark', '--frame', '$_home', '--node', '0', '--note', 'a test', '--by', 'r']);
    expect(await galley(['withdraw', 'm1', '--by', 'r']), 64, reason: 'a withdrawal says why');
    expect(await galley(['withdraw', 'm1', '--note', 'mine now', '--by', 'c']), 1);
    expect('$err', contains('mark m1 was raised by r, and only they can withdraw it'));
    expect(store().mark('m1')!.history, isEmpty, reason: 'nothing refused was recorded');

    expect(await galley(['withdraw', 'm1', '--note', 'only trying it', '--by', 'r']), 0);
    expect('$out', contains('m1: withdrawn'));
    final m = store().mark('m1')!;
    expect((m.status, m.note, m.history.length), (MarkStatus.withdrawn, 'a test', 1));
    expect(await galley(['withdraw', 'm1', '--note', 'again', '--by', 'r']), 1);
    expect('$err', contains('mark m1 is withdrawn, and cannot be withdrawn now'));

    // Kept, and carried: the next round still places it, and pull leaves it out of the queue.
    await galley(['pack']);
    expect(store().placements(2)!.of('m1'), isNotNull);
    expect((await pull())['items'], isEmpty);
    final all = (await pull(['--all']))['items']! as List;
    expect([for (final i in all.cast<JsonMap>()) (i['id'], i['status'])], [('m1', 'withdrawn')]);
  });

  test('pack passes what follows -- to flutter test, and nothing when nothing does', () async {
    expect(await galley(['pack']), 0, reason: '$err');
    expect(renderedWith, isEmpty);
    expect(await galley(['pack', '--', '--run-skipped', '--name', 'home']), 0, reason: '$err');
    expect(renderedWith, ['--run-skipped', '--name', 'home']);
  });

  test('--help is an answer, on the context\'s out', () async {
    expect(await galley(['--help']), 0);
    expect('$out', contains('Available commands:'));
    expect(await galley(['pack', '--help']), 0);
    expect('$out', contains('--test'));
  });

  test('reviewers names who may give a verdict here, and verdict --via says which agent gave '
      'one for a reviewer (DESIGN D50)', () async {
    await galley(['pack']);
    expect(await galley(['reviewers']), 0, reason: '$err');
    expect(
      '$out',
      'Who reviews this galley is not known: its owner has not named them: run '
          '`galley reviewers --add <name>`.\n',
    );
    expect(await galley(['verdict', '--approve', '--by', 'Rae']), isNot(0));
    expect('$err', contains('only a reviewer gives a verdict, and who reviews this galley is not'));
    expect(await galley(['reviewers', '--add', 'Rae']), 64, reason: 'who is changing it');
    expect('$err', contains('say who: --by <name>'));

    expect(await galley(['reviewers', '--add', 'Rae', '--add', 'Cy', '--by', 'Owner']), 0);
    expect('$out', 'Reviewers: Cy, Rae.\n');
    expect(await galley(['reviewers', '--json']), 0, reason: '$err');
    expect(jsonDecode('$out'), {
      'reviewers': {
        'value': ['Cy', 'Rae'],
      },
    });
    expect(await galley(['reviewers', '--remove', 'Lee', '--by', 'Owner']), isNot(0));
    expect('$err', contains('Lee is not a reviewer of this galley: Cy, Rae'));

    expect(await galley(['changes', '--json']), 0, reason: '$err');
    final token = (jsonDecode('$out') as JsonMap)['token']! as String;
    // An agent under its own name is refused; giving it for a reviewer, it is kept as theirs.
    expect(await galley(['verdict', '--approve', '--by', 'crawler-3']), isNot(0));
    expect('$err', contains('crawler-3 is not one of this galley\'s: Cy, Rae'));
    expect(await galley(['verdict', '--approve', '--by', 'Rae', '--via', 'claude']), 0);
    expect('$out', 'Rae (via claude) approved round 1.\n');
    final code = await runGalley(
      ['--app', dir.path, 'verdict', '--ask-changes', '--json'],
      GalleyContext(
        out: out..clear(),
        err: err..clear(),
        newId: () => 'unused',
        environment: const {'GALLEY_BY': 'Cy', 'GALLEY_VIA': 'helper'},
      ),
    );
    expect(code, 0, reason: '$err');
    expect(((jsonDecode('$out') as JsonMap)['verdict'] as JsonMap)['via'], 'helper');
    expect([for (final v in store().verdicts()) '${v.by} ${v.via}'], ['Rae claude', 'Cy helper']);
    expect(await galley(['changes', '--since', token]), 0, reason: '$err');
    expect('$out', contains('Rae (via claude) approved round 1 at '));
    expect('$out', contains('Cy (via helper) asked for changes on round 1 at '));

    expect(await galley(['reviewers', '--remove', 'Cy', '--remove', 'Rae', '--by', 'Owner']), 0);
    expect('$out', 'This galley has no reviewers: no verdict is taken until one is named.\n');
  });

  test('GALLEY_BY stands in for --by', () async {
    await galley(['pack']);
    final code = await runGalley(
      ['--app', dir.path, 'mark', '--frame', '$_home', '--node', '0', '--note', 'x'],
      GalleyContext(
        out: out,
        err: err,
        newId: () => 'mb',
        environment: const {'GALLEY_BY': 'owner'},
      ),
    );
    expect(code, 0, reason: '$err');
    expect(store().mark('mb')!.by, 'owner');
  });
}
