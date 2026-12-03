import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

void main() {
  test(
    'a label of one short line is itself',
    () => expect(shortLabel('Start reading'), 'Start reading'),
  );

  test('a label of many lines is its first line with words on it', () {
    expect(shortLabel('Start\nreading'), 'Start');
    expect(shortLabel('\n  Start reading \nmore'), 'Start reading');
  });

  test('a long line is cut at the limit, and a line of the limit is not', () {
    const merged =
        'Pick your layout and your colors. We do the math, then walk along with you, step by '
        'step.\nYour usual layout';
    expect(shortLabel(merged), 'Pick your layout and your colors. We do the math, then walk…');
    expect(shortLabel('x' * labelLength), 'x' * labelLength);
    expect(shortLabel('x' * (labelLength + 1)), '${'x' * labelLength}…');
  });

  test('a label with no words names nothing', () {
    for (final blank in ['', ' ', '\n', ' \n\t\n']) {
      expect(shortLabel(blank), isNull, reason: '"$blank"');
    }
  });
}
