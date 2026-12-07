// zonai refuses to build with a Dart other than its own, and its refusal names a file that is in
// Galley's staging directory, not the user's. Running the real build on another Dart needs that
// Dart installed, so the words are tested here, on the refusal zonai 0.16.1 gave on Dart 3.13.3.
import 'package:galley_cli/src/server_source.dart';
import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

void main() {
  // zonai 0.16.1 on Dart 3.13.3, through GalleySource._run, as observed.
  const mismatch = Refused.environment(
    'building Galley\'s server failed at `zonai build --release` in galley_zonai:\n'
    'zonai was built with Dart 3.14.0; you are on 3.13.3.\n'
    'Compiled workers will not load in-process (this binary: 6b95, your SDK: 0451).\n'
    'Switch SDKs, or set dartSdkPath in zonai.yaml.\n'
    'Pass --no-dart-sdk-check to build anyway.',
  );

  test('a Dart zonai was not built with is refused with what the user can change', () {
    final said = explainedZonaiBuild(mismatch);

    expect(said.kind, RefusalKind.environment);
    // zonai's words are kept whole: they name the Dart it needs.
    expect(said.message, startsWith(mismatch.message));
    expect(said.message, contains('Dart 3.14.0'));
    expect(said.message, contains('the Dart running this CLI'));
    expect(said.message, contains('every other command'));
  });

  test('any other failure of the build is left as it was', () {
    const other = Refused.environment(
      'building Galley\'s server failed at `zonai build --release` in galley_zonai:\n'
      'rules/galleys.dart:3:1: Error: Expected a declaration.',
    );

    expect(explainedZonaiBuild(other), same(other));
    // The positive control: the same function does change the mismatch.
    expect(explainedZonaiBuild(mismatch), isNot(same(mismatch)));
  });
}
