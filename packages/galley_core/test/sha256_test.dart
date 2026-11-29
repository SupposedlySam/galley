import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

/// The SHA-256 of no bytes.
const _empty = 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';

void main() {
  test('a SHA-256 in lower-case hex is a name', () {
    expect(Sha256.isName(_empty), isTrue);
    expect(Sha256.isName('0' * 64), isTrue);
  });

  test('every near miss is not', () {
    const name = _empty;
    for (final miss in [
      '',
      name.toUpperCase(),
      name.substring(1),
      '${name}0',
      ' $name',
      '$name\n',
      '../${name.substring(3)}',
      'g${name.substring(1)}',
    ]) {
      expect(Sha256.isName(miss), isFalse, reason: miss);
    }
  });
}
