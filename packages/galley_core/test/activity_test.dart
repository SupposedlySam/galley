import 'dart:convert';

import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

import 'galley_test.dart' show MemoryGalley;
import 'rounds.dart';

void main() {
  final t0 = DateTime.utc(2026, 12, 8, 12);
  DateTime at(int minutes) => t0.add(Duration(minutes: minutes));
  Mark raised(String id, int minute, {List<MarkEvent> history = const []}) => Mark(
    id: id,
    frame: MemoryGalley.a,
    anchor: markOn(id, MemoryGalley.a).anchor,
    pin: const PinOffset(0.5, 0.5),
    note: 'note $id',
    by: 'rae',
    at: at(minute),
    history: history,
  );
  PlacedMark placed(Mark m, {int raisedIn = 1}) =>
      PlacedMark(1, Carried.raised(m), raisedIn: raisedIn);
  RoundVerdict said(int round, int minute) =>
      RoundVerdict(round: round, kind: VerdictKind.approved, by: 'cy', at: at(minute));
  final answer = Answered(
    Answer.wontFix(note: 'by design'),
    by: 'owner',
    at: at(30),
  );

  // What the reader saw: round 1, m1 raised at 0, and a verdict at 20, the newest.
  final before = MemoryGalley([placed(raised('m1', 0))], numbers: const [1], given: [said(1, 20)]);
  // What was then written. m1 is answered at 30, m2 raised at 40, a verdict given at 50, and
  // rounds 2 and 3 finished. m3 was stamped at 15, before the newest the reader saw, and stored
  // after it read: within the window, so reported. m4 was stamped at 5, more than the window
  // before it, and stands for a write the token cannot see (DESIGN D41, not done).
  final after = MemoryGalley(
    [
      placed(raised('m1', 0, history: [answer]), raisedIn: 2),
      placed(raised('m2', 40), raisedIn: 3),
      placed(raised('m3', 15)),
      placed(raised('m4', 5)),
    ],
    numbers: const [1, 2, 3],
    features: {3: RoundFeature('cart')},
    unreadable: {2: const FormatException('feature.json: not JSON')},
    given: [said(1, 20), said(3, 50)],
    damaged: const [DamagedMark('m9', 'not JSON')],
  );

  test('without a token, says only where the galley is', () async {
    final first = await galleyChanges(before);
    expect(first.toJson().keys, ['token']);
    expect(first.token.at, at(20));
    // m1, at 0, is more than the window before the newest, at 20: not kept.
    expect(first.token.seen, {'verdict/1/${at(20).toIso8601String()}/cy'});
    expect(first.token.rounds, {1});
  });

  test('reports each change since the token once, oldest first, and then nothing', () async {
    final token = (await galleyChanges(before)).token;
    final changes = await galleyChanges(after, since: token);
    final json = changes.toJson();
    expect(json['rounds'], [
      {
        'round': 2,
        'feature': {'unknown': 'its feature does not read: feature.json: not JSON'},
      },
      {
        'round': 3,
        'feature': {'name': 'cart'},
      },
    ]);
    expect(
      [for (final m in json['marks']! as List) ((m as Map)['mark'], m['seq'], m['event'])],
      [('m3', 0, 'raised'), ('m1', 1, 'answered'), ('m2', 0, 'raised')],
    );
    // Every entry says the round its mark was raised in, an event as well as the mark, so a
    // reader filtering by feature keeps an answer to a mark raised before its token.
    expect(
      [for (final m in json['marks']! as List) ((m as Map)['mark'], m['raised_in'])],
      [('m3', 1), ('m1', 2), ('m2', 3)],
    );
    expect((json['marks']! as List).last, {
      'mark': 'm2',
      'seq': 0,
      'event': 'raised',
      'by': 'rae',
      'at': at(40).toIso8601String(),
      'frame': '${MemoryGalley.a}',
      'note': 'note m2',
      'raised_in': 3,
    });
    expect(json['verdicts'], [said(3, 50).toJson()]);
    expect(json['damaged'], [
      {'id': 'm9', 'why': 'not JSON'},
    ]);
    expect(changes.token.at, at(50));
    expect(changes.token.rounds, {1, 2, 3});
    // m2, at 40, is exactly the window before: older than it looks, and not kept.
    expect(changes.token.seen, {'verdict/3/${at(50).toIso8601String()}/cy'});

    // Asked again with the new token, nothing is reported twice; m9 is still said.
    final again = (await galleyChanges(after, since: changes.token)).toJson();
    for (final key in ['rounds', 'marks', 'verdicts']) {
      expect(again[key], isEmpty, reason: key);
    }
    expect(again['damaged'], hasLength(1));
    expect(ChangeToken.decode(again['token']! as String).at, at(50));
  });

  test('a token survives its text, and one that does not read is refused, not read as '
      'nothing seen', () {
    final token = ChangeToken(at: at(3), seen: {'m1', 'm1/2'}, rounds: {1, 2, 3, 5, 7, 8});
    final text = token.encode();
    expect(text, startsWith('g1.'));
    expect(text, isNot(contains('=')));
    final read = ChangeToken.decode(text);
    expect(read.at, at(3));
    expect(read.seen, {'m1', 'm1/2'});
    expect(read.rounds, {1, 2, 3, 5, 7, 8});
    final none = ChangeToken.decode(ChangeToken(at: null, seen: {}, rounds: {}).encode());
    expect(none.at, isNull);
    expect(none.seen, isEmpty);
    expect(none.rounds, isEmpty);

    Matcher refused(String why) => throwsA(
      isA<Refused>()
          .having((r) => r.kind, 'kind', RefusalKind.invalid)
          .having((r) => r.message, 'message', contains(why)),
    );
    String g1(String json) => ChangeToken(
      at: null,
      seen: {},
      rounds: {},
    ).encode().replaceRange(3, null, base64UrlNoPad(json));
    expect(() => ChangeToken.decode('m1'), refused('it does not start with "g1."'));
    expect(() => ChangeToken.decode('g1.%%'), refused('is not one `galley changes` gave'));
    expect(() => ChangeToken.decode(g1('[]')), refused('is not one'));
    expect(() => ChangeToken.decode(g1('{"at":null,"seen":[],"rounds":"3-1"}')), refused('3-1'));
    expect(() => ChangeToken.decode(g1('{"at":null,"seen":[1],"rounds":""}')), refused('seen'));
  });
}

String base64UrlNoPad(String s) => base64Url.encode(utf8.encode(s)).replaceAll('=', '');
