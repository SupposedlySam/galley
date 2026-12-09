import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/explore.dart';
import 'package:galley/src/packer.dart';
import 'package:galley_core/galley_core.dart';

/// Runs a whole round of the toy host in a child `flutter test`, and reads what it wrote. Slow
/// (one child process), and the only test that exercises `galley()` itself: the setUpAll, the
/// one test per frame, the double render, the files and the index.
void main() {
  late Directory out;
  late ProcessResult run;
  late DateTime started;

  setUpAll(() async {
    started = DateTime.now().toUtc();
    out = Directory.systemTemp.createTempSync('galley_round_');
    final flutter = '${Platform.environment['FLUTTER_ROOT']}/bin/flutter';
    run = await Process.run(flutter, [
      'test',
      'test/e2e/toy_round.dart',
      '--dart-define=GALLEY_OUT=${out.path}',
    ]);
  });

  tearDownAll(() => out.deleteSync(recursive: true));

  FrameRecord record(String path) =>
      FrameRecord.fromJson(jsonDecode(File('${out.path}/$path').readAsStringSync()), path);

  test('round.json names the commit, the tree state and the Flutter that rendered it', () {
    final round = RoundProvenance.fromJson(
      jsonDecode(File('${out.path}/round.json').readAsStringSync()),
      'round.json',
    );
    final head = Process.runSync('git', ['rev-parse', 'HEAD']);
    expect((round.commit as Known<String>).value, '${head.stdout}'.trim());
    final status = Process.runSync('git', ['status', '--porcelain']);
    expect((round.dirty as Known<bool>).value, '${status.stdout}'.trim().isNotEmpty);
    expect(round.format, RoundFormat.current);
    expect(round.producer.name, Producer.flutter);
    expect((round.producer.version as Known<String>).value, matches(RegExp(r'^\d+\.\d+\.\d+')));
    expect((round.producer.runtime as Known<String>).value, startsWith('dart '));
    expect(round.hotspotId, HotspotIdRung.source);
    expect(round.has(Capability.hotspots), isTrue);
    expect(round.at.isAfter(started), isTrue, reason: '${round.at} vs $started');
  });

  test('every planned frame has a record, and the index lists exactly those', () {
    final index = _index(out);
    final listed = index.frames;
    // 8 subjects on 2 devices, the other axes single-valued: 8 essential frames plus pairwise
    // cover of subject × device adds the 8 on the small phone. And the screen after the one
    // tap that changes a screen in place, and after the pick that changes that one, the host's
    // depth of two, on each device of that screen (DESIGN D23). And the long list's second page,
    // with the screen after the tap that changes it there (DESIGN D25). And the draft's four
    // screens after taps, two of them the review only a tap opens (DESIGN D26): 32 in all.
    expect(index.planned, 32);
    expect(listed, hasLength(32));
    expect(index.missing, 0);
    final onDisk = Directory('${out.path}/records').listSync().map((f) => f.uri.pathSegments.last);
    expect(onDisk.map((f) => 'records/$f'), unorderedEquals(listed));
  });

  test('a settled frame is rendered, with its png, its tree and its landing', () {
    final paths = _listed(out).where((p) => p.contains('screen=home'));
    expect(paths, hasLength(2));
    for (final p in paths) {
      final r = record(p);
      expect(r.status, FrameStatus.rendered, reason: '$p: ${r.errors}');
      expect((r.landing as LandedAt).uri, Uri.parse('/home'));
      final png = File('${out.path}/${r.image}').readAsBytesSync();
      expect(png.sublist(1, 4), utf8.encode('PNG'));
      final tree = FrameTree.fromJson(
        jsonDecode(File('${out.path}/${r.tree}').readAsStringSync()),
        r.tree!,
      );
      expect(tree.nodes.map((n) => n.type), contains('HomeScreen'));
      expect(r.device.provenance, Provenance.assumed);
    }
  });

  test("a named screen's frames carry its name, and the others none", () {
    final records = [for (final p in _listed(out)) record(p)];
    expect(records.where((r) => r.uri.path == '/home'), hasLength(2));
    for (final r in records) {
      expect(r.screenName, r.uri.path == '/home' ? 'Home' : isNull, reason: '${r.key}');
    }
  });

  test('every frame with an image has a digest of its pixels, and frames that look different '
      'have different ones', () {
    final records = [for (final p in _listed(out)) record(p)];
    final withImage = records.where((r) => r.image != null).toList();
    expect(withImage, hasLength(32), reason: 'the population looked at');
    expect(withImage.map((r) => r.pixels), everyElement(matches(RegExp(r'^[0-9a-f]{64}$'))));
    expect(
      withImage.map((r) => r.pixels).toSet(),
      hasLength(32),
      reason:
          'eight screens, two after-states, a page and the screen after a tap on it, and the '
          "draft's four, on two devices: no two have the same pixels",
    );
  });

  test('every frame that rendered has a digest of its semantics, and an error frame none '
      '(DESIGN D37)', () {
    final records = [for (final p in _listed(out)) record(p)];
    final errors = records.where((r) => r.status == FrameStatus.error).toList();
    final rendered = records.where((r) => r.status != FrameStatus.error).toList();
    // The population: both kinds are there, or one half of this proves nothing.
    expect(errors.map((r) => r.uri.path).toSet(), {'/drift', '/leaving'});
    expect(rendered, hasLength(records.length - errors.length));
    expect(rendered.length, greaterThan(20));
    final murmur = rendered.where((r) => r.uri.path == '/murmur').toList();
    expect(murmur, hasLength(2), reason: 'one on each device');
    // Its two renders say different words to a screen reader: no digest, so no round reads a
    // change it did not make. Rendered still, as its pixels are the same.
    expect(murmur.map((r) => r.semantics), everyElement(isNull));
    expect(
      rendered.where((r) => r.uri.path != '/murmur').map((r) => r.semantics),
      everyElement(matches(RegExp(r'^[0-9a-f]{64}$'))),
    );
    expect(errors.map((r) => r.semantics), everyElement(isNull));
    final home = rendered.where((r) => r.uri.path == '/home' && r.after == null).toList();
    expect(home, hasLength(2), reason: 'one on each device');
    expect(home.first.semantics, isNot(home.last.semantics), reason: 'its button is elsewhere');
  });

  test('a kept round records what each frame offers to tap, and an error frame records none', () {
    final records = [for (final p in _listed(out)) record(p)];
    expect(records, hasLength(32), reason: 'the population looked at');
    for (final r in records) {
      switch (r.uri.path) {
        case '/opening' when r.after == null:
          // The one button, which opens a panel in place: captured as a frame of its own.
          final open = r.hotspots!.single;
          expect(open.label, 'Open', reason: '${r.key}');
          expect((open.leads as ChangesHere).after, HotspotExplorer.afterOf(open.id));
        case '/opening':
          // The screens after it: its button is there still, followed from there, and changes
          // nothing, the panel being open. The pick changes the screen every time: captured
          // from the first of them, one tap deep, and said from the second, at the depth.
          final [open, pick] = r.hotspots!;
          expect(open.label, 'Open', reason: '${r.key}');
          expect(open.leads, isA<StaysHere>(), reason: '${r.key}');
          final deep = r.key.taps.length;
          expect(pick.label, 'Pick (${deep - 1})', reason: '${r.key}');
          expect(
            (pick.leads as ChangesHere).after,
            deep == 1 ? r.key.afterTap(HotspotExplorer.afterOf(pick.id))[FrameKey.afterAxis] : null,
            reason: '${r.key}',
          );
        case '/home':
          // The one button, found on both devices with one id, and followed: it does nothing.
          final go = r.hotspots!.single;
          expect(go.label, 'Go', reason: '${r.key}');
          expect(go.id, matches(RegExp(r'^test/support/toy_app\.dart:\d+:\d+#0$')));
          expect(go.leads, isA<StaysHere>(), reason: '${r.key}');
        case '/img':
          // Recorded, and nothing to tap: empty, not null.
          expect(r.hotspots, isEmpty, reason: '${r.key}');
          expect(r.hotspots, isNotNull);
        case '/long' when r.key.page == 0:
          // The first page, scrolled to the top: its button is below the fold, not offered.
          expect(r.hotspots, isEmpty, reason: '${r.key}');
        case '/long' when r.after == null:
          // The page below it, where the button is, and followed there (DESIGN D25).
          final open = r.hotspots!.single;
          expect(open.label, 'Open', reason: '${r.key}');
          expect(
            (open.leads as ChangesHere).after,
            r.key.afterTap(HotspotExplorer.afterOf(open.id))[FrameKey.afterAxis],
          );
        case '/long':
          // The screen after it, the button there still, changing nothing more.
          expect(r.hotspots!.single.leads, isA<StaysHere>(), reason: '${r.key}');
        case '/draft' || '/review':
          // Its own test (DESIGN D26).
          expect(r.hotspots, isNotEmpty, reason: '${r.key}');
        case '/murmur':
          expect(r.hotspots, isEmpty, reason: '${r.key}');
        case '/drift' || '/leaving':
          expect(r.hotspots, isNull, reason: '${r.key}');
        default:
          fail('a frame of ${r.uri}, which the toy round does not show');
      }
    }
    final ids = {for (final r in records) ...?r.hotspots?.map((h) => h.id)};
    expect(
      ids,
      hasLength(10),
      reason: "ten buttons, the draft's two and its review's four among them, one id each",
    );
  });

  test('the screen after a tap that changes it in place is a frame of its own, on each device '
      'of the frame tapped, settled, and so is the screen after a change there, to the '
      "host's depth (DESIGN D23)", () {
    final records = {for (final p in _listed(out)) record(p).key: record(p)};
    final afters = [
      for (final r in records.values)
        if (r.after != null && r.uri.path == '/opening') r,
    ];
    expect(afters, hasLength(4), reason: 'two taps deep, on each of two devices');
    for (final a in afters) {
      final before = records[a.before]!;
      expect(before.key.taps, hasLength(a.key.taps.length - 1), reason: '${a.key}');
      // Keyed by the tap, on the frame it was tapped on: every other axis is the frame's.
      final tap = before.hotspots!.singleWhere((h) => h.id == a.after!.id);
      expect(a.key, before.key.afterTap(HotspotExplorer.afterOf(tap.id)));
      expect((tap.leads as ChangesHere).after, a.key[FrameKey.afterAxis]);
      expect(a.device.name, before.device.name);
      expect(a.status, FrameStatus.rendered, reason: '${a.key}: ${a.errors}');
      expect((a.landing as LandedAt).uri, Uri.parse('/opening'));
      expect(a.pixels, isNot(before.pixels));
      // Each tap of the chain is the one its frame records, first to last.
      expect(
        [?before.after?.label, a.after!.label],
        switch (a.key.taps.length) {
          1 => ['Open'],
          _ => ['Open', 'Pick (0)'],
        },
      );
      final tree = FrameTree.fromJson(
        jsonDecode(File('${out.path}/${a.tree}').readAsStringSync()),
        a.tree!,
      );
      final panel = tree.nodes.singleWhere((n) => n.type == 'OpenedPanel');
      expect(panel.rect.height, 200, reason: 'captured opened, not mid-animation');
    }
    // No other frame has one but the long list's, on its page (its own test): a tap that leads
    // away, or changes nothing, is not captured. And none is three taps deep, though the pick
    // there changes the screen: the depth bounds it.
    expect(
      records.keys.where(
        (k) => k[FrameKey.afterAxis] != null && !{'long', 'draft'}.contains(k['screen']),
      ),
      hasLength(4),
    );
    expect({for (final k in records.keys) k.taps.length}, {0, 1, 2});
  });

  test('what is below the fold is a page of its own, to the depth the host sets, and the screen '
      'after a tap on a page is captured on that page (DESIGN D25)', () {
    final records = {for (final p in _listed(out)) record(p).key: record(p)};
    final long = [
      for (final r in records.values)
        if (r.uri.path == '/long') r,
    ];
    expect(long, hasLength(6), reason: 'two pages and the screen after a tap, on two devices');
    for (final r in long) {
      expect(r.status, FrameStatus.rendered, reason: '${r.key}: ${r.errors}');
    }
    final pages = long.where((r) => r.after == null).toList();
    expect({for (final r in pages) r.key.page}, {0, 1});
    for (final first in pages.where((r) => r.key.page == 0)) {
      // The first page says there is more, and that it was captured: its next page is a frame.
      expect(first.below!.more, isTrue, reason: '${first.key}');
      expect(first.below!.captured, isTrue, reason: '${first.key}');
      final next = records[first.key.onPage(1)]!;
      expect(next.device.name, first.device.name);
      expect(next.pixels, isNot(first.pixels));
      // The host's depth is one page: the second says there is more still, and that it was not
      // captured. No third page is a frame.
      expect(next.below!.more, isTrue, reason: '${next.key}');
      expect(next.below!.captured, isFalse, reason: '${next.key}');
      expect(records[first.key.onPage(2)], isNull);
    }
    // Every other frame, an error's aside, measured nothing below: none of them scrolls.
    for (final r in records.values) {
      if (r.uri.path == '/long') continue;
      expect(r.below, r.status == FrameStatus.error ? isNull : Below(0), reason: '${r.key}');
    }
    // The screen after the tap is on the page it was tapped on, keyed with both.
    final after = long.where((r) => r.after != null).toList();
    expect(after, hasLength(2));
    for (final a in after) {
      expect(a.key.page, 1, reason: '${a.key}');
      expect(records[a.before]!.key.page, 1);
      expect(a.pixels, isNot(records[a.before]!.pixels));
    }
  });

  test('a tap to a screen only a tap opens captures the screen after it, landing where the tap '
      'went, and its own taps are followed from there, to the depth (DESIGN D26)', () {
    final records = {for (final p in _listed(out)) record(p).key: record(p)};
    final draft = [
      for (final r in records.values)
        if (r.key['screen'] == 'draft') r,
    ];
    expect(draft, hasLength(10), reason: 'the draft and four screens after taps, on two devices');
    for (final r in draft) {
      expect(r.status, FrameStatus.rendered, reason: '${r.key}: ${r.errors}');
      // Where each frame is meant to be is where it landed: the review, once a tap opened it.
      expect((r.landing as LandedAt).uri, r.uri, reason: '${r.key}');
    }
    String chainOf(FrameRecord r) =>
        [for (var k = r; k.after != null; k = records[k.before]!) k.after!.label].reversed
            .join(' > ');
    Map<String, Lead> leadsOf(FrameRecord r) => {for (final h in r.hotspots!) h.label!: h.leads};
    final byChain = <String, Set<String>>{};
    for (final r in draft) {
      byChain.putIfAbsent(chainOf(r), () => {}).add(r.uri.path);
    }
    expect(byChain, {
      '': {'/draft'},
      'Strong': {'/draft'},
      'Review': {'/review'},
      'Strong > Review': {'/review'},
      'Review > Save': {'/review'},
    });

    for (final r in draft) {
      final leads = leadsOf(r);
      switch (chainOf(r)) {
        case '':
          final review = leads['Review']! as LeadsTo;
          expect(review.uri, Uri.parse('/review'));
          expect(review.after, isNotNull, reason: 'captured, one tap deep');
          expect(leads['Strong']!.after, isNotNull);
        case 'Strong':
          expect(leads['Strong'], isA<StaysHere>());
          expect((leads['Review']! as LeadsTo).after, isNotNull, reason: 'two taps deep');
        case 'Review':
          expect(leads['Edit'], isA<GoesBack>(), reason: 'back to the draft it left');
          expect(leads['Start over'], isA<GoesBack>(), reason: 'a fresh draft is that draft');
          expect(leads['Save']!.after, isNotNull, reason: 'a change in place, two taps deep');
          expect((leads['Done']! as LeadsTo).after, isNull, reason: 'home opens by its uri');
        case 'Strong > Review':
          expect(leads['Edit'], isA<GoesBack>(), reason: 'back to the strong draft');
          expect((leads['Start over']! as LeadsTo).uri, Uri.parse('/draft'));
          expect(leads['Save'], isA<ChangesHere>());
          expect(leads['Save']!.after, isNull, reason: 'past the depth: said');
        case 'Review > Save':
          // The screen before the last tap is the review unsaved: the draft is not it.
          expect((leads['Edit']! as LeadsTo).uri, Uri.parse('/draft'));
          expect(leads['Save'], isA<StaysHere>());
      }
      // Each frame a tap made is the frame its tap names, as a change in place is.
      if (r.after case final tap?) expect(tap.leads.after, r.key[FrameKey.afterAxis]);
    }
  });

  test('an image frame names its placeholder', () {
    final r = record(_listed(out).firstWhere((p) => p.contains('screen=img')));
    expect(r.status, FrameStatus.rendered, reason: '${r.errors}');
    expect(r.findings.map((f) => f.kind), contains('network-image'));
  });

  test('a frame that renders differently twice is an error naming the culprit', () {
    final drift = _listed(out).where((p) => p.contains('screen=drift')).toList();
    expect(drift, hasLength(2));
    for (final p in drift) {
      final r = record(p);
      expect(r.status, FrameStatus.error);
      expect(r.errors.single, contains('rendered differently twice'));
      expect(r.errors.single, contains("culprit: Text([<'drift'>])"));
      expect(r.errors.single, contains('toy_app.dart'));
    }
  });

  test('a frame that throws as it is taken down is an error saying so', () {
    // Flutter reports a throwing dispose while it finalizes the tree, outside the render. Before
    // 0.5.4 that failed the frame's test after its record was written as rendered: the round
    // counted 0 errors and its test exited 1.
    final leaving = _listed(out).where((p) => p.contains('screen=leaving')).toList();
    expect(leaving, hasLength(2));
    for (final p in leaving) {
      final r = record(p);
      expect(r.status, FrameStatus.error, reason: p);
      expect(r.errors.single, startsWith('taking the frame down threw: '));
      expect(r.errors.single, contains('gone on leaving'));
      expect(r.image, isNotNull, reason: 'it rendered: the reviewer sees what it drew');
    }
  });

  test('the child run fails, and its failures are the error frames and only those', () {
    expect(run.exitCode, isNot(0));
    final stdout = run.stdout as String;
    final headlines = RegExp(r'Galley frame\s+(\S+)\s+is an error').allMatches(stdout).toList();
    expect(headlines, hasLength(4), reason: stdout);
    expect(
      headlines.map((m) => RegExp(r'screen=(\w+)').firstMatch(m.group(1)!)!.group(1)),
      unorderedEquals(['drift', 'drift', 'leaving', 'leaving']),
    );
    // Every failed test is a frame the summary counts: none failed outside a record.
    final failed = RegExp(r'^\d\d:\d\d \+\d+ -(\d+): Some tests failed', multiLine: true);
    expect(failed.firstMatch(stdout)?.group(1), '4', reason: stdout);
  });

  test('the child run says where the round went', () {
    final stdout = run.stdout as String;
    expect(stdout, contains('Galley: wrote 32 of 32 planned frames (4 errors) to ${out.path}'));
  });

  test('costs.json says what each frame cost, and the summary sums it (DESIGN D27)', () {
    final costs = jsonDecode(File('${out.path}/costs.json').readAsStringSync()) as Map;
    final byKey = {for (final f in costs['frames'] as List) (f as Map)['key']: f};
    final records = [for (final p in _listed(out)) record(p)];
    // The population: one entry for each frame kept, and none for anything else.
    expect(byKey.keys, unorderedEquals([for (final r in records) '${r.key}']));
    for (final r in records) {
      final f = byKey['${r.key}'] as Map;
      final capture = f['capture'] as Map, explore = f['explore'] as Map;
      // Rendered twice (D4); a tap on it followed at most once, and none on an error frame.
      expect(capture['renders'], 2, reason: '${r.key}');
      expect(capture['follows'], 0, reason: '${r.key}');
      expect(explore['follows'], lessThanOrEqualTo(r.hotspots?.length ?? 0), reason: '${r.key}');
      expect(explore['renders'], 0, reason: '${r.key}');
      expect(capture['freezes'], r.status == FrameStatus.frozen ? 2 : 0, reason: '${r.key}');
      for (final c in [capture, explore]) {
        expect(c['wallMs'], greaterThanOrEqualTo(0));
        expect(c['mountMs'], lessThanOrEqualTo(c['wallMs'] as int), reason: '${r.key}');
      }
    }
    // Each tap followed once for its screen, whichever device's frame found it first: a lead
    // is known across the axes a tap does not depend on (HotspotExplorer.screenOf).
    final followed = {
      for (final r in records)
        for (final h in [...?r.hotspots]) '${HotspotExplorer.screenOf(r.key)}|${h.id}',
    };
    expect(followed, isNotEmpty, reason: 'the loop above would pass vacuously');
    final follows = byKey.values.fold<int>(
      0,
      (n, f) => n + ((f['explore'] as Map)['follows'] as int),
    );
    expect(follows, followed.length);
    final stdout = run.stdout as String;
    expect(stdout, matches(RegExp(r'Galley: the frames took \d+\.\d s; \d+\.\d s of it')));
  });

  test(
    'the round passes the check every producer\'s round must pass (open round format)',
    () async {
      // The Flutter producer is the format's first producer: what `galley pack --check` asks of
      // one that is not Flutter, a round Flutter writes must already give.
      final check = await RoundCheck.of(_DirectoryFiles(out), exists: _exists(out));
      expect(check.problems, isEmpty);
      expect(check.passes, isTrue);
      expect(check.round!.frames, hasLength(32));
      expect(check.notes, ['32 of 32 planned frames written, 4 of them errors']);
    },
  );

  group('a round whose capture throws and whose tests run past flutter_test\'s limit (DESIGN '
      'D28)', () {
    late Directory threw;
    late ProcessResult child;

    setUpAll(() async {
      threw = Directory.systemTemp.createTempSync('galley_threw_');
      child = await Process.run('${Platform.environment['FLUTTER_ROOT']}/bin/flutter', [
        'test',
        'test/e2e/threw_round.dart',
        '--dart-define=GALLEY_OUT=${threw.path}',
      ]);
    });

    tearDownAll(() => threw.deleteSync(recursive: true));

    test('the round, error frames and all, passes the check (open round format)', () async {
      final check = await RoundCheck.of(_DirectoryFiles(threw), exists: _exists(threw));
      expect(check.problems, isEmpty);
      expect(check.round!.frames.where((f) => f.record.status == FrameStatus.error), isNotEmpty);
    });

    List<FrameRecord> records() {
      final index = RoundManifest.fromJson(
        jsonDecode(File('${threw.path}/index.json').readAsStringSync()),
        'index.json',
      );
      expect(index.missing, 0, reason: 'every planned frame has a record\n${child.stdout}');
      return [
        for (final path in index.frames)
          FrameRecord.fromJson(jsonDecode(File('${threw.path}/$path').readAsStringSync()), path),
      ];
    }

    test('the capture that threw is an error frame saying what threw', () {
      final draft = records().where((r) => r.key.values['screen'] == 'draft').toList();
      expect(draft, isNotEmpty, reason: 'the host throws on the draft only');
      for (final r in draft) {
        expect(r.status, FrameStatus.error, reason: '${r.key}');
        expect(r.errors.first, startsWith('capturing it threw: Bad state: the host could not say'));
        expect(r.landing, isA<LandingUnknown>());
      }
      expect(child.exitCode, isNot(0), reason: 'an error frame fails its test');
    });

    test('the frames after it are captured, and none is stopped by a time limit', () {
      final opening = records().where((r) => r.key.values['screen'] == 'opening').toList();
      expect(opening, isNotEmpty);
      for (final r in opening) {
        expect(r.status, isNot(FrameStatus.error), reason: '${r.key}: ${r.errors}');
      }
      final stdout = child.stdout as String;
      expect(stdout, isNot(contains('Guarded function conflict')));
      expect(stdout, isNot(contains('TimeoutException')));
      // Only the draft's frames fail, and the late one whose app threw after a follow.
      final failed = RegExp(r'-(\d+): Some tests failed').firstMatch(stdout);
      final erring = {
        for (final r in records())
          if (r.status == FrameStatus.error) '${r.key.values['screen']} ${r.key.values['device']}',
      };
      expect(failed?.group(1), '${erring.length + 1}');
    });

    test('what the app throws once a follow is over fails its frame\'s test, saying so', () {
      final late = records().where((r) => r.key.values['screen'] == 'late').toList();
      expect(late, isNotEmpty);
      // Its records are not the stray's: the follows they hold were over when it was thrown.
      for (final r in late) {
        expect(r.status, isNot(FrameStatus.error), reason: '${r.key}: ${r.errors}');
      }
      final stdout = child.stdout as String;
      final said = RegExp(
        r'device=([\w-]+);[^\n]*screen=late[^\n]*:\s+thrown by the app after the render or '
        r'follow that started it: Bad state: the late flow failed',
      ).allMatches(stdout);
      // Said by the test of the first device, which followed its taps. The second's leads are
      // the first's (HotspotExplorer.screenOf): it follows none, so its app throws nothing.
      expect([for (final m in said) m.group(1)], ['pixel-7']);
      expect(late.map((r) => r.key.values['device']), containsAll(['pixel-7', 'small-phone']));
      // And it was not stopped on flutter_test's assertion, as before DESIGN D31.
      expect(stdout, isNot(contains('_pendingExceptionDetails != null')));
    });
  });

  group('a filtered run', () {
    late Directory filtered;
    late ProcessResult filteredRun;

    setUpAll(() async {
      filtered = Directory.systemTemp.createTempSync('galley_filtered_');
      final flutter = '${Platform.environment['FLUTTER_ROOT']}/bin/flutter';
      // The two frames of the long screen, which capture 4 more beyond them: of the host's 16.
      filteredRun = await Process.run(flutter, [
        'test',
        'test/e2e/toy_round.dart',
        '--plain-name',
        'screen=long',
        '--dart-define=GALLEY_OUT=${filtered.path}',
      ]);
    });

    tearDownAll(() => filtered.deleteSync(recursive: true));

    test('plans what it ran, and says what the filter left out', () {
      final stdout = filteredRun.stdout as String;
      expect(filteredRun.exitCode, 0, reason: stdout);
      expect(
        stdout,
        contains(
          'Galley: wrote 6 of 6 planned frames (0 errors) to ${filtered.path}; '
          "14 of the host's 16 were left out by the test filter",
        ),
      );
      final index = _index(filtered);
      expect(index.planned, 6);
      expect(index.frames, hasLength(6));
      expect(index.missing, 0);
    });

    test('an unfiltered run says nothing of a filter', () {
      expect(run.stdout as String, isNot(contains('test filter')));
    });
  });

  group('FrameTally', () {
    test('counts the frames whose test began; the rest were filtered out', () {
      final tally = FrameTally(hostPlanned: 15)
        ..started()
        ..started()
        ..started();
      expect(tally.selected, 3);
      expect(tally.filteredOut, 12);
    });

    test('what a started frame captured is planned, and is not a frame the filter counts', () {
      final tally = FrameTally(hostPlanned: 16)
        ..started()
        ..started()
        ..captured(4);
      expect(tally.planned, 6);
      expect(tally.filteredOut, 14);
    });

    test('a frame that began and wrote no record is missing, not filtered out', () {
      final tally = FrameTally(hostPlanned: 3)
        ..started()
        ..started()
        ..started();
      final records = [_record('a'), _record('b')];
      final manifest = tally.manifestOf(records);
      expect(manifest.planned, 3);
      expect(manifest.frames, hasLength(2));
      expect(manifest.missing, 1);
      expect(
        tally.summaryOf(Directory('r'), records),
        'Galley: wrote 2 of 3 planned frames (0 errors) to r',
      );
    });

    test('a filtered run plans what began, and its manifest has nothing missing', () {
      final tally = FrameTally(hostPlanned: 15);
      final records = [for (var i = 0; i < 13; i++) _record('f$i')];
      for (final _ in records) {
        tally.started();
      }
      expect(tally.manifestOf(records).planned, 13);
      expect(tally.manifestOf(records).missing, 0);
      expect(
        tally.summaryOf(Directory('r'), records),
        'Galley: wrote 13 of 13 planned frames (0 errors) to r; '
        "2 of the host's 15 were left out by the test filter",
      );
    });
  });

  group('summary', () {
    test('a filter is named, with how many it left out of the host plan', () {
      final line = summary(
        out: Directory('build/r1'),
        planned: 13,
        hostPlanned: 15,
        filteredOut: 2,
        rendered: 13,
        errors: 0,
      );
      expect(
        line,
        'Galley: wrote 13 of 13 planned frames (0 errors) to build/r1; '
        "2 of the host's 15 were left out by the test filter",
      );
    });

    test('without an output directory, it says nothing was kept and how to keep it', () {
      final line = summary(out: null, planned: 155, rendered: 155, errors: 0);
      expect(line, startsWith('Galley: rendered 155 of 155 planned frames (0 errors) twice'));
      expect(line, contains('wrote nothing: GALLEY_OUT is not set'));
      expect(line, contains('--dart-define=GALLEY_OUT='));
    });

    test('with one, it names the directory and the count', () {
      final line = summary(out: Directory('build/r1'), planned: 7, rendered: 5, errors: 2);
      expect(line, 'Galley: wrote 5 of 7 planned frames (2 errors) to build/r1');
    });
  });

  test('fileName is the key with ; as ,', () {
    final key = FrameKey({'screen': 'home', 'device': 'pixel-7'});
    expect(fileName(key), 'device=pixel-7,screen=home');
  });
}

/// The round's index, read the way the CLI and the server read it.
RoundManifest _index(Directory out) => RoundManifest.fromJson(
  jsonDecode(File('${out.path}/index.json').readAsStringSync()),
  'index.json',
);

List<String> _listed(Directory out) => _index(out).frames;

/// A round directory, read as the CLI reads one.
final class _DirectoryFiles implements RoundFiles {
  _DirectoryFiles(this.root);
  final Directory root;

  @override
  Future<Object?> json(String path) async {
    final f = File('${root.path}/$path');
    if (!f.existsSync()) throw RoundFileMissing(path);
    return jsonDecode(f.readAsStringSync());
  }
}

Future<bool> Function(String) _exists(Directory root) =>
    (path) async => File('${root.path}/$path').existsSync();

FrameRecord _record(String screen) => FrameRecord(
  key: FrameKey({'screen': screen}),
  scenario: 'base',
  uri: Uri.parse('/$screen'),
  landing: LandedAt(Uri.parse('/$screen')),
  status: FrameStatus.rendered,
  device: DeviceProfile.pixel7,
  essential: true,
);
