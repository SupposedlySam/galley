import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

Producer _flutter() =>
    Producer(name: 'flutter', version: const Known('3.50.0'), runtime: const Known('dart 3.13.3'));

RoundProvenance _full() => RoundProvenance(
  commit: const Known('d9a9f852efd81f114e96ef0c335ba8ddf7ec4c8a'),
  dirty: const Known(false),
  producer: _flutter(),
  capabilities: const Known({Capability.tree, Capability.hotspots, Capability.afterTap}),
  hotspotId: HotspotIdRung.source,
  at: DateTime.utc(2026, 11, 26, 12),
);

/// A `round.json` as 0.6 wrote it, byte for byte in shape.
Map<String, Object?> _zeroSix() => {
  'commit': {'value': 'd9a9f852efd81f114e96ef0c335ba8ddf7ec4c8a'},
  'dirty': {'value': true},
  'flutter': {'value': '3.50.0'},
  'at': '2026-11-26T12:00:00.000Z',
};

void main() {
  test('round-trips through JSON, known and unrecorded alike', () {
    final known = _full();
    final json = known.toJson();
    expect(json['format'], '1.0');
    expect(json['capabilities'], {
      'value': ['after-tap', 'hotspots', 'tree'],
    });
    expect(json['hotspotId'], 'source');
    final back = RoundProvenance.fromJson(json, 'round');
    expect(back.toJson(), json);
    expect((back.commit as Known<String>).value, 'd9a9f852efd81f114e96ef0c335ba8ddf7ec4c8a');
    expect((back.dirty as Known<bool>).value, isFalse);
    expect(back.producer.name, 'flutter');
    expect((back.producer.runtime as Known<String>).value, 'dart 3.13.3');
    expect(back.has(Capability.hotspots), isTrue);
    expect(back.has(Capability.sourceLocation), isFalse);

    final unknown = RoundProvenance(
      commit: Unrecorded('not a git checkout'),
      dirty: Unrecorded('not a git checkout'),
      producer: Producer(
        name: 'playwright',
        version: Unrecorded('no browser'),
        runtime: Unrecorded('no browser'),
        settle: 'network-idle+2-raf',
      ),
      capabilities: const Known({Capability.tree}),
      hotspotId: null,
      at: DateTime.utc(2026, 11, 26, 12),
    );
    final back2 = RoundProvenance.fromJson(unknown.toJson(), 'round');
    expect(back2.toJson(), unknown.toJson());
    expect(unknown.toJson().containsKey('hotspotId'), isFalse);
    expect((back2.commit as Unrecorded).reason, 'not a git checkout');
    expect(back2.dirty, isA<Unrecorded<bool>>());
    expect(back2.producer.settle, 'network-idle+2-raf');
    expect(back2.hotspotId, isNull);
  });

  group('a round from before format 1', () {
    test('is read through the mapping: flutter becomes the producer, ids stay source', () {
      final read = RoundProvenance.fromJson(_zeroSix(), 'round');

      expect(read.producer.name, Producer.flutter);
      expect((read.producer.version as Known<String>).value, '3.50.0');
      expect((read.producer.runtime as Unrecorded).reason, contains('before'));
      // Every 0.6 hotspot id is a creation site, so its frame keys read as they always have.
      expect(read.hotspotId, HotspotIdRung.source);
      // What it did not say is unknown, never "supplied nothing".
      expect((read.capabilities as Unrecorded).reason, contains('before'));
      expect(read.has(Capability.hotspots), isNull);
      expect((read.commit as Known<String>).value, 'd9a9f852efd81f114e96ef0c335ba8ddf7ec4c8a');
      expect((read.dirty as Known<bool>).value, isTrue);
      expect(read.at, DateTime.utc(2026, 11, 26, 12));
      expect(read.unread, isEmpty);
    });

    test('an unrecorded Flutter version stays unrecorded, with its reason', () {
      final read = RoundProvenance.fromJson(
        _zeroSix()..['flutter'] = {'unknown': 'FLUTTER_ROOT is not set'},
        'round',
      );
      expect((read.producer.version as Unrecorded).reason, 'FLUTTER_ROOT is not set');
    });

    test('is written in format 1, and reads back the same', () {
      final once = RoundProvenance.fromJson(_zeroSix(), 'round').toJson();
      expect(once['format'], '1.0');
      expect(once.containsKey('flutter'), isFalse);
      expect(RoundProvenance.fromJson(once, 'round').toJson(), once);
    });

    test('a missing field is still refused', () {
      for (final field in ['commit', 'dirty', 'flutter', 'at']) {
        expect(
          () => RoundProvenance.fromJson(_zeroSix()..remove(field), 'round'),
          throwsFormatException,
          reason: field,
        );
      }
    });
  });

  test('a major this Galley does not read is refused, naming it; a newer minor is read', () {
    expect(
      () => RoundProvenance.fromJson(_full().toJson()..['format'] = '2.0', 'round'),
      throwsA(
        isFormatException.having(
          (e) => e.message,
          'message',
          allOf(contains('2.0'), contains('1')),
        ),
      ),
    );
    for (final bad in ['1', 'one', '1.0.0', '01.0', '']) {
      expect(
        () => RoundProvenance.fromJson(_full().toJson()..['format'] = bad, 'round'),
        throwsFormatException,
        reason: bad,
      );
    }
    final newer = RoundProvenance.fromJson(_full().toJson()..['format'] = '1.7', 'round');
    expect(newer.format, RoundFormat(1, 7));
    // Written back as read: a reader of 1.0 does not downgrade what a 1.7 producer said.
    expect(newer.toJson()['format'], '1.7');
  });

  test('fields this Galley does not read are kept and written back', () {
    final json = _full().toJson()
      ..['viewportHints'] = {'scrollbars': 'overlay'}
      ..['note'] = 'from a newer minor';
    final read = RoundProvenance.fromJson(json, 'round');
    expect(read.unread.keys, unorderedEquals(['viewportHints', 'note']));
    expect(read.toJson(), json);
    // A field this Galley reads is never one it keeps unread.
    expect(
      () => RoundProvenance(
        commit: Unrecorded('x'),
        dirty: Unrecorded('x'),
        producer: _flutter(),
        capabilities: Unrecorded('x'),
        hotspotId: null,
        at: DateTime.utc(2026),
        unread: {'commit': 'shadow'},
      ),
      throwsArgumentError,
    );
  });

  group('capabilities', () {
    RoundProvenance withCapabilities(Set<String> c, HotspotIdRung? id) => RoundProvenance(
      commit: Unrecorded('x'),
      dirty: Unrecorded('x'),
      producer: _flutter(),
      capabilities: Known(c),
      hotspotId: id,
      at: DateTime.utc(2026),
    );

    test('every registered name but motion is accepted', () {
      final claimable = Capability.registry.difference({Capability.motion});
      expect(claimable, hasLength(8));
      expect(
        withCapabilities(claimable, HotspotIdRung.key).capabilities,
        isA<Known<Set<String>>>(),
      );
    });

    test('motion is reserved, and a name outside the registry is refused', () {
      expect(() => withCapabilities({Capability.motion}, null), throwsArgumentError);
      expect(() => withCapabilities({'hotspot'}, null), throwsArgumentError);
      expect(
        () => RoundProvenance.fromJson(
          _full().toJson()
            ..['capabilities'] = {
              'value': ['tree', 'motion'],
            },
          'round',
        ),
        throwsFormatException,
      );
    });

    test('a name listed twice, or a value that is not a string, is refused', () {
      for (final bad in [
        ['tree', 'tree'],
        ['tree', 3],
      ]) {
        expect(
          () => RoundProvenance.fromJson(
            _full().toJson()..['capabilities'] = {'value': bad},
            'round',
          ),
          throwsFormatException,
          reason: '$bad',
        );
      }
    });

    test('hotspotId comes with hotspots and only with it', () {
      expect(() => withCapabilities({Capability.hotspots}, null), throwsArgumentError);
      expect(() => withCapabilities({Capability.tree}, HotspotIdRung.a11y), throwsArgumentError);
      // The positive controls.
      expect(withCapabilities({Capability.hotspots}, HotspotIdRung.a11y).hotspotId, isNotNull);
      expect(withCapabilities({Capability.tree}, null).hotspotId, isNull);
      // rect is not a rung a hotspot id may come from.
      expect(
        () => RoundProvenance.fromJson(_full().toJson()..['hotspotId'] = 'rect', 'round'),
        throwsFormatException,
      );
    });
  });

  test('a producer name must be lower-case words; a settle rule must say how', () {
    for (final bad in ['', 'Flutter', 'react native', '-web', 'web-']) {
      expect(
        () => Producer(name: bad, version: Unrecorded('x'), runtime: Unrecorded('x')),
        throwsArgumentError,
        reason: bad,
      );
    }
    expect(
      Producer(name: 'react-native', version: Unrecorded('x'), runtime: Unrecorded('x')).name,
      'react-native',
    );
    expect(
      () => Producer(name: 'web', version: Unrecorded('x'), runtime: Unrecorded('x'), settle: ' '),
      throwsArgumentError,
    );
  });

  test('a missing or empty field is refused, never read as unknown', () {
    for (final field in ['commit', 'dirty', 'producer', 'capabilities', 'at']) {
      expect(
        () => RoundProvenance.fromJson(_full().toJson()..remove(field), 'round'),
        throwsFormatException,
        reason: field,
      );
    }
    // The positive control: the same JSON, whole, reads.
    expect(RoundProvenance.fromJson(_full().toJson(), 'round').producer.name, 'flutter');
    expect(
      () => RoundProvenance.fromJson(_full().toJson()..['commit'] = <String, Object?>{}, 'round'),
      throwsFormatException,
    );
    expect(
      () => RoundProvenance.fromJson(
        _full().toJson()..['commit'] = {'value': 'abc1234', 'unknown': 'both'},
        'round',
      ),
      throwsFormatException,
    );
    expect(
      () => RoundProvenance.fromJson(
        _full().toJson()..['producer'] = (_flutter().toJson()..remove('runtime')),
        'round',
      ),
      throwsFormatException,
    );
  });

  test('a known value of the wrong type, or a commit that is not a sha, is refused', () {
    expect(
      () => RoundProvenance.fromJson(_full().toJson()..['dirty'] = {'value': 'no'}, 'round'),
      throwsFormatException,
    );
    expect(
      () => RoundProvenance.fromJson(_full().toJson()..['commit'] = {'value': 'main'}, 'round'),
      throwsFormatException,
    );
    expect(
      () => RoundProvenance(
        commit: const Known('main'),
        dirty: const Known(false),
        producer: _flutter(),
        capabilities: Unrecorded('x'),
        hotspotId: null,
        at: DateTime.utc(2026),
      ),
      throwsArgumentError,
    );
  });

  test('a time without a zone is refused', () {
    expect(
      () => RoundProvenance.fromJson(_full().toJson()..['at'] = '2026-11-26T12:00:00', 'round'),
      throwsFormatException,
    );
    expect(
      () => RoundProvenance(
        commit: Unrecorded('x'),
        dirty: Unrecorded('x'),
        producer: _flutter(),
        capabilities: Unrecorded('x'),
        hotspotId: null,
        at: DateTime(2026),
      ),
      throwsArgumentError,
    );
  });

  test('an unrecorded value must say why', () {
    expect(() => Unrecorded<String>(' '), throwsArgumentError);
  });
}
