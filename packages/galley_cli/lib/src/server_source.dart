import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:galley_core/galley_core.dart';

import 'pinned.dart';
import 'zonai.dart';

// What a Galley server is made of, wherever it runs (docs/DESIGN.md D19): galley_zonai, the
// zonai project that keeps the galleys and judges every write, built by the pinned zonai; and
// galley_front, the front door every client reaches it through, compiled. Built once, here,
// for `galley host`, which runs it on this machine, and `galley bundle`, which writes it out
// for a machine elsewhere: a hosted server built another way would be a server nobody tested.

/// A machine a server is built for, as `dart compile exe` names it.
final class Target {
  /// [os] and [arch], as `linux` and `x64`.
  const Target(this.os, this.arch);

  /// The machine this runs on.
  static final Target current = Target(Platform.operatingSystem, _arch());

  /// The operating system, as `linux`.
  final String os;

  /// The architecture, as `x64` or `arm64`.
  final String arch;

  @override
  bool operator ==(Object other) => other is Target && other.os == os && other.arch == arch;

  @override
  int get hashCode => Object.hash(os, arch);

  @override
  String toString() => zonaiName(this);
}

String _arch() {
  // `Platform.version` ends with the platform, as `"macos_arm64"`.
  final platform = RegExp(r'"(\w+)_(\w+)"').firstMatch(Platform.version);
  return platform?.group(2) ?? 'x64';
}

/// A server built for [target]: zonai's build of galley_zonai in [zonai], and the front door's
/// program, [front].
final class ServerBuild {
  /// The build in [zonai] and [front], for [target].
  const ServerBuild({required this.zonai, required this.front, required this.target});

  /// What `zonai build --release` wrote: the zonai program, `zonai.yaml`, the compiled rules
  /// and hooks in `.zonai/executables`, the migrations, the mail template under `lib/`, and,
  /// for another machine than this one, `.zonai/lib`.
  final String zonai;

  /// The front door, compiled.
  final String front;

  /// The machine it runs on.
  final Target target;

  /// The zonai program in [zonai].
  String get program => '$zonai/zonai';
}

/// The packages of Galley's server, where this CLI was resolved: galley_core and galley_server
/// through the package config, and galley_zonai and galley_front beside them. So they are
/// always the versions this CLI runs with (DESIGN D15: the server ships with the client).
///
/// galley_zonai and galley_front are not this CLI's dependencies, and are found as
/// galley_server's siblings: they are zonai's and revali's projects, built against their own
/// package configs (their pubspecs say why), not libraries a Dart program imports. Every way an
/// app gets this CLI keeps them there: the repository's checkout, and pub's checkout of a git
/// dependency, which is of the whole repository.
final class GalleySource {
  /// The four packages' roots.
  const GalleySource({
    required this.core,
    required this.server,
    required this.zonai,
    required this.front,
  });

  /// galley_core's root, galley_server's, galley_zonai's and galley_front's.
  final String core, server, zonai, front;

  /// The source this CLI runs with. Throws [Refused] when it is a compiled executable, which
  /// has no source to find, or when galley_zonai or galley_front is not beside galley_server.
  static GalleySource resolve() {
    String root(String library) {
      final uri = Isolate.resolvePackageUriSync(Uri.parse(library));
      if (uri == null || uri.scheme != 'file') {
        throw Refused.environment(
          'a Galley server is built from galley_server\'s source, and could not find $library: '
          'run galley with `dart run`, not as a compiled executable',
        );
      }
      return File.fromUri(uri).parent.parent.path;
    }

    final server = root('package:galley_server/galley_server.dart');
    final packages = Directory(server).parent.path;
    String beside(String name, String has) {
      final dir = '$packages/$name';
      if (!File('$dir/$has').existsSync()) {
        throw Refused.environment(
          'a Galley server is built from $name, which is not beside galley_server in '
          '$packages (it has no $has)',
        );
      }
      return dir;
    }

    return GalleySource(
      core: root('package:galley_core/galley_core.dart'),
      server: server,
      zonai: beside('galley_zonai', 'zonai.yaml'),
      front: beside('galley_front', 'routes/front_app.dart'),
    );
  }

  /// Each package's root, by its name.
  Map<String, String> get roots => {
    'galley_core': core,
    'galley_server': server,
    'galley_zonai': zonai,
    'galley_front': front,
  };

  /// The files a server is built from, by package, as paths within it: each package's pubspec,
  /// lockfile and `lib/`, galley_zonai's `zonai.yaml` and migrations, and galley_front's routes.
  /// Never a test, nor what a build of one wrote (`.dart_tool`, `.zonai/executables`, `.revali`,
  /// `build`): a stale one would be copied as if it were source.
  Map<String, List<String>> get sources {
    const package = ['pubspec.yaml', 'pubspec.lock', 'lib'];
    const parts = {
      'galley_core': package,
      'galley_server': package,
      'galley_zonai': [...package, 'zonai.yaml', '.zonai/migrations'],
      'galley_front': [...package, 'routes'],
    };
    return {
      for (final MapEntry(key: name, value: root) in roots.entries)
        name: [for (final part in parts[name]!) ..._filesAt(root, part)]..sort(),
    };
  }

  /// The files at [part] of [root], as paths within [root]: [part] itself when it is a file,
  /// every file under it when it is a directory, and none when it is neither (a package with no
  /// lockfile has none to copy).
  static Iterable<String> _filesAt(String root, String part) sync* {
    final at = '$root/$part';
    switch (FileSystemEntity.typeSync(at, followLinks: false)) {
      case FileSystemEntityType.file:
        yield part;
      case FileSystemEntityType.directory:
        for (final e in Directory(at).listSync(recursive: true, followLinks: false)) {
          if (e is File) yield e.path.substring(root.length + 1);
        }
      default:
        return;
    }
  }

  /// The server built from this source for [target] (this machine by default), in [cache]'s
  /// `server/`: built once per version of the source, of Dart, of the zonai pin, and of the
  /// target, by the Dart that runs this CLI and the pinned zonai, fetched into [cache].
  ///
  /// Keyed by a hash of every file it is built from, not by the packages' version: a checkout
  /// between releases has the version of the last one, and a server built from other source
  /// would judge by other rules.
  ///
  /// Built in a copy of the source, never in it: an app's copy is pub's, which pub expects
  /// nobody to write to, and building writes into the project (`.zonai/executables`,
  /// `.revali`, `build`). The copy has no workspace around it, so `dart pub get` resolves each
  /// project from its own lockfile, as it was tested (`--enforce-lockfile`, which refuses a
  /// resolution the lockfile does not hold).
  ///
  /// For another machine, zonai downloads its own program and native libraries for it, and
  /// checks neither against anything (zonai 0.16.1, `versions.dart`). So both are checked here
  /// against this package's pins, and a build whose bytes are not the pinned ones is refused.
  /// Another machine is cross-compiled (`dart compile exe --target-os`, Dart 3.8 and later),
  /// so a bundle for a Linux server is written on a Mac with no Linux in reach.
  ///
  /// [say] is told when a build begins, which is slow: half a minute on an M-series Mac.
  Future<ServerBuild> build(
    ArchiveCache cache, {
    Target? target,
    void Function(String)? say,
  }) async {
    final to = target ?? Target.current;
    final here = _pinned(PinnedZonai.forTarget(Target.current), Target.current);
    final there = _pinned(PinnedZonai.forTarget(to), to);
    final libs = to == Target.current ? null : PinnedNativeLibs.forTarget(to);

    final sources = this.sources;
    final input = BytesBuilder(copy: false)
      ..add(utf8.encode(Platform.version))
      ..add(utf8.encode('\u0000$to\u0000${here.sha256}\u0000${there.sha256}'))
      ..add(utf8.encode('\u0000${libs?.sha256}'));
    for (final MapEntry(key: package, value: paths) in sources.entries) {
      for (final path in paths) {
        input
          ..add(utf8.encode('\u0000$package/$path\u0000'))
          ..add(File('${roots[package]}/$path').readAsBytesSync());
      }
    }
    final hash = '${sha256.convert(input.takeBytes())}'.substring(0, 16);
    final dir = '${cache.root}/server/$hash-$to';
    final built = ServerBuild(zonai: '$dir/zonai', front: '$dir/front', target: to);
    if (File('$dir/done').existsSync()) return built;

    final zonai = '${await _unpacked(cache, here)}/${here.executable}';
    final expected = (
      program: File('${await _unpacked(cache, there)}/${there.executable}'),
      libs: libs == null ? null : Directory(await _unpacked(cache, libs)),
    );

    say?.call('Building Galley\'s server for $to (once for each version of it)');
    Directory('${cache.root}/server').createSync(recursive: true);
    // Built in a directory of its own, then renamed into place, so two builds at once each
    // finish (the loser's costs a build) and an interrupted one leaves nothing that looks
    // whole. Rejected: a lock, which a killed build would leave behind to stop every build.
    final staging = Directory('${cache.root}/server').createTempSync('partial-');
    try {
      final src = '${staging.path}/src';
      for (final MapEntry(key: package, value: paths) in sources.entries) {
        for (final path in paths) {
          final at = '$src/$package/$path';
          File(at).parent.createSync(recursive: true);
          File('${roots[package]}/$path').copySync(at);
        }
      }
      final out = Directory('${staging.path}/out')..createSync();
      final sdk = File(Platform.resolvedExecutable).parent.parent.path;
      final dart = Platform.resolvedExecutable;

      for (final project in ['galley_zonai', 'galley_front']) {
        await _run(dart, ['pub', 'get', '--enforce-lockfile'], in_: '$src/$project');
      }
      if (to != Target.current) {
        File('$src/galley_zonai/zonai.yaml').writeAsStringSync(
          '\nbuildSettings:\n  targetOs: ${to.os}\n  targetArch: ${to.arch}\n',
          mode: FileMode.append,
        );
      }
      // zonai compiles the rules and hooks with the Dart in DART_SDK, and refuses a worker
      // built by another (zonai 0.16.1, `mailman.dart`): this CLI's, which pub get resolved.
      try {
        await _run(
          zonai,
          ['build', '--release'],
          in_: '$src/galley_zonai',
          environment: {'DART_SDK': sdk},
        );
      } on Refused catch (e) {
        throw explainedZonaiBuild(e);
      }
      _check('$src/galley_zonai/build', expected.program, expected.libs);
      Directory('$src/galley_zonai/build').renameSync('${out.path}/zonai');

      await _run(dart, ['run', 'revali', 'build'], in_: '$src/galley_front');
      await _run(dart, [
        'compile',
        'exe',
        if (to != Target.current) ...['--target-os=${to.os}', '--target-arch=${to.arch}'],
        '-o',
        '${out.path}/front',
        '.revali/server/server.dart',
      ], in_: '$src/galley_front');
      File('${out.path}/done').writeAsStringSync('$hash\n');

      try {
        out.renameSync(dir);
      } on FileSystemException {
        // Another build put the same one there first.
        if (!File('$dir/done').existsSync()) rethrow;
      }
      return built;
    } finally {
      staging.deleteSync(recursive: true);
    }
  }

  static PinnedZonai _pinned(PinnedZonai? pin, Target target) =>
      pin ??
      (throw Refused.environment(
        'zonai is pinned for ${PinnedZonai.targets.join(', ')}, and not for $target',
      ));

  static Future<String> _unpacked(ArchiveCache cache, PinnedArchive pin) async =>
      switch (await cache.unpacked(pin)) {
        UnpackedAt(:final directory) => directory,
        NotUnpacked(:final why) => throw Refused.environment('no ${pin.asset}: $why'),
      };

  /// Refuses [build] unless its zonai is [program]'s bytes, and its native libraries are
  /// [libs]' (or there are none, when [libs] is null). zonai writes a `.stamp` beside each
  /// library it fetched, which is its own and is not checked.
  static void _check(String build, File program, Directory? libs) {
    String hashOf(File f) => '${sha256.convert(f.readAsBytesSync())}';
    if (hashOf(File('$build/zonai')) != hashOf(program)) {
      throw const Refused.environment(
        'zonai built with a program that is not the pinned $zonaiVersion one: nothing was kept',
      );
    }
    final shipped = {
      if (Directory('$build/.zonai/lib') case final dir when dir.existsSync())
        for (final f in dir.listSync().whereType<File>())
          if (!f.path.endsWith('.stamp')) f.uri.pathSegments.last: hashOf(f),
    };
    final pinned = {
      if (libs != null)
        for (final f in libs.listSync().whereType<File>()) f.uri.pathSegments.last: hashOf(f),
    };
    final same =
        shipped.length == pinned.length && shipped.entries.every((e) => pinned[e.key] == e.value);
    if (!same) {
      throw Refused.environment(
        'zonai built with native libraries that are not the pinned ones '
        '(${shipped.keys.join(', ')} against ${pinned.keys.join(', ')}): nothing was kept',
      );
    }
  }

  static Future<void> _run(
    String program,
    List<String> args, {
    required String in_,
    Map<String, String> environment = const {},
  }) async {
    final r = await Process.run(program, args, workingDirectory: in_, environment: environment);
    if (r.exitCode != 0) {
      throw Refused.environment(
        'building Galley\'s server failed at `${[program.split('/').last, ...args].join(' ')}` '
        'in ${in_.split('/').last}:\n${'${r.stderr}${r.stdout}'.trim()}',
      );
    }
  }
}

/// [refused], from `zonai build`, said so that a user of this CLI can act on it.
///
/// Observed on Dart 3.13.3: "zonai was built with Dart 3.14.0; you are on 3.13.3 ... Switch SDKs,
/// or set dartSdkPath in zonai.yaml." That zonai.yaml is in a staging directory the user never
/// sees, so the refusal also says what they can change: the Dart that runs this CLI. Matched on
/// zonai's words, not on a Dart version kept here, which would go stale on the next zonai pin.
/// Rejected: building with `--no-dart-sdk-check`, whose workers zonai would then refuse to load.
Refused explainedZonaiBuild(Refused refused) {
  if (!refused.message.contains('was built with Dart')) return refused;
  return Refused.environment(
    '${refused.message}\n'
    'Only `galley serve` and `galley bundle` build a server, and they build it with the Dart '
    'running this CLI. Run them with the Dart named above; every other command, and a hosted '
    'server, works with this one.',
  );
}
