import 'dart:io';

/// Runs [build] while no other test file builds into [directory], and returns what it does.
///
/// `dart test` runs a package's test files at once, and each served one compiles what it
/// serves into the same place: zonai's workers into galley_zonai's `.zonai/`, the front door
/// into galley_front's `.revali/`. Observed in galley_front's suite: two compiles at once
/// failed a file's setUpAll, zonai's with "Failed to replace the dartaotruntime signature"
/// and revali's with "PathNotFoundException: Rename failed". So the caller holds the lock
/// until what it built is serving: another file's compile then never replaces the code a
/// server is still starting from.
///
/// The lock is a file created exclusively, since test files run as isolates of one process,
/// which an fcntl lock does not keep apart. A lock older than [stale] was left by a run that
/// was killed holding it, and is taken over. Rejected: `concurrency: 1`, which serializes a
/// package's every unit test for the sake of its served files.
Future<T> whileBuilding<T>(
  String directory,
  Future<T> Function() build, {
  Duration stale = const Duration(minutes: 5),
}) async {
  final lock = File('$directory/.build.test.lock');
  while (true) {
    try {
      lock.createSync(exclusive: true);
      break;
    } on FileSystemException {
      try {
        if (DateTime.now().difference(lock.lastModifiedSync()) > stale) lock.deleteSync();
      } on FileSystemException {
        // Released between the two looks: try again.
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }
  try {
    return await build();
  } finally {
    lock.deleteSync();
  }
}
