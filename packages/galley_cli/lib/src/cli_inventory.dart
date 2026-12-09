part of 'cli.dart';

// What a galley holds, for an agent that reviews without the canvas: its rounds, a round's
// frames, a frame's widget tree, and a frame's image as a file to open. The documents are
// galley_core's (inventory.dart), so `galley mcp` answers with the same ones.
//
// Each reads a galley kept here or on a server alike. On a server, an image is fetched into the
// galley cache and named by its path there ([_imageFile]): the server's URL needs the user's
// token, which an agent opening an image does not send.

/// How [galley]'s round files are named for an agent: a path on this machine either way.
ImageNamer _imageNamer(GalleyContext c, Galley galley) => switch (galley) {
  final ServerGalley server => (n, path) => _imageFile(c, server, n, path),
  _ => (n, path) => galley.file(n, path).url.toFilePath(),
};

/// Round [n]'s file at [path] in [server], fetched and checked, kept in the galley cache as
/// `images/<sha256><extension>`, and named by that path.
///
/// Beside `files/`, which keeps the same bytes under their hash with no extension: an agent's
/// image reader goes by the extension. Rejected: an extension on every file in `files/`, which
/// would make the records' and trees' names say what they hold, and break the caches already
/// kept. Written beside its place and renamed there, as `files/` is, so two commands fetching
/// one image each leave it whole.
Future<String> _imageFile(GalleyContext c, ServerGalley server, int n, String path) async {
  final root = cacheDirectory(c.environment);
  if (root == null) {
    throw const Refused.environment(
      'there is nowhere to keep an image fetched from the server: set GALLEY_CACHE, or HOME',
    );
  }
  final (:sha256, :bytes) = await server.fileBytes(n, path);
  final name = path.split('/').last;
  final dot = name.lastIndexOf('.');
  final extension = dot <= 0 ? '' : name.substring(dot);
  // The extension is the round's to name, and is read from a server: kept only when it is
  // plainly one, so a path is never made from it unchecked.
  final kept = RegExp(r'^\.[A-Za-z0-9]{1,8}$').hasMatch(extension) ? extension : '';
  final file = File('$root/images/$sha256$kept');
  if (file.existsSync() && file.lengthSync() == bytes.length) return file.path;
  final dir = Directory('$root/images');
  if (!dir.existsSync()) {
    dir.createSync(recursive: true);
    setMode(dir.path, 448); // 0700: a galley's images are its members' alone.
  }
  final part = File('${dir.path}/.$sha256.$pid.${Random().nextInt(1 << 32)}');
  try {
    await part.writeAsBytes(bytes, flush: true);
    await part.rename(file.path);
  } on FileSystemException {
    if (part.existsSync()) part.deleteSync();
    rethrow;
  }
  return file.path;
}

/// `--at x,y`, a point in a frame in logical pixels, or null when it was not given.
({double x, double y})? _point(String? at, String usage) {
  if (at == null) return null;
  final xy = at.split(',').map((s) => double.tryParse(s.trim())).toList();
  if (xy.length != 2 || xy.contains(null)) throw UsageException('--at is x,y', usage);
  return (x: xy[0]!, y: xy[1]!);
}

/// The options that say which round a listing is of: `--round`, or `--feature`'s newest.
mixin _OfRound on _GalleyCommand {
  void addOfRound() => argParser
    ..addOption('round', help: 'The round. Defaults to the newest.', valueHelp: 'n')
    ..addOption('feature', help: 'The newest round of this feature.', valueHelp: 'name');

  Future<int> ofRound(Galley galley) {
    final round = switch (_args.option('round')) {
      null => null,
      final r => int.tryParse(r) ?? (throw UsageException('--round is a number', usage)),
    };
    return roundFor(galley, round: round, feature: _args.option('feature')?.trim());
  }

  /// `--dir`, a round a producer wrote and `pack --check` has not adopted: reviewed where it was
  /// staged, before it is a round. Rejected: adopting it into a scratch galley to read it, which
  /// would copy every image for a look, and number a round that is not one.
  void addStaged() => argParser.addOption(
    'dir',
    help:
        'A staged round: the directory a producer wrote, read where it is, before `pack --check` '
        'adopts it. No galley is read, and nothing is written.',
    valueHelp: 'path',
  );

  /// The round `--dir` names, read and checked as `pack --check` reads it, with its directory
  /// made absolute; null without `--dir`. Refused with `--round` or `--feature`, which name a
  /// galley's round, not a staged one.
  Future<({String dir, StoredRound stored})?> staged() async {
    final given = _args.option('dir');
    if (given == null) return null;
    if (_args.option('round') != null || _args.option('feature') != null) {
      throw UsageException('--dir reads a staged round: not with --round or --feature', usage);
    }
    // Absolute, with `..` resolved: the paths it prints are opened from wherever an agent is.
    final resolved = Directory.current.uri.resolveUri(Uri.directory(given)).toFilePath();
    final dir = resolved.length > 1 && resolved.endsWith(Platform.pathSeparator)
        ? resolved.substring(0, resolved.length - 1)
        : resolved;
    if (!File('$dir/index.json').existsSync()) {
      throw Refused.invalid('$given has no index.json: give the directory the producer wrote');
    }
    return (
      dir: dir,
      stored: await GalleyDirectory.readRendered(dir, 'the round staged at $given'),
    );
  }

  /// A staged round's file at [path], as a path on this machine.
  static String stagedFile(String dir, String path) =>
      Directory(dir).uri.resolve(path).toFilePath();

  FrameKey get frameKey => FrameKey.parse(
    _args.option('frame') ??
        (throw UsageException('--frame is required: `galley frames` lists them', usage)),
  );

  void addFrame() => argParser.addOption(
    'frame',
    help: 'The frame\'s key, as `galley frames` lists it.',
    valueHelp: 'key',
  );

  void write(JsonMap json) => c.out.writeln(const JsonEncoder.withIndent('  ').convert(json));
}

final class _Rounds extends _GalleyCommand with _OfRound {
  _Rounds(super.c) {
    argParser.addFlag('json', help: 'One JSON document, for an agent.');
  }

  @override
  String get name => 'rounds';

  @override
  String get description => 'Every finished round: its feature, and whether it is approved.';

  @override
  Future<int> run() async {
    final (galley: target, by: _) = await acting(needsBy: false);
    final listed = await roundsListed(target);
    if (_args.flag('json')) {
      write(listed);
      return 0;
    }
    final rounds = listed['rounds']! as List;
    if (rounds.isEmpty) {
      c.out.writeln('No finished round yet.');
      return 0;
    }
    for (final r in rounds.cast<JsonMap>()) {
      final feature = (r['feature'] as JsonMap?)?['name'];
      c.out.writeln(
        'round ${r['round']}  ${feature == null ? 'no feature' : 'feature $feature'}'
        '${r['approved'] == true ? '  approved' : ''}',
      );
    }
    return 0;
  }
}

final class _Frames extends _GalleyCommand with _OfRound {
  _Frames(super.c) {
    argParser.addFlag('json', help: 'One JSON document, for an agent.');
    addOfRound();
    addStaged();
  }

  @override
  String get name => 'frames';

  @override
  String get description =>
      'A round\'s frames: each one\'s key, status and image. The newest round by default.';

  @override
  Future<int> run() async {
    // A staged round is `{"staged": <dir>, ...}`, with no "round": it has no number yet.
    if (await staged() case (:final dir, :final stored)) {
      final listed = {
        'staged': dir,
        ...await roundFramesListed(stored, image: (path) => _OfRound.stagedFile(dir, path)),
      };
      return _said(listed, 'Staged at $dir');
    }
    final (galley: target, by: _) = await acting(needsBy: false);
    final n = await ofRound(target);
    final listed = target is ServerGalley
        ? await framesListed(
            target,
            n,
            image: null,
            imagesUnnamed:
                'not fetched: the galley is on a server, and listing would fetch every frame\'s '
                'image. `galley image --round $n --frame <key>` fetches one, and `galley tree` '
                'names its frame\'s',
          )
        : await framesListed(target, n, image: _imageNamer(c, target));
    return _said(listed, 'Round $n');
  }

  int _said(JsonMap listed, String round) {
    if (_args.flag('json')) {
      write(listed);
      return 0;
    }
    final frames = (listed['frames']! as List).cast<JsonMap>();
    final feature = (listed['feature'] as JsonMap?)?['name'];
    c.out.writeln(
      '$round${feature == null ? '' : ', feature $feature'}: ${frames.length} '
      '${frames.length == 1 ? 'frame' : 'frames'}.',
    );
    for (final f in frames) {
      c.out.writeln(
        '${f['key']}  ${f['status']}${f['tree'] == true ? '' : '  no tree'}'
        '${f['image'] is String ? '\n    ${f['image']}' : ''}',
      );
    }
    if (listed['images'] case final String why) c.out.writeln('Images $why.');
    return 0;
  }
}

final class _Tree extends _GalleyCommand with _OfRound {
  _Tree(super.c) {
    argParser
      ..addFlag('json', help: 'One JSON document, for an agent.')
      ..addOption(
        'at',
        help: 'A point in the frame, in logical pixels: list the widgets under it.',
        valueHelp: 'x,y',
      );
    addFrame();
    addOfRound();
    addStaged();
  }

  @override
  String get name => 'tree';

  @override
  String get description =>
      'A frame\'s widgets, by the index path `mark --node` takes, or those under a point.';

  @override
  Future<int> run() async {
    final key = frameKey;
    final at = _point(_args.option('at'), usage);
    final JsonMap listed;
    final String round;
    if (await staged() case (:final dir, :final stored)) {
      round = 'Staged at $dir';
      listed = {
        'staged': dir,
        ...await roundTreeListed(
          stored,
          key,
          of: 'the round staged at $dir',
          image: (path) => _OfRound.stagedFile(dir, path),
          at: at,
        ),
      };
    } else {
      final (galley: target, by: _) = await acting(needsBy: false);
      final n = await ofRound(target);
      round = 'Round $n';
      listed = await treeListed(target, n, key, image: _imageNamer(c, target), at: at);
    }
    if (_args.flag('json')) {
      write(listed);
      return 0;
    }
    c.out.writeln('$round, $key: ${listed['image'] ?? 'no image'}');
    c.out.writeln(
      'Rects in logical pixels; the image has ${listed['pixel_ratio']} physical pixels to each.',
    );
    String said(JsonMap w) {
      final rect = w['rect']! as JsonMap;
      final semantics = w['semantics'];
      return '${w['node'] == '' ? '(root)' : w['node']}  ${w['type']}'
          '${w['key'] == null ? '' : '(${w['key']})'}'
          '${semantics == null ? '' : ' "$semantics"'}'
          '  ${rect['left']},${rect['top']} ${rect['width']}×${rect['height']}';
    }

    if (at != null) {
      final under = (listed['at']! as List).cast<JsonMap>();
      c.out.writeln(
        under.isEmpty
            ? 'Nothing is under ${at.x},${at.y}.'
            : 'Under ${at.x},${at.y}, deepest first:',
      );
      for (final w in under) {
        c.out.writeln('  ${said(w)}');
      }
      return 0;
    }
    for (final w in (listed['nodes']! as List).cast<JsonMap>()) {
      final depth = (w['path']! as List).length;
      c.out.writeln('${'  ' * depth}${said(w)}');
    }
    return 0;
  }
}

final class _Image extends _GalleyCommand with _OfRound {
  _Image(super.c) {
    addFrame();
    addOfRound();
    addStaged();
  }

  @override
  String get name => 'image';

  @override
  String get description =>
      'A frame\'s image, as a path to open: fetched first from a galley on a server.';

  @override
  Future<int> run() async {
    final key = frameKey;
    final StoredRound stored;
    final String of;
    final FutureOr<String> Function(String path) named;
    if (await staged() case (:final dir, stored: final s)) {
      (stored, of, named) = (s, 'the round staged at $dir', (p) => _OfRound.stagedFile(dir, p));
    } else {
      final (galley: target, by: _) = await acting(needsBy: false);
      final n = await ofRound(target);
      final namer = _imageNamer(c, target);
      (stored, of, named) = (await target.round(n), 'round $n', (p) => namer(n, p));
    }
    final frame = stored.round.frame(key);
    if (frame == null) throw Refused.missing('$of has no frame $key');
    final path = frame.record.image;
    if (path == null) {
      throw Refused.missing(
        'frame $key of $of has no image'
        '${frame.record.errors.isEmpty ? '' : ': it is an error frame'}',
      );
    }
    c.out.writeln(await named(path));
    return 0;
  }
}

/// `galley changes`: what happened in a galley since the token an earlier call gave, and the
/// token to give next (DESIGN D41), for an agent woken by a galley's writes. Without `--since`,
/// only the token: where the galley is now, to start from.
///
/// A token that does not read is refused, not taken as "nothing seen" ([ChangeToken.decode]).
final class _Changes extends _GalleyCommand with _OfRound {
  _Changes(super.c) {
    argParser
      ..addFlag('json', help: 'One JSON document, for an agent.')
      ..addOption(
        'since',
        help: 'The token an earlier `galley changes` gave. Without it, only a new token.',
        valueHelp: 'token',
      );
  }

  @override
  String get name => 'changes';

  @override
  String get description =>
      'What changed since a token: rounds finished, marks raised, events on marks, verdicts '
      'given. Watch .galley/changed, and call this when it moves.';

  @override
  Future<int> run() async {
    final since = switch (_args.option('since')?.trim()) {
      null => null,
      final t => ChangeToken.decode(t),
    };
    final (galley: target, by: _) = await acting(needsBy: false);
    final changes = await galleyChanges(target, since: since);
    if (_args.flag('json')) {
      write(changes.toJson());
      return 0;
    }
    if (since != null) {
      if (!changes.any) c.out.writeln('Nothing changed.');
      for (final r in changes.rounds) {
        final feature = r['feature'];
        c.out.writeln(
          'round ${r['round']} finished, ${switch (feature) {
            null => 'of no feature',
            {'name': final String name} => 'of $name',
            {'unknown': final why} => 'its feature not known: $why',
            _ => 'its feature not known',
          }}',
        );
      }
      for (final m in changes.marks) {
        c.out.writeln('${m['mark']} ${m['event']} by ${m['by']} at ${m['at']}');
      }
      for (final v in changes.verdicts) {
        final kind = VerdictKind.values.where((k) => k.json == v['verdict']).firstOrNull;
        final via = v['via'] == null ? '' : ' (via ${v['via']})';
        c.out.writeln(
          '${v['by']}$via ${kind?.verb ?? v['verdict']} round ${v['round']} at ${v['at']}',
        );
      }
      for (final d in changes.damaged) {
        c.out.writeln('${d.id} does not read, and what changed on it is not known: ${d.why}');
      }
    }
    c.out.writeln('Next: galley changes --since ${changes.token.encode()}');
    return 0;
  }
}
