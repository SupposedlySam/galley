/// Galley's version: one for every package (docs/DESIGN.md D8), so a bundle and a running
/// server can say which release they are.
///
/// Observed: a host told to move to 0.5.0 had no way to see that it had. Its `bundle.json`
/// named zonai's version and the canvas's, and its `/status` named neither, so "did the
/// upgrade take" was a question only the deployer's memory could answer.
///
/// A constant, kept equal to every package's `pubspec.yaml` by a test (`version_test.dart`),
/// so a release that bumps the pubspecs and forgets this fails its checks. Rejected: reading a
/// pubspec at run time. A compiled server or bundle carries no pubspec, so it would answer
/// "unknown" exactly where the answer is needed.
const galleyVersion = '0.5.35';

/// How a Galley server says which release it is: `GET /version`, answered
/// `{"galley": "<version>"}`. Both servers answer it, the front door and `galley serve`, and
/// `galley host` and `serve` read it to name a server already on their port, so the shape is
/// written here once.
abstract final class ReleaseSaid {
  /// The path it is asked at.
  static const path = '/version';

  /// This release, as a server answers it.
  static Map<String, Object?> get json => {'galley': galleyVersion};

  /// The release [json] says, or null when it is not a Galley server's answer.
  static String? of(Object? json) => switch (json) {
    {'galley': final String version} => version,
    _ => null,
  };
}
