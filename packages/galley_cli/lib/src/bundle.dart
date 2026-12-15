import 'dart:convert';
import 'dart:io';

import 'package:galley_core/galley_core.dart';

import 'modes.dart';
import 'server_source.dart';
import 'zonai.dart';

// A Galley server for a machine elsewhere (docs/DESIGN.md D18, D19, docs/HOSTING.md):
// everything `galley host` runs, written to one directory that a container is built from. The
// bundle is built here, where the galley's source and Dart are, and the machine that runs it
// needs neither: zonai's rules and hooks and the front door are compiled for it, and its zonai
// is the pinned release for it.
//
// Rejected: a Dockerfile that builds the server itself (`FROM dart`, `dart pub get`). It would
// build whatever source the build fetched, not the source this CLI judges by, and a server
// whose rules differ from its client's refuses writes its client allows.

/// The machine [name] is, as zonai names it (`linux-x64`), when a bundle can be written for
/// it: Linux, which a host runs containers on and Dart and zonai cross-build to, or this
/// machine, so a bundle can be run and checked here. Null for any other.
Target? bundleTarget(String name) {
  final [os, arch] = switch (name.split('-')) {
    [final os, final arch] => [os, arch],
    _ => ['', ''],
  };
  final target = Target(os, arch);
  if (target == Target.current) return target;
  return os == 'linux' && PinnedNativeLibs.forTarget(target) != null ? target : null;
}

/// The machines a bundle can be written for, by zonai's name ([bundleTarget]).
List<String> get bundleTargets => {
  for (final t in PinnedZonai.targets)
    if (bundleTarget('$t') != null) '$t',
}.toList();

/// Writes [build] to [to], which must be missing or empty: zonai's build in `zonai/`, the front
/// door as `front`, [canvas]'s build as `public/`, a `run` script, a `Dockerfile`, and
/// `bundle.json` saying what it was made of: Galley's release ([galleyVersion]), zonai's,
/// which canvas ([canvasNamed]) and when ([made]).
void writeBundle({
  required String to,
  required ServerBuild build,
  required String canvas,
  required String canvasNamed,
  required DateTime made,
}) {
  final dir = Directory(to);
  if (dir.existsSync() && dir.listSync().isNotEmpty) {
    // Nothing is erased: a bundle is written whole into a directory of its own, and never
    // over another, whose files a deploy would ship beside these.
    throw Refused.invalid('$to is not empty: give a new directory');
  }
  dir.createSync(recursive: true);
  _copyTree(Directory(build.zonai), '$to/zonai');
  File(build.front).copySync('$to/front');
  setMode('$to/front', 0x1ed); // 0o755
  _copyTree(Directory(canvas), '$to/public');
  File('$to/run').writeAsStringSync(runScript);
  setMode('$to/run', 0x1ed);
  File('$to/Dockerfile').writeAsStringSync(dockerfile);
  File('$to/bundle.json').writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert({'galley': galleyVersion, 'platform': '${build.target}', 'zonai': zonaiVersion, 'canvas': canvasNamed, 'made': made.toUtc().toIso8601String()})}\n',
  );
}

/// The bundle's `run`: zonai on loopback, and the front door in front of it, started as
/// `galley host` starts them (host.dart), their data in `$GALLEY_DATA`, the door listening on
/// `$GALLEY_HTTP` (every address, on port 8080, by default). It stops, failing, when either
/// stops, so the machine's supervisor starts the pair again: the server is the two of them.
///
/// The operator's settings are the environment's (DESIGN D18), and reach both as they are.
/// zonai's secrets are `JWT_SECRET` and `PASSWORD_SECRET` when the environment sets them,
/// else made on the first start and kept in the data, readable by its owner only, so a
/// session outlives a restart.
///
/// POSIX sh, as Debian's `/bin/sh` (dash) runs it: no `wait -n`, so it looks at both every
/// second.
const runScript = r'''#!/bin/sh
# A Galley server, written by `galley bundle` (docs/HOSTING.md). Its galleys are kept in
# $GALLEY_DATA, and it listens on $GALLEY_HTTP (0.0.0.0:8080). Its settings are the
# environment's: GALLEY_URL, GALLEY_SMTP_*, GALLEY_MAIL_*, GALLEY_PROXY_HEADER,
# GALLEY_OWNERS and, behind Cloudflare Access, GALLEY_ACCESS_* in place of a relay, applied
# on every start. zonai listens behind it on 127.0.0.1, at $GALLEY_ZONAI_PORT (8090); set that
# on a machine where 8090 is taken (and GALLEY_ACCESS_MAIL_PORT where 8025 is).
set -eu
umask 077
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
data=${GALLEY_DATA:?set GALLEY_DATA to the directory its galleys are kept in}
home="$data/zonai"
mkdir -p "$home/.zonai"

if [ -z "${JWT_SECRET:-}" ] || [ -z "${PASSWORD_SECRET:-}" ]; then
  if [ ! -f "$data/secrets.env" ]; then
    secret() { head -c 36 /dev/urandom | base64 | tr '+/' '-_' | tr -d '\n'; }
    printf 'JWT_SECRET=%s\nPASSWORD_SECRET=%s\n' "$(secret)" "$(secret)" > "$data/secrets.env.partial"
    mv "$data/secrets.env.partial" "$data/secrets.env"
  fi
  set -a
  . "$data/secrets.env"
  set +a
fi

# zonai reads zonai.yml where it starts, and finds its rules and hooks there (host.dart says
# why); the links name this bundle's, and are made again on every start.
for part in .zonai/executables .zonai/migrations .zonai/lib lib; do
  if [ -L "$home/$part" ]; then rm "$home/$part"; fi
  if [ -e "$here/zonai/$part" ]; then ln -s "$here/zonai/$part" "$home/$part"; fi
done
port=${GALLEY_ZONAI_PORT:-8090}
{ cat "$here/zonai/zonai.yaml"; printf '\nhost: 127.0.0.1\nport: %s\ndataPath: data\n' "$port"; } \
  > "$home/zonai.yml"

(cd "$home" && exec "$here/zonai/zonai" serve --release) &
zonai=$!
GALLEY_ZONAI="http://127.0.0.1:$port" GALLEY_CANVAS="$here/public" GALLEY_DATA="$data" \
  "$here/front" &
front=$!

stop() { kill "$front" "$zonai" 2>/dev/null || true; wait || true; }
trap 'stop; exit 0' INT TERM
while kill -0 "$zonai" 2>/dev/null && kill -0 "$front" 2>/dev/null; do sleep 1; done
echo "galley: $(kill -0 "$zonai" 2>/dev/null && echo 'the front door' || echo 'zonai') stopped" >&2
stop
exit 1
''';

/// The bundle's `Dockerfile`. Debian, not Alpine: zonai and the front door are Dart
/// executables linked against glibc, which Alpine has not. ca-certificates, so the mailer can
/// check its relay's certificate.
///
/// The base image is pinned by digest, as zonai and the canvas are pinned by hash: a tag
/// moves, and a server rebuilt from the same bundle would run on another system. The digest is
/// the multi-platform index, so it serves both Linux machines. Observed 2026-11-27 from
/// registry-1.docker.io, `library/debian` `bookworm-slim`: the index lists linux/amd64 and
/// linux/arm64/v8. Rejected: the tag alone, the first bundle's choice.
const debianDigest = 'sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e';

/// The bundle's `Dockerfile`, on [debianDigest]: `run` as its command, its data in `/data`.
const dockerfile =
    '''
# A Galley server, written by `galley bundle` (docs/HOSTING.md).
FROM debian:bookworm-slim@$debianDigest
RUN apt-get update \\
 && apt-get install -y --no-install-recommends ca-certificates \\
 && rm -rf /var/lib/apt/lists/*
COPY . /galley
ENV GALLEY_DATA=/data
EXPOSE 8080
CMD ["/galley/run"]
''';

void _copyTree(Directory from, String to) {
  Directory(to).createSync(recursive: true);
  for (final e in from.listSync(recursive: true, followLinks: false)) {
    final at = '$to${e.path.substring(from.path.length)}';
    switch (e) {
      case Directory():
        Directory(at).createSync(recursive: true);
      case File():
        Directory(File(at).parent.path).createSync(recursive: true);
        e.copySync(at);
        // A program is made runnable, not trusted to stay so. Observed: dart:io's copy kept a
        // file's mode on macOS (Dart 3.12), but File.copySync does not say it does, and a
        // bundle whose zonai cannot run is found only on the host. So no test here can fail
        // for want of this line.
        if (e.statSync().mode & 0x40 != 0) setMode(at, 0x1ed);
      default:
        // A link in a canvas build or the server's would ship whatever it points to on this
        // machine, or nothing.
        throw Refused.invalid('${e.path} is a link: a bundle is made of files');
    }
  }
}
