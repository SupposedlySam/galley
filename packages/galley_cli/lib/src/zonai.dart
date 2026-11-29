import 'pinned.dart';
import 'server_source.dart';

// The zonai a Galley server is built and run with (docs/DESIGN.md D19): one release, pinned
// here by version and by each machine's archive SHA-256, fetched into the galley cache as the
// canvas is.
//
// The release publishes no checksums (the GitHub release API gives its assets no digest), so
// each hash was taken from the asset as downloaded, and its size checked against the size the
// release states. Pinning them here is the point: a hash read at run time from where the
// archive is read says only that the two agree.
//
// galley_zonai is written against this release (its zonai.yaml's `version`): its rules, its
// hooks and zonai_schema 0.10.0. A new pin is a change to read galley_zonai against, and to run
// its served tests on.

/// The zonai release a Galley server runs: galley_zonai's zonai.yaml names the same one.
const zonaiVersion = '0.16.1';

/// Each machine's `zonai-<os>-<arch>.zip`, by zonai's name for the machine ([zonaiName]). There is no Windows pin: zonai
/// releases a Windows build, which was not hashed, and nothing here has been run on Windows.
const _zonai = {
  'macos-arm64': '2a40428cffa0ec37107e94c64a4147db64506c38d2e849017aa3269528b85200',
  'macos-x64': '46cd3dfe607d8031dc1a42bb81020ee4190a379fe5fb0f204eec1b73fdf6dcaf',
  'linux-x64': '0946f3a11eaa58c641a3745c94e2fd119e384973d1ebc7e91c04be6c15d6e61c',
  'linux-arm64': '344db3b6b8f7325ba9ae8fa5d6b04e5169e2e492a6d4d6a7c11e83826e393740',
};

/// Each Linux machine's `native-libs-<os>-<arch>.zip`, by zonai's name for it: SQLite and argon2, which a zonai built
/// for another machine than the one building it ships beside itself, in `.zonai/lib`. A zonai
/// run on the machine it was built on unpacks its own, so only the machines a server is built
/// for elsewhere have one here.
const _nativeLibs = {
  'linux-x64': '9c7b771dfb0b35c53ddf5d0288aebe79f082b1cb35624114d77ca1915c7ae1de',
  'linux-arm64': 'bbb697e04eef0ab433c254e9d65632fb8afddd559860b3ed2a68aa657a199bfb',
};

/// zonai's name for [target], as `linux-x64`: its release assets are named by it.
String zonaiName(Target target) => '${target.os}-${target.arch}';

/// A zonai release archive for one machine.
sealed class PinnedZonaiArchive implements PinnedArchive {
  const PinnedZonaiArchive(this.target, this.sha256);

  /// The machine it is for.
  final Target target;

  @override
  final String sha256;

  /// The release, without the `v`.
  String get version => zonaiVersion;

  @override
  String get kind => 'zonai';

  @override
  Uri get url => Uri.https('github.com', '/mrgnhnt96/zonai/releases/download/v$version/$asset');
}

/// zonai's program, for one machine.
final class PinnedZonai extends PinnedZonaiArchive {
  const PinnedZonai._(super.target, super.sha256);

  /// The pinned program for [target]; null when there is none.
  static PinnedZonai? forTarget(Target target) => switch (_zonai[zonaiName(target)]) {
    final sha256? => PinnedZonai._(target, sha256),
    null => null,
  };

  /// The machines there is a pin for.
  static Iterable<Target> get targets => [
    for (final name in _zonai.keys) Target(name.split('-').first, name.split('-').last),
  ];

  @override
  String get asset => 'zonai-${zonaiName(target)}.zip';

  @override
  String get marker => executable;

  /// The program's file name in the archive.
  String get executable => 'zonai';

  // The release's zips keep no execute bit (zipinfo: `-rw-rw-rw-`), so the cache gives it.
  @override
  Iterable<String> get executables => [executable];
}

/// The native libraries a zonai built for [target] runs with, beside it in `.zonai/lib`.
final class PinnedNativeLibs extends PinnedZonaiArchive {
  const PinnedNativeLibs._(super.target, super.sha256);

  /// The pinned libraries for [target]; null when there are none.
  static PinnedNativeLibs? forTarget(Target target) => switch (_nativeLibs[zonaiName(target)]) {
    final sha256? => PinnedNativeLibs._(target, sha256),
    null => null,
  };

  @override
  String get asset => 'native-libs-${zonaiName(target)}.zip';

  @override
  String get marker => 'libresqlite.so';

  @override
  Iterable<String> get executables => const [];
}
