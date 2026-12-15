import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'operator.dart' show CloudflareAccess, OperatorSettings;

// Cloudflare Access, stood in for (docs/DESIGN.md D51), for the tests of every package that meets
// it (the front door's gate, and `galley host` served): two RSA keys made for tests
// alone (`openssl genrsa 2048`, and one of 1024 that is refused, 2026-12-15), which sign tokens as Access does, and the certs a
// team publishes. Fixed rather than made per run: making a 2048-bit key in Dart's BigInt takes
// seconds, and a key that is only ever a test's signs nothing anyone trusts.

/// A test's signing key: its public half is [jwk], and [sign] signs as Access would.
final class TestKey {
  TestKey._(this.kid, String n, String d)
    : n = BigInt.parse(n, radix: 16),
      _d = BigInt.parse(d, radix: 16);

  /// The key's id, as a token's header names it.
  final String kid;

  /// The modulus.
  final BigInt n;
  final BigInt _d;

  /// The public half, as a team's certs list it.
  Map<String, Object?> get jwk => {
    'kid': kid,
    'kty': 'RSA',
    'alg': 'RS256',
    'use': 'sig',
    'e': 'AQAB',
    'n': _b64(_bytes(n, _length)),
  };

  int get _length => (n.bitLength + 7) ~/ 8;

  /// A JWT of [claims], with [header] in place of RS256 and this key's id when given. [block]
  /// changes the encoded block before it is signed, and [signature] the signature's bytes after,
  /// to make the forgeries a verifier must refuse.
  String sign(
    Map<String, Object?> claims, {
    Map<String, Object?>? header,
    List<int> Function(List<int> block)? block,
    List<int> Function(List<int> signature)? signature,
  }) {
    final head = _b64(
      utf8.encode(jsonEncode(header ?? {'alg': 'RS256', 'kid': kid, 'typ': 'JWT'})),
    );
    final body = _b64(utf8.encode(jsonEncode(claims)));
    final t = [..._info, ...sha256.convert(ascii.encode('$head.$body')).bytes];
    final k = _length;
    final em = [0x00, 0x01, for (var i = 0; i < k - t.length - 3; i++) 0xff, 0x00, ...t];
    final s = _bytes(_int(block?.call(em) ?? em).modPow(_d, n), k);
    return '$head.$body.${_b64(signature?.call(s) ?? s)}';
  }

  /// The key the stand-in team publishes.
  static final served = TestKey._(
    'served-1',
    '9b89e4e086defade0d131f0f2ee5de33f69a2b5d4d6405f7af5da08e01886310c45a04351c301433'
        'c298731e8ce080213b32c32464f8c41a981f9e42cb29c2ec3f2fb28be2ebbb01bb26f926465ed8ed'
        'c1721cc9504ea9c64e346438ca4a3da5845175f720cab41ca9471e75b6435046596ec6cab95e39ed'
        'f7cdecf5f8c463390543ae68f2d6c19b7615e298e14e2e463f60c8495ea7f8ac77f15186eaaba52a'
        'de6d55881aa1e594b1e3d029986dcf068f871d4e3c6d65b36e9e4d23d9289b05c54552bfdcf59c1f'
        '9648b0f3d53bc63b186e01838f0fecf1419c886bdf998d416c2fb08254978554be45328d2da89c36'
        'a4842077929392e587906400014ebcab',
    'c495b4c253b4e03e672813c98cecdbbbb1a389cb93552875b520111d6ab287035a28abc8b4a7cfe0'
        'dbc2f33d59b12640da217ea3313b7a2062c513b23835c037f864c0b62d48e4437bd7f66f79e1c72c'
        '39a390dea0b1cbc2e8752f76d7b69dd3e539506fd8f25a531f60d40ed31ea1074961c9bfd02a57ed'
        '7d96b838eb02cca3fb6996c20bc4c06b83607df7adc25844f40b40ff74bd13a74a80f08578073b24'
        '84394619e9a070541f3d5a42b5de2fe4e4ab2f3ce098f2dfb13f3f6372cac437a7a52c9107bf8e77'
        '55e89b90f54a0249e7065bd474a83c27dd9bc70c28a59deb5aedea9fac5c64f20273e010ea2d2902'
        '459b435a4e6f8c4ed801a26e94504c1',
  );

  /// A key the stand-in team may publish, but too small to trust: 1024 bits.
  static final small = TestKey._(
    'small-1',
    'b36ebf2ce18939283ade7ee52315e0a6b0b95d719454297fd3d992c5c1bc957cb668c7251fa6351b'
        '975ee2caffdabba99d989637b419b3ea10511eaeff1c4fa9157dafd85c27d6300fd5a343428fd715'
        'f520117df1c8ebd46cb712a5a720cc76cf012d85db4c31076cb8a501b606b245099107035d47371b'
        '19eb213752ffb8e3',
    '6c5fa46a1822887a2aec3d9a69d189e943ee01695b5c65e045f53077eee6d72707094bd6b941eaeb'
        'aa466e168be7f1d6a55006d2c81d8a14021cecba676d13131aa436ae3301f0917c23917aa0cddbbf'
        '9272e2d576ef2a84db33f09f7188c0d3b57fce148ac33f1425deab6ed438089a413c5dcdbf54f4e3'
        '582397214f25d499',
  );

  /// A key it does not.
  static final unserved = TestKey._(
    'unserved-1',
    'df0f2a71494fdad62619fdcf1f07408f0d2472836db5bccc54145e719a4ac08cb0a83c9f75ae6494'
        'ddd8032d2c7ff7e4ac11c07f0c82f3781120e0aca2f9bbd5e0a85f8188d8681bbdc027e6e6fde851'
        '37dc37a5a86f9cd2722ea7b224540a65602d654c82c8fdfb9d03c52eca0fb083dfd24abd58344f80'
        '1645edee666bc653fcb05e8213d9b0931d6942503781c1cfc8a6b7ff29037ce25328d03469f444b1'
        'fab6113da4288627e0fb0f4ff95594fda2b974a1ca55a570edbe4313cbfe2a5cd7577c83bd284021'
        '1ed7d79d0c15bcf1e1267886d367b0ca3ecf089edad39c1b2fefc9cf95c3219ccbd0335e0237ef34'
        'ab437685ca1221c67ebabb6e8d1336b7',
    '144ed3d50f3ba4a22d433331bc3d737492af12cdec70735e96f913c57bfffa452a2ae6fa0d98c707'
        '815068044b878b10d7fef5c0f0beab5e99bb488e99cd402604c224e52cdefc50d4ec686043ff873b'
        '28697597861cedf0d5a71c6ac24149d658f49e6db77fdd151f57cc87ff558103409ec0b739b9e97d'
        'b13419fec3cc64234331a8ef8b6634f00c99578c981e31ea40aaac467bef45feaf6301d21bb04cb7'
        'be6125c2a0ec01a575f41021eb8d262f8961eef57cdc0db85f595b7e07d1b097a4c969f26ed9ce98'
        '93902966bbc94ba05b76532813cca45ae83c832195495ac548301687f28c39569df0d6bcad81f31a'
        'bec756df74a3622ef87af813001559a1',
  );
}

/// The application the tests stand in for, its certs at [team].
CloudflareAccess testAccess({String team = 'http://127.0.0.1:4100', String audience = 'aud-1'}) =>
    OperatorSettings.from({'GALLEY_ACCESS_TEAM': team, 'GALLEY_ACCESS_AUD': audience}).access!;

/// The certs a team publishing [keys] answers.
String certsOf(List<TestKey> keys) => jsonEncode({
  'keys': [for (final k in keys) k.jwk],
});

/// Claims Access would make for [email] (none for a service token), good from [now] for an
/// hour, for [access].
Map<String, Object?> claimsFor(
  CloudflareAccess access, {
  String? email = 'rae@example.com',
  required DateTime now,
}) {
  final at = now.millisecondsSinceEpoch ~/ 1000;
  return {
    'aud': [access.audience],
    'iss': access.issuer,
    'iat': at,
    'nbf': at,
    'exp': at + 3600,
    'type': 'app',
    if (email != null) 'email': email else 'common_name': 'agent.access',
  };
}

const _info = [
  0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, //
  0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20,
];

String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

BigInt _int(List<int> bytes) {
  var v = BigInt.zero;
  for (final b in bytes) {
    v = (v << 8) | BigInt.from(b);
  }
  return v;
}

List<int> _bytes(BigInt value, int length) {
  final out = List<int>.filled(length, 0);
  var v = value;
  for (var i = length - 1; i >= 0; i--) {
    out[i] = (v & BigInt.from(0xff)).toInt();
    v >>= 8;
  }
  return out;
}
