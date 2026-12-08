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
            const GoesBack(),
            const LeadUnknown('it threw'),
          ])
            _spot(l).described,
        ],
        [
          'Go — goes to /settings',
          'Go — changes this screen (Galley did not capture how)',
          'Go — changes nothing Galley could see',
          'Go — goes back to the screen before the tap',
          'Go — not known (it threw)',
        ],
      );
      expect(_spot(const StaysHere(), label: null).described, 'changes nothing Galley could see');
    });

    // Observed on the first adopting app: a reason is often worded with a colon of its own
    // ("not followed: ..."), and a label can be one, so colons joining the parts read as
    // "Size: not known: not followed: ...". The parts are joined so that none is mistaken for
    // another.
    test('a reason with a colon of its own is not stacked on the colons that join the parts', () {
      final d = _spot(const LeadUnknown('not followed: what a tap changed it to')).described;
      expect(d, 'Go — not known (not followed: what a tap changed it to)');
      expect(':'.allMatches(d), hasLength(1), reason: 'the reason\'s own colon only');
    });

    test('is named on one line by a label of many', () {
      final card = Hotspot(
        id: 'h',
        rect: const LogicalRect(0, 0, 10, 10),
        label: 'My account code\nShow it at the booth',
        leads: LeadsTo(Uri.parse('/me/code')),
      );
      expect(card.described, 'My account code — goes to /me/code');
      final blank = Hotspot(id: 'b', rect: card.rect, label: ' \n', leads: const StaysHere());
      expect(blank.described, 'changes nothing Galley could see');
    });

    test('what it does, apart from what it is', () {
      expect(_spot(const LeadUnknown('it threw')).does, 'not known (it threw)');
      expect(_spot(LeadsTo(Uri.parse('/a'))).does, 'goes to /a');
      expect(_spot(const StaysHere(), label: null).does, 'changes nothing Galley could see');
    });

    test('round-trips every kind of lead, each read back as its own kind', () {
      final leads = <Lead>[
        LeadsTo(Uri.parse('/orders/7?tab=a')),
        const ChangesHere(),
        const StaysHere(),
        const GoesBack(),
        const LeadUnknown('the tap threw'),
      ];
      final back = [for (final l in leads) Hotspot.fromJson(_spot(l).toJson(), 'h').leads];
      expect(back.map((l) => l.runtimeType), leads.map((l) => l.runtimeType));
      expect((back[0] as LeadsTo).uri, Uri.parse('/orders/7?tab=a'));
      expect((back[4] as LeadUnknown).reason, 'the tap threw');
      expect(const GoesBack().toJson(), {'same': 'before'});
      final h = Hotspot.fromJson(_spot(const StaysHere()).toJson(), 'h');
      expect(
        (h.id, h.rect, h.label),
        ('lib/home.dart:4:2#0', const LogicalRect(10, 20, 30, 40), 'Go'),
      );
    });

    test('a change in place says the frame it was captured in, by the after axis', () {
      final captured = Hotspot.fromJson(_spot(ChangesHere.captured('a1')).toJson(), 'h');
      expect((captured.leads as ChangesHere).after, 'a1');
      expect(_spot(ChangesHere.captured('a1')).toJson()['leads'], {
        'same': 'changed',
        'after': 'a1',
      });
      // Not captured (a round before 0.5.11, or a host that turned it off): said, never empty.
      final not = Hotspot.fromJson(_spot(const ChangesHere()).toJson(), 'h');
      expect((not.leads as ChangesHere).after, isNull);
      expect(_spot(const ChangesHere()).toJson()['leads'], {'same': 'changed'});
      expect(_spot(ChangesHere.captured('a1')).described, 'Go — changes this screen');
      // What a key cannot hold, and an after on any other lead, are refused.
      for (final bad in <Map<String, Object?>>[
        {'same': 'changed', 'after': 'a;b'},
        {'same': 'changed', 'after': ''},
        {'same': 'unchanged', 'after': 'a1'},
        {'same': 'before', 'after': 'a1'},
        {'to': '/a', 'after': 'a;b'},
        {'unknown': 'x', 'after': 'a1'},
      ]) {
        expect(() => Lead.fromJson(bad, 'l'), throwsFormatException, reason: '$bad');
      }
      expect(() => ChangesHere.captured('a b'), throwsArgumentError);
    });

    test(
      'a tap to a screen only a tap can open says the frame it was captured in (DESIGN D26)',
      () {
        final captured = LeadsTo.captured(Uri.parse('/me/recipes/review'), 'a1');
        expect(_spot(captured).toJson()['leads'], {'to': '/me/recipes/review', 'after': 'a1'});
        final back = Hotspot.fromJson(_spot(captured).toJson(), 'h').leads as LeadsTo;
        expect((back.uri, back.after), (Uri.parse('/me/recipes/review'), 'a1'));
        // Not captured: as before 0.5.18, with no after.
        expect(_spot(LeadsTo(Uri.parse('/a'))).toJson()['leads'], {'to': '/a'});
        expect(
          (Hotspot.fromJson(_spot(LeadsTo(Uri.parse('/a'))).toJson(), 'h').leads as LeadsTo).after,
          isNull,
        );
        // Captured or not, it says where it goes.
        expect(_spot(captured).does, 'goes to /me/recipes/review');
        expect(() => LeadsTo.captured(Uri.parse('/a'), 'a b'), throwsArgumentError);
      },
    );

    test('a lead names the frame after it only when that frame was captured', () {
      // The population: every kind of lead, captured where it can be.
      final leads = <Lead, String?>{
        LeadsTo(Uri.parse('/a')): null,
        LeadsTo.captured(Uri.parse('/a'), 'a1'): 'a1',
        const ChangesHere(): null,
        ChangesHere.captured('b2'): 'b2',
        const StaysHere(): null,
        const GoesBack(): null,
        const LeadUnknown('x'): null,
      };
      for (final MapEntry(key: lead, value: after) in leads.entries) {
        expect(lead.after, after, reason: '$lead');
      }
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

  group('FrameRecord.after', () {
    FrameRecord after({FrameKey? key, Hotspot? tapped}) => FrameRecord(
      key: key ?? FrameKey({'screen': 'home', 'after': 'a1'}),
      scenario: 'base',
      uri: Uri.parse('/home'),
      landing: LandedAt(Uri.parse('/home')),
      status: FrameStatus.rendered,
      device: DeviceProfile.pixel7,
      essential: true,
      after: tapped,
    );
    final tap = _spot(ChangesHere.captured('a1'), label: 'Add an item');

    test('names the tap it shows the screen after, and the frame it was tapped on', () {
      final back = FrameRecord.fromJson(after(tapped: tap).toJson(), 'r');
      expect(back.after!.id, tap.id);
      expect(back.after!.label, 'Add an item');
      expect(back.before, FrameKey({'screen': 'home'}));
      // A frame no tap made: neither.
      expect(_record().after, isNull);
      expect(_record().before, isNull);
      expect(_record().toJson(), isNot(contains('after')));
    });

    test('names a tap to a screen only a tap opens, captured, as it names a change in place', () {
      final review = _spot(LeadsTo.captured(Uri.parse('/review'), 'a1'), label: 'Review recipe');
      final back = FrameRecord.fromJson(after(tapped: review).toJson(), 'r');
      expect((back.after!.leads as LeadsTo).after, 'a1');
      expect(back.before, FrameKey({'screen': 'home'}));
    });

    test('two taps deep, names the frame one tap back, not the screen as the app opens it', () {
      final second = _spot(ChangesHere.captured('a1.b2'), label: 'Oat milk');
      final r = after(key: FrameKey({'screen': 'home', 'after': 'a1.b2'}), tapped: second);
      expect(r.before, FrameKey({'screen': 'home', 'after': 'a1'}));
      expect(FrameRecord.fromJson(r.toJson(), 'r').before, r.before);
      // The key holds the whole chain, and the tap's lead must name it all.
      expect(
        () => after(key: FrameKey({'screen': 'home', 'after': 'a1.b2'}), tapped: tap),
        throwsArgumentError,
      );
    });

    test('its key and its tap agree, or it is refused', () {
      // The population: each way they can disagree.
      final cases = <String, (FrameKey, Hotspot?)>{
        'an after key with no tap': (FrameKey({'screen': 'home', 'after': 'a1'}), null),
        'a tap with no after key': (FrameKey({'screen': 'home'}), tap),
        'another after': (FrameKey({'screen': 'home', 'after': 'b2'}), tap),
        'a tap that does not change the screen': (
          FrameKey({'screen': 'home', 'after': 'a1'}),
          _spot(const StaysHere()),
        ),
        'a tap that changed nothing, on a frame as the app opens it': (
          FrameKey({'screen': 'home'}),
          _spot(const StaysHere()),
        ),
        'a change not captured': (
          FrameKey({'screen': 'home', 'after': 'a1'}),
          _spot(const ChangesHere()),
        ),
        'a tap to another screen, not captured': (
          FrameKey({'screen': 'home', 'after': 'a1'}),
          _spot(LeadsTo(Uri.parse('/review'))),
        ),
      };
      for (final MapEntry(key: why, value: (key, tapped)) in cases.entries) {
        expect(
          () => after(key: key, tapped: tapped),
          throwsArgumentError,
          reason: why,
        );
        final json = after(tapped: tap).toJson()
          ..['key'] = '$key'
          ..remove('after');
        if (tapped != null) json['after'] = tapped.toJson();
        expect(() => FrameRecord.fromJson(json, 'r'), throwsFormatException, reason: why);
      }
      expect(after(tapped: tap).after, isNotNull, reason: 'the agreeing one is kept');
    });
  });

  group('site (DESIGN D23)', () {
    Hotspot at(String id) =>
        Hotspot(id: id, rect: const LogicalRect(0, 0, 10, 10), leads: const StaysHere());

    test('is the id without the line and column an edit above the widget moves', () {
      expect(at('lib/home.dart:40:12#0').site, 'lib/home.dart#0');
      expect(at('lib/home.dart:41:12#0').site, at('lib/home.dart:40:12#0').site);
      expect(at('lib/home.dart:40:12#1').site, isNot(at('lib/home.dart:40:12#0').site));
      expect(at('lib/menu.dart:40:12#0').site, isNot(at('lib/home.dart:40:12#0').site));
    });

    test('keeps a key, which an edit does not move', () {
      expect(at("lib/a.dart:3:4[<'save'>]#2").site, "lib/a.dart[<'save'>]#2");
      expect(at("lib/a.dart:3:4[<'a:1:2'>]#0").site, "lib/a.dart[<'a:1:2'>]#0");
    });

    test('is the whole id when it names no line, as for a tap outside the app', () {
      expect(at('outside the app#1').site, 'outside the app#1');
    });
    test('is written beside the id, and a producer\'s own is kept as written', () {
      final json = at('lib/home.dart:40:12#0').toJson();
      expect(json['site'], 'lib/home.dart#0');
      // A producer whose ids are not source sites says what of them survives an edit.
      final a11y = Hotspot(
        id: 'button/main>list>2',
        site: 'button/main>list',
        rect: const LogicalRect(0, 0, 10, 10),
        leads: const StaysHere(),
      );
      final back = Hotspot.fromJson(a11y.toJson(), 'h');
      expect(back.site, 'button/main>list');
      expect(back.toJson(), a11y.toJson());
      // The positive control: the same id without a written site is parsed, and differs.
      expect(at('button/main>list>2').site, 'button/main>list>2');
    });

    test('a hotspot from before format 1, with no site, is read with the one its id gives', () {
      final json = at('lib/home.dart:40:12#0').toJson()..remove('site');
      expect(Hotspot.fromJson(json, 'h').site, 'lib/home.dart#0');
    });

    test('an empty site is refused', () {
      expect(
        () => Hotspot(
          id: 'a',
          site: '',
          rect: const LogicalRect(0, 0, 1, 1),
          leads: const StaysHere(),
        ),
        throwsArgumentError,
      );
      expect(() => Hotspot.fromJson(at('a').toJson()..['site'] = '', 'h'), throwsFormatException);
    });
  });
}
