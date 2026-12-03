import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley_core/galley_core.dart';
import 'package:galley_web/src/served_galley.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support.dart';

/// A `galley serve` stand-in that answers [routes] by path, and logs every request.
(ServedGalley, List<http.Request>) serve(
  Map<String, (int, Object)> routes, {
  String page = 'http://localhost:7399/?by=Owner',
}) {
  final asked = <http.Request>[];
  final client = MockClient((request) async {
    asked.add(request);
    final (status, body) = routes[request.url.path] ?? (404, {'error': 'no such route'});
    return http.Response(
      body is String ? body : jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );
  });
  return (ServedGalley(client, Uri.parse(page)), asked);
}

void main() {
  final home = keyOf('home', pixel7);

  test("every call goes to the page's server under /api, without the page's ?by=", () async {
    final (api, asked) = serve({
      '/api/galley': (
        200,
        {
          'rounds': [1, 2],
        },
      ),
      '/api/marks': (200, {'items': <Object>[], 'damaged': <Object>[]}),
    });

    expect(await api.rounds(), [1, 2]);
    final marks = await api.marks();
    expect(marks.placed, isEmpty);
    expect(marks.damaged, isEmpty);

    expect(asked.map((r) => '${r.method} ${r.url}'), [
      'GET http://localhost:7399/api/galley',
      'GET http://localhost:7399/api/marks',
    ]);
  });

  test("a frame's file name, with its = and ;, reaches the server as written", () async {
    final name = 'records/${home.toString().replaceAll(';', ',')};x.json';
    final url = ServedGalley(
      MockClient((_) async => http.Response('', 200)),
      Uri.parse('http://localhost:7399/?by=Owner'),
    ).file(3, name).url;

    expect(url.query, isEmpty);
    expect(url.pathSegments, ['api', 'rounds', '3', ...name.split('/')]);
    expect(Uri.parse('$url').pathSegments, url.pathSegments, reason: 'it survives printing');
  });

  test('a round is read file by file, and a 404 is a file that is not there', () async {
    final files = roundFiles([home]);
    final (api, asked) = serve({
      for (final MapEntry(:key, :value) in files.entries) '/api/rounds/1/$key': (200, value!),
    });

    final round = await api.round(1);

    expect(round.frames.map((f) => f.record.key), [home]);
    expect(round.frames.single.tree?.nodes.map((n) => n.type), ['App', 'FilledButton']);
    expect(round.provenance, isA<Unrecorded<RoundProvenance>>(), reason: 'round.json was 404');
    expect(asked.map((r) => r.url.path), containsAll(files.keys.map((k) => '/api/rounds/1/$k')));
  });

  test("a round's feature is its feature.json alone, none when that is a 404, and a refusal "
      'when it fails otherwise (DESIGN D33)', () async {
    final feature = RoundFeature('cart', pr: '#12');
    final (api, asked) = serve({
      ...{
        for (final MapEntry(:key, :value) in roundFiles([home]).entries)
          '/api/rounds/1/$key': (200, value!),
      },
      '/api/rounds/1/feature.json': (200, feature.toJson()),
      '/api/rounds/3/feature.json': (500, {'error': 'the galley is damaged: feature.json'}),
    });
    expect((await api.feature(1))?.toJson(), feature.toJson());
    expect(await api.feature(2), isNull);
    expect(asked.map((r) => r.url.path), [
      '/api/rounds/1/feature.json',
      '/api/rounds/2/feature.json',
    ], reason: 'no index, record or tree asked for');
    await expectLater(
      api.feature(3),
      throwsA(
        isA<Refused>().having((e) => e.message, 'message', 'the galley is damaged: feature.json'),
      ),
    );
  });

  test('a round file that fails for any other reason is a refusal, not a missing file', () async {
    final (api, _) = serve({
      '/api/rounds/1/index.json': (200, roundFiles([home])['index.json']!),
      '/api/rounds/1/round.json': (500, {'error': 'the galley is damaged: round.json'}),
    });
    await expectLater(
      api.round(1),
      throwsA(
        isA<Refused>()
            .having((e) => e.kind, 'kind', RefusalKind.damaged)
            .having((e) => e.message, 'message', 'the galley is damaged: round.json'),
      ),
    );
  });

  test('raising posts the frame, the widget, the point, the note and who', () async {
    final mark = buttonMark('m1', home, by: 'Owner');
    final button = treeWithButton(pixel7).nodes[1];
    final (api, asked) = serve({
      '/api/marks': (201, {'mark': mark.toJson(), 'node': button.toJson(), 'round': 3}),
    });

    final raised = await api.raise(
      frame: home,
      target: const AtNode([0], at: (x: 205, y: 326)),
      note: 'make it primary',
      by: 'Owner',
    );

    expect((raised.mark.id, raised.node.type, raised.round), ('m1', 'FilledButton', 3));
    expect(asked.single.method, 'POST');
    expect(asked.single.headers['Content-Type'], startsWith('application/json'));
    expect(jsonDecode(asked.single.body), {
      'frame': '$home',
      'node': [0],
      'at': [205, 326],
      'note': 'make it primary',
      'by': 'Owner',
    });
  });

  test("recording posts the event to the mark's events", () async {
    final mark = buttonMark('m 1', home);
    final (api, asked) = serve({
      // The path as it is sent: the id's space is encoded.
      '/api/marks/m%201/events': (200, {'mark': mark.toJson()}),
    });

    await api.record('m 1', (at) => Verified(by: 'Owner', at: at));

    expect(asked.single.url.path, '/api/marks/m%201/events');
    expect(jsonDecode(asked.single.body), {
      'event': 'verified',
      'by': 'Owner',
    }, reason: 'the time is the server\'s, so none is sent');
  });

  test('a visit posts the round and who, and reads the round opened before, or none', () async {
    var before = <String, Object?>{'before': 2};
    final asked = <http.Request>[];
    final api = ServedGalley(
      MockClient((request) async {
        asked.add(request);
        return http.Response(jsonEncode(before), 200);
      }),
      Uri.parse('http://localhost:7399/?by=Owner'),
    );
    expect(await api.opened(3, by: 'Rae'), 2);
    before = {'before': null};
    expect(await api.opened(3, by: 'Rae'), isNull);
    before = {'before': 'two'};
    await expectLater(api.opened(3, by: 'Rae'), throwsFormatException);
    expect(asked.map((r) => '${r.method} ${r.url.path} ${r.body}'), [
      for (var i = 0; i < 3; i++) 'POST /api/visits {"round":3,"by":"Rae"}',
    ]);
  });

  test(
    'a place tried posts what was tried, and the places come back as they were posted',
    () async {
      final tried = Tried(
        round: 3,
        frame: home,
        place: const TriedWidget('lib/home.dart:4:2', type: 'Card'),
        by: 'Rae',
      );
      final (api, asked) = serve({
        '/api/tried': (
          200,
          {
            'tries': [tried.toJson()],
          },
        ),
      });
      await api.tried(tried);
      final back = await api.tries();
      expect([for (final t in back) t.toJson()], [tried.toJson()]);
      expect(asked.map((r) => '${r.method} ${r.url.path}'), ['POST /api/tried', 'GET /api/tried']);
      expect(jsonDecode(asked.first.body), tried.toJson());
    },
  );

  test('places tried that do not read are refused, not read as none', () async {
    final (api, _) = serve({
      '/api/tried': (
        200,
        {
          'tries': [
            {'round': 3},
          ],
        },
      ),
    });
    await expectLater(api.tries(), throwsFormatException);
    final (empty, _) = serve({'/api/tried': (200, <String, Object?>{})});
    await expectLater(empty.tries(), throwsFormatException);
  });

  test('a verdict posts the round, what it says, who and the note, and reads back the one the '
      'galley kept, at its time (DESIGN D34)', () async {
    final kept = RoundVerdict(
      round: 3,
      kind: VerdictKind.changesAsked,
      by: 'Rae',
      at: DateTime.utc(2026, 12, 3, 10),
      note: 'still clipped',
    );
    final approved = RoundVerdict(
      round: 3,
      kind: VerdictKind.approved,
      by: 'Cy',
      at: DateTime.utc(2026, 12, 3, 11),
    );
    final (api, asked) = serve({
      '/api/verdicts': (
        201,
        {
          ...kept.toJson(),
          'verdicts': [kept.toJson(), approved.toJson()],
        },
      ),
    });
    final given = await api.giveVerdict(
      round: 3,
      kind: VerdictKind.changesAsked,
      by: 'Rae',
      note: 'still clipped',
    );
    expect(given, kept);
    await api.giveVerdict(round: 3, kind: VerdictKind.approved, by: 'Cy');
    expect(await api.verdicts(), [kept, approved]);
    expect(asked.map((r) => '${r.method} ${r.url.path} ${r.method == 'POST' ? r.body : ''}'), [
      'POST /api/verdicts {"round":3,"verdict":"changes_asked","by":"Rae","note":"still clipped"}',
      'POST /api/verdicts {"round":3,"verdict":"approved","by":"Cy"}',
      'GET /api/verdicts ',
    ]);
  });

  test('verdicts that do not read are refused, not read as none', () async {
    final (api, _) = serve({
      '/api/verdicts': (
        200,
        {
          'verdicts': [
            {'round': 3, 'verdict': 'fine', 'by': 'Rae', 'at': '2026-12-03T10:00:00.000Z'},
          ],
        },
      ),
    });
    await expectLater(api.verdicts(), throwsFormatException);
    final (empty, _) = serve({'/api/verdicts': (200, <String, Object?>{})});
    await expectLater(empty.verdicts(), throwsFormatException);
  });

  test(
    'the reviewers are read as known or as unknown with why, and nothing else (DESIGN D36)',
    () async {
      Future<Recorded<List<String>>> read(Object? reviewers) => serve({
        '/api/reviewers': (200, {'reviewers': reviewers}),
      }).$1.reviewers();
      final known = await read({
        'value': ['Ana', 'Cy'],
      });
      expect((known as Known<List<String>>).value, ['Ana', 'Cy']);
      final unknown = await read({'unknown': 'no members here'});
      expect((unknown as Unrecorded).reason, 'no members here');
      for (final bad in <Object?>[
        null,
        <String, Object?>{},
        {'value': 'Ana'},
        {
          'value': [1],
        },
        {
          'value': ['Ana'],
          'unknown': 'both',
        },
      ]) {
        await expectLater(read(bad), throwsFormatException, reason: '$bad');
      }
    },
  );

  group('a reply that is not a success', () {
    test("is a refusal in the backend's words", () async {
      final (api, _) = serve({
        '/api/marks': (
          409,
          {'error': 'mark m1 is open, and only an answered mark can be verified'},
        ),
      });
      await expectLater(
        api.marks(),
        throwsA(
          isA<Refused>()
              .having((e) => e.kind, 'kind', RefusalKind.conflict)
              .having((e) => e.message, 'message', contains('only an answered mark')),
        ),
      );
    });

    // A Galley server's front door refuses in zonai's envelope, and is what a canvas with no
    // ?galley= reaches when a reviewer types the server's bare address.
    test("is a refusal in the server's words when they are in an envelope", () async {
      final (api, _) = serve({
        '/api/galley': (
          404,
          {
            'error': {'code': 'not_found', 'message': 'a galley here opens from its link'},
          },
        ),
      });
      await expectLater(
        api.rounds(),
        throwsA(
          isA<Refused>()
              .having((e) => e.kind, 'kind', RefusalKind.missing)
              .having((e) => e.message, 'message', 'a galley here opens from its link'),
        ),
      );
    });

    test('is still a refusal, naming the URL, when it says nothing', () async {
      final (api, _) = serve({
        '/api/marks': (503, {'busy': true}),
      });
      await expectLater(
        api.marks(),
        throwsA(
          isA<Refused>()
              .having((e) => e.kind, 'kind', RefusalKind.environment)
              .having((e) => e.message, 'message', 'http://localhost:7399/api/marks answered 503'),
        ),
      );
    });

    test('is a refusal naming the URL when it is not JSON, whatever its status', () async {
      for (final status in [200, 502]) {
        final (api, _) = serve({'/api/galley': (status, '<html>Bad gateway</html>')});
        await expectLater(
          api.rounds(),
          throwsA(
            isA<Refused>().having(
              (e) => e.message,
              'message',
              'http://localhost:7399/api/galley answered $status, not JSON',
            ),
          ),
          reason: 'status $status',
        );
      }
    });
  });
}
