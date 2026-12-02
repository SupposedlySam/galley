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
const galleyVersion = '0.5.21';
