import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

/// The page and manifest every host serves (web/), and the icons they name. The icons are
/// rendered from docs/brand by tool/brand.sh. A missing or mis-sized icon fails nothing at
/// build time: the browser just falls back to a blank tab.
void main() {
  // Run from the package, as `flutter test` is.
  String read(String path) => File(path).readAsStringSync();

  /// A PNG's width and height, from its IHDR chunk (PNG spec, 11.2.2).
  (int, int) pngSize(String path) {
    final bytes = File(path).readAsBytesSync();
    expect(bytes.sublist(1, 4), ascii.encode('PNG'), reason: '$path is not a PNG');
    final data = ByteData.sublistView(bytes);
    return (data.getUint32(16), data.getUint32(20));
  }

  test('every icon the manifest names is there, at the size it says', () {
    final manifest = jsonDecode(read('web/manifest.json')) as Map<String, Object?>;
    final icons = (manifest['icons']! as List).cast<Map<String, Object?>>();
    // The population: the two plain icons and the two maskable ones.
    expect(icons.map((i) => i['purpose'] ?? 'any'), ['any', 'any', 'maskable', 'maskable']);
    for (final icon in icons) {
      final [w, h] = (icon['sizes']! as String).split('x').map(int.parse).toList();
      expect(pngSize('web/${icon['src']}'), (w, h), reason: '${icon['src']}');
    }
    expect(manifest['theme_color'], '#161A23');
  });

  test('every icon the page names is there, and the SVG is the brand\'s own', () {
    final page = read('web/index.html');
    final hrefs = RegExp(r'<link rel="(?:icon|apple-touch-icon)"[^>]*href="([^"]+)"')
        .allMatches(page)
        .map((m) => m[1]!)
        .toList();
    expect(hrefs, ['icons/apple-touch-icon.png', 'favicon.svg', 'favicon.png']);
    expect(pngSize('web/icons/apple-touch-icon.png'), (180, 180));
    expect(pngSize('web/favicon.png'), (32, 32));
    // Copied, not drawn twice: a change to the brand that skipped tool/brand.sh shows here.
    expect(read('web/favicon.svg'), read('../../docs/brand/galley-favicon.svg'));
    // /favicon.ico is asked for by whatever does not read the page.
    expect(File('web/favicon.ico').readAsBytesSync().sublist(0, 4), [0, 0, 1, 0]);
  });
}
