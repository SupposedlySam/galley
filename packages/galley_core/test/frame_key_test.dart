import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

void main() {
  test('keys built in any order are equal and print canonically', () {
    final a = FrameKey({'screen': 'home', 'device': 'pixel-7', 'text-scale': '2.0'});
    final b = FrameKey({'text-scale': '2.0', 'device': 'pixel-7', 'screen': 'home'});
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a.toString(), 'device=pixel-7;screen=home;text-scale=2.0');
    expect(FrameKey.parse(a.toString()), a);
  });

  test('a different value is a different frame', () {
    final a = FrameKey({'screen': 'home'});
    expect(a.withValue('screen', 'menu'), isNot(a));
    expect(a.withValue('screen', 'menu')['screen'], 'menu');
    expect(a['screen'], 'home', reason: 'withValue copies');
  });

  test('without drops an axis, and leaves a key it is not on as it is', () {
    final after = FrameKey({'screen': 'home', 'after': 'a1'});
    expect(after.without(FrameKey.afterAxis), FrameKey({'screen': 'home'}));
    expect(FrameKey({'screen': 'home'}).without('after'), FrameKey({'screen': 'home'}));
    expect(after['after'], 'a1', reason: 'without copies');
    expect(() => FrameKey({'screen': 'home'}).without('screen'), throwsArgumentError);
  });

  group('a chain of taps (DESIGN D23)', () {
    final opened = FrameKey({'screen': 'home', 'device': 'pixel-7'});

    test('a key as the app opens it is after no tap, and has no key before one', () {
      expect(opened.taps, isEmpty);
      expect(opened.beforeTap, isNull);
    });

    test('each tap extends the after value, and the key before drops the last of them', () {
      final one = opened.afterTap('a1');
      final two = one.afterTap('b2');
      final three = two.afterTap('c3');
      expect(one[FrameKey.afterAxis], 'a1');
      expect(two[FrameKey.afterAxis], 'a1.b2');
      expect(three[FrameKey.afterAxis], 'a1.b2.c3');
      expect(
        [one.taps, two.taps, three.taps],
        [
          ['a1'],
          ['a1', 'b2'],
          ['a1', 'b2', 'c3'],
        ],
      );
      expect([three.beforeTap, two.beforeTap, one.beforeTap], [two, one, opened]);
      // Every other axis is the key's: only the taps differ.
      expect(three.without(FrameKey.afterAxis), opened);
    });

    test('a key of one tap, as every round before chains wrote it, reads as one tap', () {
      final old = FrameKey.parse('after=05ce9c4320c2180a;device=pixel-7;screen=home');
      expect(old.taps, ['05ce9c4320c2180a']);
      expect(old.beforeTap, opened);
    });

    test('a tap that is empty, holds the separator or is not an id is refused', () {
      for (final bad in ['', 'a.b', 'a b', 'a;b']) {
        expect(() => opened.afterTap(bad), throwsArgumentError, reason: '"$bad"');
      }
      for (final bad in ['.a', 'a.', 'a..b']) {
        expect(() => FrameKey({'screen': 'home', 'after': bad}), throwsArgumentError);
        expect(
          () => FrameKey.parse('after=$bad;screen=home'),
          throwsFormatException,
          reason: '"$bad"',
        );
      }
    });
  });

  for (final bad in [
    '',
    'screen',
    'screen=',
    '=home',
    'screen=home;screen=menu',
    'screen=home;device=x', // not canonical
    'screen=ho me',
  ]) {
    test('parse refuses "$bad"', () => expect(() => FrameKey.parse(bad), throwsFormatException));
  }

  test('ids with separators or spaces are refused', () {
    expect(() => FrameKey({}), throwsArgumentError);
    expect(() => FrameKey({'a;b': 'c'}), throwsArgumentError);
    expect(() => FrameKey({'a': 'b=c'}), throwsArgumentError);
    expect(FrameKey.isValidId('text-scale_2.0'), isTrue);
  });
}
