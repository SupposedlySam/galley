import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

Hotspot _spot(Lead leads, {String id = 'lib/home.dart:4:2#0', String? label = 'Go'}) =>
    Hotspot(id: id, rect: const LogicalRect(10, 20, 30, 40), label: label, leads: leads);

FrameRecord _record({List<Hotspot>? hotspots, FrameStatus status = FrameStatus.rendered}) =>
    FrameRecord(
      key: FrameKey({'screen': 'home'}),
      scenario: 'base',
      uri: Uri.parse('/home'),
      landing: LandedAt(Uri.parse('/home')),
      status: status,
      device: DeviceProfile.pixel7,
      essential: true,
      errors: status == FrameStatus.error ? ['boom'] : const [],
      hotspots: hotspots,
    );

void main() {
  group('Hotspot', () {
    test('says what it is and does, in words, for every kind of lead', () {
      expect(
        [
          for (final l in [
            LeadsTo(Uri.parse('/settings')),
            const ChangesHere(),
            const StaysHere(),
            const LeadUnknown('it threw'),
          ])
            _spot(l).described,
        ],
        [
          'Go: goes to /settings',
          'Go: changes this screen (Galley did not capture how)',
          'Go: changes nothing Galley could see',
          'Go: not known: it threw',
        ],
      );
      expect(_spot(const StaysHere(), label: null).described, 'changes nothing Galley could see');
    });

    test('round-trips every kind of lead, each read back as its own kind', () {
      final leads = <Lead>[
        LeadsTo(Uri.parse('/orders/7?tab=a')),
        const ChangesHere(),
        const StaysHere(),
        const LeadUnknown('the tap threw'),
      ];
      final back = [for (final l in leads) Hotspot.fromJson(_spot(l).toJson(), 'h').leads];
      expect(back.map((l) => l.runtimeType), leads.map((l) => l.runtimeType));
      expect((back[0] as LeadsTo).uri, Uri.parse('/orders/7?tab=a'));
      expect((back[3] as LeadUnknown).reason, 'the tap threw');
      final h = Hotspot.fromJson(_spot(const StaysHere()).toJson(), 'h');
      expect(
        (h.id, h.rect, h.label),
        ('lib/home.dart:4:2#0', const LogicalRect(10, 20, 30, 40), 'Go'),
      );
    });

    test('a label is optional; an empty id is refused', () {
      expect(Hotspot.fromJson(_spot(const StaysHere(), label: null).toJson(), 'h').label, isNull);
      expect(
        () => Hotspot.fromJson(_spot(const StaysHere()).toJson()..['id'] = '', 'h'),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('id'))),
      );
    });

    test('a lead that says two things, or nothing, or an unknown "same", is refused', () {
      for (final bad in <Map<String, Object?>>[
        {},
        {'to': '/a', 'unknown': 'x'},
        {'to': '/a', 'same': 'changed'},
        {'same': 'sideways'},
      ]) {
        expect(() => Lead.fromJson(bad, 'l'), throwsFormatException, reason: '$bad');
      }
    });
  });

  group('FrameRecord.hotspots', () {
    test('absent is not recorded, and empty is recorded with nothing to tap', () {
      final older = FrameRecord.fromJson(_record().toJson(), 'r');
      expect(older.hotspots, isNull, reason: 'packed before 0.5.3');
      expect(_record().toJson(), isNot(contains('hotspots')));
      final none = FrameRecord.fromJson(_record(hotspots: const []).toJson(), 'r');
      expect(none.hotspots, isEmpty);
      expect(none.hotspots, isNotNull);
    });

    test('round-trip in order', () {
      final spots = [
        _spot(LeadsTo(Uri.parse('/a'))),
        _spot(const ChangesHere(), id: 'lib/home.dart:4:2#1'),
      ];
      final back = FrameRecord.fromJson(_record(hotspots: spots).toJson(), 'r').hotspots!;
      expect([for (final h in back) h.id], ['lib/home.dart:4:2#0', 'lib/home.dart:4:2#1']);
      expect(back.first.leads, isA<LeadsTo>());
    });

    test('an error record has none: its render failed', () {
      expect(() => _record(status: FrameStatus.error, hotspots: const []), throwsArgumentError);
      expect(_record(status: FrameStatus.error).hotspots, isNull);
    });
  });
}
