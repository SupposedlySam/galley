import 'dart:io';

import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

void main() {
  test('galleyVersion is every package\'s version, and every package is looked at', () {
    // The packages are galley_core's siblings; this test runs from galley_core's directory.
    final pubspecs = {
      for (final dir in Directory('..').listSync().whereType<Directory>())
        if (File('${dir.path}/pubspec.yaml').existsSync())
          dir.uri.pathSegments.where((s) => s.isNotEmpty).last: File('${dir.path}/pubspec.yaml')
              .readAsStringSync(),
    };
    // The population: every package D8 versions together, so a silent empty listing (or one
    // missing a package) cannot pass as agreement.
    expect(pubspecs.keys.toSet(), {
      'galley',
      'galley_cli',
      'galley_core',
      'galley_front',
      'galley_server',
      'galley_web',
      'galley_zonai',
    });
    final versions = {
      for (final MapEntry(:key, :value) in pubspecs.entries)
        key: RegExp(r'^version: (\S+)$', multiLine: true).firstMatch(value)?.group(1),
    };
    expect(versions, {for (final name in pubspecs.keys) name: galleyVersion});
  });
}
