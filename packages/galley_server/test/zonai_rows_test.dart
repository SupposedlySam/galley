import 'package:galley_server/galley_server.dart';
import 'package:test/test.dart';

/// A row as zonai 0.16.1 answers it: booleans 0 or 1, `created` in milliseconds, JSON as text.
const _ms = 1795876487123; // 2026-11-28T14:34:47.123Z

void main() {
  group('a zonai row in the neutral form', () {
    test('has every boolean, time and JSON column read, and every other column kept', () {
      expect(
        ZonaiRows.neutral('members', {
          'id': 'a_me',
          'galley': 'g_ga',
          'user': 'u_us',
          'role': 'reviewer',
          'alias': 'Rae',
          'revoked': 1,
          'created': _ms,
        }),
        {
          'id': 'a_me',
          'galley': 'g_ga',
          'user': 'u_us',
          'role': 'reviewer',
          'alias': 'Rae',
          'revoked': true,
          'created': '2026-11-28T14:34:47.123Z',
        },
      );
      expect(ZonaiRows.neutral('members', _member(revoked: 0))['revoked'], false);
      expect(
        ZonaiRows.neutral('rounds', {
          'id': 'r_rd',
          'galley': 'g_ga',
          'number': 2,
          'frames': '["home/idle/phone"]',
          'manifest': '[{"path":"a.png","sha256":"ab","size":3}]',
          'created': _ms,
        }),
        {
          'id': 'r_rd',
          'galley': 'g_ga',
          'number': 2,
          'frames': ['home/idle/phone'],
          'manifest': [
            {'path': 'a.png', 'sha256': 'ab', 'size': 3},
          ],
          'created': '2026-11-28T14:34:47.123Z',
        },
      );
      expect(ZonaiRows.neutral('marks', _mark())['anchor'], {'path': 'a/b'});
      expect(
        ZonaiRows.neutral('finishes', {
          'id': 'f',
          'round': 'r',
          'galley': 'g',
          'placements': '{"placements":[]}',
          'created': _ms,
        })['placements'],
        {'placements': <Object?>[]},
      );
    });

    test('is refused, with the table and column named, when a value is not its stored form', () {
      Object? refusal(String table, Map<String, Object?> raw) {
        try {
          ZonaiRows.neutral(table, raw);
          return null;
        } on FormatException catch (e) {
          return e.message;
        }
      }

      expect(
        [
          refusal('members', _member(revoked: true)),
          refusal('members', _member(revoked: 2)),
          refusal('members', {..._member(revoked: 0), 'created': '2026-11-28'}),
          refusal('members', {..._member(revoked: 0)}..remove('revoked')),
          refusal('members', {..._member(revoked: 0)}..remove('created')),
          refusal('marks', {..._mark(), 'anchor': '{not json'}),
          refusal('marks', {
            ..._mark(),
            'pin': {'dx': 0.5},
          }),
        ],
        [
          'members.revoked: expected 0 or 1, not true',
          'members.revoked: expected 0 or 1, not 2',
          'members.created: expected milliseconds since the epoch, not 2026-11-28',
          'members.revoked: missing',
          'members.created: missing',
          startsWith('marks.anchor: '),
          'marks.pin: expected JSON text, not {dx: 0.5}',
        ],
      );
      expect(() => ZonaiRows.neutral('users', {}), throwsArgumentError);
    });
  });

  group('marks and events signed', () {
    test('are by their author\'s alias and at their created', () {
      final rows = ZonaiRows.signed(
        [
          {'id': 'm1', 'author': 'u1', 'created': 'T1'},
          {'id': 'm2', 'author': 'u2', 'created': 'T2'},
        ],
        {'u1': 'Rae', 'u2': 'Owner'},
      );
      expect(rows, [
        {'id': 'm1', 'author': 'u1', 'created': 'T1', 'by': 'Rae', 'at': 'T1'},
        {'id': 'm2', 'author': 'u2', 'created': 'T2', 'by': 'Owner', 'at': 'T2'},
      ]);
    });

    test('are refused when an author has no membership, never signed as nobody', () {
      expect(
        () => ZonaiRows.signed(
          [
            {'id': 'm1', 'author': 'u1', 'created': 'T1'},
            {'id': 'm2', 'author': 'u9', 'created': 'T2'},
          ],
          {'u1': 'Rae'},
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            'm2: its author u9 is no member',
          ),
        ),
      );
    });
  });
}

Map<String, Object?> _member({required Object revoked}) => {
  'id': 'a_me',
  'galley': 'g_ga',
  'user': 'u_us',
  'role': 'reviewer',
  'alias': 'Rae',
  'revoked': revoked,
  'created': _ms,
};

Map<String, Object?> _mark() => {
  'id': 'm_mk',
  'round': 'r_rd',
  'galley': 'g_ga',
  'frame': 'home/idle/phone',
  'anchor': '{"path":"a/b"}',
  'pin': '{"dx":0.5,"dy":0.5}',
  'note': 'too tight',
  'author': 'u_us',
  'created': _ms,
};
