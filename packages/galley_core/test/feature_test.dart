import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

void main() {
  test('round-trips through JSON, with every link and with none', () {
    final full = RoundFeature(
      'checkout-v2',
      pr: 'https://example.com/pulls/12',
      ticket: 'SHOP-88',
      branch: 'feature/checkout-v2',
    );
    final back = RoundFeature.fromJson(full.toJson(), 'feature.json');
    expect(back, full);
    expect(back.toJson(), {
      'name': 'checkout-v2',
      'pr': 'https://example.com/pulls/12',
      'ticket': 'SHOP-88',
      'branch': 'feature/checkout-v2',
    });

    final bare = RoundFeature('checkout-v2');
    expect(bare.toJson(), {'name': 'checkout-v2'});
    expect(RoundFeature.fromJson(bare.toJson(), 'feature.json'), bare);
    expect(bare, isNot(full));
  });

  test('a name or link is trimmed, and a blank or multi-line one is refused', () {
    final f = RoundFeature('  checkout-v2 ', pr: ' #12 ');
    expect(f.name, 'checkout-v2');
    expect(f.pr, '#12');
    for (final bad in ['', '   ', 'two\nlines', 'a\rb']) {
      expect(() => RoundFeature(bad), throwsArgumentError, reason: 'name "$bad"');
      expect(() => RoundFeature('ok', ticket: bad), throwsArgumentError, reason: 'ticket "$bad"');
    }
    expect(() => RoundFeature('x' * (RoundFeature.maxLength + 1)), throwsArgumentError);
    expect(RoundFeature('x' * RoundFeature.maxLength).name, hasLength(RoundFeature.maxLength));
  });

  test('a file without a name, or with a link that is not a string, is refused', () {
    expect(() => RoundFeature.fromJson(<String, Object?>{}, 'feature.json'), throwsFormatException);
    expect(
      () => RoundFeature.fromJson({'name': 'a', 'pr': 12}, 'feature.json'),
      throwsFormatException,
    );
    expect(() => RoundFeature.fromJson({'name': ' '}, 'feature.json'), throwsFormatException);
  });

  test('says itself in one line, with the links it has', () {
    expect('${RoundFeature('checkout-v2')}', 'checkout-v2');
    expect(
      '${RoundFeature('checkout-v2', pr: '#12', branch: 'feat/co')}',
      'checkout-v2 (PR #12, branch feat/co)',
    );
  });
}
