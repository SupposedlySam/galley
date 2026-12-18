import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:galley_core/galley_core.dart';
import 'package:galley_server/galley_server.dart';
import 'package:http/http.dart' as http;

import 'bundle.dart';
import 'canvas.dart';
import 'file_cache_directory.dart';
import 'pinned.dart';
import 'port_holder.dart';
import 'galley_directory.dart';
import 'galley_server.dart';
import 'host.dart';
import 'linked.dart';
import 'local_galley.dart';
import 'modes.dart';
import 'server_source.dart';
import 'renderer.dart';

part 'cli_inventory.dart';
part 'cli_server.dart';

/// What the commands need from the world, so a test can supply all of it.
final class GalleyContext {
  /// The real world: stdout, stderr, the clock, random ids and `flutter test`.
  GalleyContext({
    StringSink? out,
    StringSink? err,
    DateTime Function()? now,
    String Function()? newId,
    MakeRenderer? renderer,
    Map<String, String>? environment,
    Future<void> Function()? untilStopped,
    Fetch? fetch,
    PinnedCanvas? canvas,
    GalleyConnection Function(Uri url)? connect,
    String? Function()? readLine,
    bool Function()? typed,
  }) : out = out ?? stdout,
       err = err ?? stderr,
       now = now ?? DateTime.now,
       newId = newId ?? _randomId,
       renderer = renderer ?? FlutterTestRenderer.new,
       environment = environment ?? Platform.environment,
       untilStopped = untilStopped ?? _untilSignalled,
       fetch = fetch ?? httpFetch,
       canvas = canvas ?? pinnedCanvas,
       _connect = connect ?? zonaiConnecting(environment ?? Platform.environment),
       readLine = readLine ?? stdin.readLineSync,
       typed = typed ?? (() => stdin.hasTerminal);

  /// Where results go.
  final StringSink out;

  /// Where problems go.
  final StringSink err;

  /// The time an event is recorded at.
  final DateTime Function() now;

  /// A new mark's id.
  final String Function() newId;

  /// What renders a round for `pack`.
  final MakeRenderer renderer;

  /// Read for `GALLEY_BY`, `GALLEY_ACCESS_TOKEN`, and for where the canvas is cached
  /// (`GALLEY_CACHE`, `HOME`, ...).
  final Map<String, String> environment;

  /// Completes when `serve` should stop: on Ctrl-C, or on SIGTERM where there is one.
  final Future<void> Function() untilStopped;

  /// How `serve` downloads the canvas it has not cached.
  final Fetch fetch;

  /// The canvas `serve` serves when it is not given `--web`.
  final PinnedCanvas canvas;

  /// The connection to the server at [url], made when first asked for and kept until the
  /// command is done: a command on a galley kept here opens none.
  ///
  /// galley_server's zonai client, unless a test gave a server of its own: the commands are
  /// tested on one in memory, since what the store does with the wire is galley_server's to
  /// test, and the real server is tested whole, served.
  GalleyConnection connection(Uri url) => _connections[url] ??= _connect(url);
  final GalleyConnection Function(Uri url) _connect;
  final _connections = <Uri, GalleyConnection>{};

  /// galley_server's zonai client, carrying `GALLEY_ACCESS_TOKEN` from [environment] as the
  /// `cf-access-token` header Cloudflare Access reads (docs/DESIGN.md D51): a token from
  /// `cloudflared access token -app <url>`, or `cloudflared access login`'s, for a server
  /// behind Access.
  ///
  /// Only to a server reached over https: Access serves nothing else, and a token sent in the
  /// clear could be replayed by whoever read it. Rejected: one token setting per server, as a
  /// command reaches the one server it names or its galley is linked to.
  ///
  /// [client] is package:http's default when null; a test gives its own.
  static GalleyConnection Function(Uri url) zonaiConnecting(
    Map<String, String> environment, {
    http.Client? client,
  }) {
    final token = environment['GALLEY_ACCESS_TOKEN']?.trim() ?? '';
    return (url) => ZonaiConnection(
      url,
      client: client,
      headers: {if (token.isNotEmpty && url.scheme == 'https') 'cf-access-token': token},
    );
  }

  /// Closes every connection a command made.
  void _closeConnections() {
    for (final connection in _connections.values) {
      connection.close();
    }
    _connections.clear();
  }

  /// The session each server was signed in to with by this command, as [_signedIn] gave it.
  final _signedInAs = <Uri, Session>{};

  /// A line the user types: the sign-in code `login` asks for. Null at the end of input.
  final String? Function() readLine;

  /// Whether a person can type into [readLine]: whether input is a terminal. Not where a
  /// command is run for someone, by an agent or a pane with no keyboard, whose input never
  /// ends and is never typed in, so a prompt would wait for good. Observed (2026-12-05): a
  /// `login` run from such a pane mailed its code and sat at the prompt, while the person held
  /// the code and could not give it.
  final bool Function() typed;

  static Future<void> _untilSignalled() => Future.any([
    ProcessSignal.sigint.watch().first,
    if (!Platform.isWindows) ProcessSignal.sigterm.watch().first,
  ]);

  /// 48 random bits as hex: unique enough for one galley's marks, short enough to type.
  /// Rejected: a counter. Two people marking the same galley offline would both make `m3`.
  static String _randomId() {
    final r = Random.secure();
    return 'm${[for (var i = 0; i < 6; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join()}';
  }
}

/// Runs the `galley` command with [args], and returns its exit code.
Future<int> runGalley(List<String> args, [GalleyContext? context]) async {
  final c = context ?? GalleyContext();
  final runner = _Runner(c)
    ..argParser.addOption('app', defaultsTo: '.', help: 'The app\'s root.')
    ..argParser.addOption('galley', help: 'The galley directory.', defaultsTo: null)
    ..argParser.addFlag('version', negatable: false, help: 'Which release this is.')
    ..argParser.addFlag(
      'json',
      negatable: false,
      help:
          'With --version, one JSON document, for a producer: this release, and the round '
          'formats it reads and writes.',
    )
    ..addCommand(_Plan(c))
    ..addCommand(_Pack(c))
    ..addCommand(_MarkCommand(c))
    ..addCommand(_Pull(c))
    ..addCommand(_TriedCommand(c))
    ..addCommand(_Status(c))
    ..addCommand(_Verdict(c))
    ..addCommand(_Reviewers(c))
    ..addCommand(_Changes(c))
    ..addCommand(_Rounds(c))
    ..addCommand(_Frames(c))
    ..addCommand(_Tree(c))
    ..addCommand(_Image(c))
    ..addCommand(_AnswerCommand(c))
    ..addCommand(_Verify(c))
    ..addCommand(_Reopen(c))
    ..addCommand(_Withdraw(c))
    ..addCommand(_Serve(c))
    ..addCommand(_Host(c))
    ..addCommand(_Bundle(c))
    ..addCommand(_Login(c))
    ..addCommand(_Link(c))
    ..addCommand(_Unlink(c))
    ..addCommand(_Push(c))
    ..addCommand(_Invite(c))
    ..addCommand(_Members(c))
    ..addCommand(_Revoke(c))
    ..addCommand(_Grant(c))
    ..addCommand(_Ungrant(c))
    ..addCommand(_GrantsList(c));
  try {
    return await runner.run(args) ?? 0;
  } on UsageException catch (e) {
    c.err.writeln(e);
    return 64;
  } on Refused catch (e) {
    c.err.writeln('galley: ${_refusalSaid(c, e)}');
    return 1;
  } on StateError catch (e) {
    c.err.writeln('galley: ${e.message}');
    return 1;
  } on FormatException catch (e) {
    c.err.writeln('galley: ${e.message}');
    return 1;
  } finally {
    c._closeConnections();
  }
}

/// Prints its usage to [GalleyContext.out], not to `print`: what a command says goes where the
/// context says, so a test sees `--help` too.
final class _Runner extends CommandRunner<int> {
  _Runner(this.c)
    : super('galley', 'Rounds of an app\'s frames, and the marks reviewers pin to them.');

  final GalleyContext c;

  @override
  void printUsage() => c.out.writeln(usage);

  /// `--version`, and `--version --json`: the check a producer runs before it plans (open round
  /// format § 3.1, step 1). `format.read` lists the majors read, each at any minor: a field of
  /// a minor newer than `format.write` is kept and reported, not refused (`RoundCheck`). Said
  /// from [RoundFormat], which the readers refuse by, so the answer cannot claim a format the
  /// readers do not take.
  @override
  Future<int?> runCommand(ArgResults topLevelResults) async {
    final json = topLevelResults.flag('json');
    if (topLevelResults.flag('version')) {
      if (topLevelResults.command != null) {
        throw UsageException('--version takes no command', usage);
      }
      final read = (RoundFormat.readable.toList()..sort());
      c.out.writeln(
        json
            ? const JsonEncoder.withIndent('  ').convert({
                ...ReleaseSaid.json,
                'format': {'read': read, 'write': '${RoundFormat.current}'},
              })
            : 'galley $galleyVersion: writes round format ${RoundFormat.current}, and reads '
                  '${read.map((m) => '$m.x').join(', ')}',
      );
      return 0;
    }
    if (json) {
      throw UsageException(
        '--json before a command goes with --version: a command\'s own --json goes after it',
        usage,
      );
    }
    return super.runCommand(topLevelResults);
  }
}

abstract class _GalleyCommand extends Command<int> {
  _GalleyCommand(this.c);

  final GalleyContext c;

  @override
  void printUsage() => c.out.writeln(usage);

  ArgResults get _args => argResults!;
  ArgResults get _global => globalResults!;

  String get app => _global.option('app')!;

  GalleyDirectory get galley => GalleyDirectory(_global.option('galley') ?? '$app/.galley');

  /// `--by`, and `--json`: every command that writes says what it wrote, as JSON for an agent,
  /// so an agent does not parse the line meant for a person, nor pull again to learn it.
  void addBy() => argParser
    ..addOption('by', help: 'Who is doing this. Defaults to GALLEY_BY.', valueHelp: 'name')
    ..addFlag('json', help: 'What was written, as one JSON document, for an agent.');

  void addWeb() => argParser.addOption(
    'web',
    help:
        'A built canvas to serve at /, in place of the release\'s. For working on the canvas '
        'itself.',
    valueHelp: 'dir',
  );

  /// `--web`'s build, else the pinned release's, from the cache or fetched into it.
  Future<CanvasSource> canvasToServe() async {
    if (_args.option('web') case final web?) {
      if (!File('$web/index.html').existsSync()) {
        throw Refused.invalid('$web has no index.html: give the canvas\'s build directory');
      }
      return CanvasAt(web);
    }
    final root = cacheDirectory(c.environment);
    if (root == null) {
      return const NoCanvas('there is nowhere to cache it: set GALLEY_CACHE, or HOME');
    }
    final (pin, cache) = (c.canvas, CanvasCache(root, fetch: c.fetch));
    if (!File('${cache.directoryOf(pin)}/index.html').existsSync()) {
      c.out.writeln('Fetching the canvas, ${pin.asset}, into $root (once)');
    }
    return cache.canvas(pin);
  }

  /// Who is doing this, in a galley kept here.
  String get by {
    final by = _args.option('by') ?? c.environment['GALLEY_BY'];
    if (by == null || by.trim().isEmpty) {
      throw UsageException('say who: --by <name>, or set GALLEY_BY', usage);
    }
    return by;
  }

  String? get note => _args.option('note');

  static const _featureLinks = ['pr', 'ticket', 'branch'];

  /// `--feature` and its links, for a command that renders a round (DESIGN D33).
  void addFeature() {
    argParser
      ..addOption(
        'feature',
        help: 'The feature the round is for: the same name on each of its rounds.',
        valueHelp: 'name',
      )
      ..addOption('pr', help: 'The feature\'s pull request, as a URL or #12.', valueHelp: 'link')
      ..addOption('ticket', help: 'The feature\'s ticket, such as SHOP-88.', valueHelp: 'key')
      ..addOption('branch', help: 'The branch the feature is built on.', valueHelp: 'name');
  }

  /// The feature `--feature` names, with its links; null when none is named.
  ///
  /// Asked before rendering, which takes minutes, so a mistyped option costs nothing. A link
  /// without a name is refused rather than kept: it would name no feature, and the round would
  /// quietly record less than it was given.
  RoundFeature? get feature {
    final links = {for (final k in _featureLinks) k: ?_args.option(k)};
    final name = _args.option('feature');
    if (name == null) {
      if (links.keys.firstOrNull case final k?) {
        throw UsageException('--$k names a link of a feature: give --feature too', usage);
      }
      return null;
    }
    try {
      return RoundFeature(name, pr: links['pr'], ticket: links['ticket'], branch: links['branch']);
    } on ArgumentError catch (e) {
      throw UsageException('--${e.name == 'name' ? 'feature' : e.name} ${e.message}', usage);
    }
  }

  /// Whether `--feature` or one of its links was given.
  bool get featureGiven => ['feature', ..._featureLinks].any((k) => _args.option(k) != null);

  LocalGalley get local => LocalGalley(galley, repository: app, now: c.now, newId: c.newId);

  /// The one positional argument: a mark's id.
  String get markArg {
    final rest = _args.rest;
    if (rest.isEmpty) throw UsageException('which mark?', usage);
    return rest.first;
  }

  /// The server and galley `.galley/server.json` names, or null when the galley is kept here.
  ServerLink? get link => ServerLink.read(galley.path);

  Future<_Linked>? _linked;

  /// The galley the commands act on, and who acts: the directory and `--by` (or GALLEY_BY),
  /// or, when it is linked to a server, the server's galley as the signed-in member, who acts
  /// as their alias there.
  ///
  /// `--by` is refused in a linked galley: the alias is the server's, and a name given here
  /// that differed from it would sign nothing. GALLEY_BY is ignored there, since it is set
  /// for the shell, not for one galley. [needsBy] is false for a command that writes nothing.
  Future<({Galley galley, String by})> acting({bool needsBy = true}) async {
    final l = link;
    if (l == null) return (galley: local as Galley, by: needsBy ? by : '');
    if (argParser.options.containsKey('by') && _args.wasParsed('by')) {
      throw UsageException(
        '--by is not given in a galley linked to ${l.url}: you act as your alias there',
        usage,
      );
    }
    final linked = await (_linked ??= _Linked.open(c, l));
    return (galley: linked.galley as Galley, by: linked.member.alias);
  }

  /// Appends the event [build] makes to the mark [id], and says what the mark is now.
  ///
  /// An event the core refuses to construct (a reopen with no note) is a usage error.
  Future<int> record(String id, MarkEvent Function(String by, DateTime at) build) async {
    final (:galley, :by) = await acting();
    final Mark next;
    try {
      next = await galley.record(id, (at) => build(by, at));
    } on ArgumentError catch (e) {
      throw UsageException('${e.message}', usage);
    }
    if (_args.flag('json')) {
      c.out.writeln(const JsonEncoder.withIndent('  ').convert({'mark': next.toJson()}));
    } else {
      c.out.writeln('${next.id}: ${next.status.name}');
    }
    return 0;
  }
}

/// `galley plan --axes <file>`: the frames a producer that is not Dart renders (open round format
/// § 3.1). It prints them as JSON and nothing else, so a producer reads stdout whole.
///
/// It plans through the same [planScreens] the Flutter producer does. Rejected: publishing the
/// planner's rules for each producer to reimplement. Frame keys are what marks carry forward on
/// (DESIGN D5), and two implementations of them would disagree on the first unusual uri.
final class _Plan extends _GalleyCommand {
  _Plan(super.c) {
    argParser.addOption(
      'axes',
      help: 'The scenarios, screens, axes and variants to plan, as JSON.',
      valueHelp: 'file',
    );
  }

  @override
  String get name => 'plan';

  @override
  String get description => 'Print the frames to render, for a producer that is not Flutter.';

  @override
  Future<int> run() async {
    // Not `mandatory: true`: args then throws an ArgumentError on reading it, which is a crash,
    // not the usage line a person needs.
    final path = _args.option('axes') ?? (throw UsageException('give --axes <file>', usage));
    final file = File(path);
    if (!file.existsSync()) throw Refused.invalid('$path does not exist');
    final Object? json;
    try {
      json = jsonDecode(await file.readAsString());
    } on FormatException catch (e) {
      throw FormatException('$path is not JSON: ${e.message}');
    }
    final request = PlanRequest.fromJson(json, path);
    final List<ScreenFrame> frames;
    try {
      frames = request.plan();
    } on ArgumentError catch (e) {
      throw Refused.invalid(
        '$path: ${e.name == null ? '' : '${e.name} '}${e.message}'
        '${e.invalidValue == null ? '' : ' (${e.invalidValue})'}',
      );
    }
    c.out.writeln(const JsonEncoder.withIndent('  ').convert(PlanRequest.answer(frames)));
    return 0;
  }
}

final class _Pack extends _GalleyCommand {
  _Pack(super.c) {
    argParser
      ..addOption('test', defaultsTo: 'test/galley_test.dart', help: 'The app\'s galley test.')
      ..addOption(
        'flutter',
        defaultsTo: 'flutter',
        help: 'The flutter executable (one path, not a command).',
      )
      ..addOption(
        'check',
        help:
            'A round another producer wrote, to check and adopt as the next round, in place of '
            'rendering one with Flutter.',
        valueHelp: 'dir',
      )
      ..addFlag(
        'dry-run',
        negatable: false,
        help: 'With --check: say what the check finds, and adopt nothing.',
      );
    addFeature();
  }

  @override
  String get name => 'pack';

  @override
  String get invocation => 'galley pack [options] [-- <flutter test args>]';

  @override
  String get description => 'Render a new round, and carry every mark into it.';

  @override
  Future<int> run() async {
    if (link case final l?) {
      throw Refused.invalid(
        'this galley is linked to ${l.url}: `galley push` renders a round and pushes it there',
      );
    }
    final named = feature;
    final g = galley;
    if (_args.option('check') case final dir?) return _adopt(g, dir, named);
    if (_args.flag('dry-run')) throw UsageException('--dry-run goes with --check', usage);
    // From the number taken to the marks carried, under the pack lock: two packs at once would
    // take the same number (see GalleyDirectory.packing).
    return g.packing(() => _render(g, named));
  }

  Future<int> _render(GalleyDirectory g, RoundFeature? named) async {
    final n = g.nextRound();
    final exit = await c
        .renderer(
          app: app,
          test: _args.option('test')!,
          flutter: _args.option('flutter')!,
          testArgs: _args.rest,
        )
        .render(g.roundPath(n));
    if (!g.rounds().contains(n)) {
      throw Refused.environment(
        'round $n did not finish: the galley test exited $exit and wrote no index.json. '
        '${noRoundWhy(exit)}. What it did write is kept in ${g.roundPath(n)}.',
      );
    }
    if (named != null) GalleyDirectory.writeFeature(g.roundPath(n), named);
    return _carry(g, n, exit);
  }

  /// `pack --check <dir>`: a round a producer that is not Flutter wrote, checked, then adopted
  /// as the next round and carried like a rendered one (open round format § 3.1, step 4).
  ///
  /// What the check finds is printed before it refuses, and the notes (missing frames) are
  /// printed when it passes too: a producer's author reads them on every run, not only the one
  /// that failed.
  Future<int> _adopt(GalleyDirectory g, String dir, RoundFeature? named) async {
    for (final option in ['test', 'flutter']) {
      if (_args.wasParsed(option)) {
        throw UsageException('--$option renders with Flutter, and --check adopts a round', usage);
      }
    }
    if (_args.rest.isNotEmpty) {
      throw UsageException(
        'arguments after -- go to flutter test, which --check does not run',
        usage,
      );
    }
    if (!File('$dir/index.json').existsSync()) {
      throw Refused.invalid('$dir has no index.json: give the directory the producer wrote');
    }
    final check = await RoundCheck.of(
      GalleyDirectory.filesAt(dir),
      exists: (path) async => File('$dir/$path').existsSync(),
    );
    for (final note in check.notes) {
      c.out.writeln('$dir: $note.');
    }
    if (!check.passes) {
      for (final problem in check.problems) {
        c.err.writeln('$dir: $problem');
      }
      throw Refused.invalid(
        '$dir does not pass the check: ${check.problems.length} '
        '${check.problems.length == 1 ? 'problem' : 'problems'}, above',
      );
    }
    if (_args.flag('dry-run')) {
      c.out.writeln('$dir passes the check. Nothing was adopted (--dry-run).');
      return 0;
    }
    return g.packing(() async {
      final n = g.adopt(dir);
      if (named != null) GalleyDirectory.writeFeature(g.roundPath(n), named);
      return _carry(g, n, 0);
    });
  }

  /// Carries every mark into round [n], just written, and says how the round and its marks came
  /// out. [exit] is what rendered it exited with.
  ///
  /// Under the write lock, so a mark raised while the round rendered is carried, and one raised
  /// after waits for the carry (LocalGalley.raise) rather than being written over by it.
  Future<int> _carry(GalleyDirectory g, int n, int exit) async {
    final stored = await g.readRound(n);
    final carried = await g.locked(() async {
      final last = g.lastPlaced();
      final carried = stored.round.carryAll([
        for (final p in last) p.carried,
      ], tapOf: await tapsOf(last, g.readRound));
      g.savePlacements(n, Placements(carried));
      return carried;
    });

    final errors = stored.frames.where((f) => f.record.status == FrameStatus.error).length;
    c.out.writeln(
      'Round $n: ${stored.frames.length} of ${stored.manifest.planned} planned frames, '
      '$errors errors. ${_provenance(stored.provenance)}',
    );
    if (_featureLine(stored) case final line?) c.out.writeln(line);
    c.out.writeln(_placementCounts(carried));
    for (final p in carried) {
      c.out.writeln('  ${p.mark.id}  ${p.placement.name}  ${p.frame}');
    }
    if (_exitNote(exit, errors, done: 'kept') case final note?) c.out.writeln(note);
    return 0;
  }

  /// What a galley test that exited [exit] says beside a round of [errors] error frames, or
  /// null when it passed. [done] is what became of the round: kept, or pushed.
  ///
  /// Each error frame fails its own test, so a failed run with error frames is accounted for.
  /// One without any is not: a test failed that wrote no error record (the round's setup or
  /// teardown, or an error the packer did not catch). It used to read "each error frame failed
  /// its test" under "0 errors", which the first adopting app read as a contradiction, and it
  /// was one: a frame whose screen threw as it was taken down (packer 0.5.4 records that).
  static String? _exitNote(int exit, int errors, {required String done}) => exit == 0
      ? null
      : errors > 0
      ? 'The galley test exited $exit: each error frame failed its test. The round is $done, '
            'with those frames as errors.'
      : 'The galley test exited $exit, and no frame is an error: a test failed that the round '
            'does not record, such as its setup or teardown. The test\'s output above says '
            'which. The round is $done as it was recorded.';

  /// The feature [stored] was rendered for, as a line; null when it names none.
  static String? _featureLine(StoredRound stored) => switch (stored.feature) {
    final f? => 'Feature: $f.',
    null => null,
  };

  static String _provenance(Recorded<RoundProvenance> recorded) => switch (recorded) {
    Unrecorded(:final reason) => 'Provenance unknown: $reason.',
    Known(value: final p) =>
      'Rendered from ${switch (p.commit) {
            Known(:final value) => value.substring(0, min(7, value.length)),
            Unrecorded(:final reason) => 'an unknown commit ($reason)',
          }}'
          '${switch (p.dirty) {
            Known(value: true) => ' with uncommitted changes',
            Known(value: false) => '',
            Unrecorded(:final reason) => ', tree state unknown ($reason)',
          }}'
          ', by ${p.producer}.',
  };

  static String _placementCounts(List<Carried> carried) {
    final counts = <String, int>{
      for (final k in ['exact', 'moved', 'lost', 'unplaced', 'retired']) k: 0,
    };
    for (final c in carried) {
      counts.update(c.placement.name, (v) => v + 1, ifAbsent: () => 1);
    }
    return 'Marks: ${carried.length} carried. '
        '${counts.entries.map((e) => '${e.value} ${e.key}').join(', ')}.';
  }
}

final class _MarkCommand extends _GalleyCommand {
  _MarkCommand(super.c) {
    argParser
      ..addOption('frame', help: 'The frame\'s key, as in its record.', valueHelp: 'key')
      ..addOption('at', help: 'A point in the frame, in logical pixels.', valueHelp: 'x,y')
      ..addOption('node', help: 'A widget\'s index path in the frame\'s tree.', valueHelp: '0.2.1')
      ..addOption('note', help: 'What is wrong.');
    addBy();
  }

  @override
  String get name => 'mark';

  @override
  String get description =>
      'Pin a note to a widget in the latest round. The canvas does this for reviewers; this is '
      'for an app\'s owner and for tests.';

  @override
  Future<int> run() async {
    final key = FrameKey.parse(_required('frame'));
    final at = _args.option('at'), path = _args.option('node');
    if ((at == null) == (path == null)) throw UsageException('give one of --at and --node', usage);
    final PinTarget target;
    if (at != null) {
      final xy = at.split(',').map(double.tryParse).toList();
      if (xy.length != 2 || xy.contains(null)) throw UsageException('--at is x,y', usage);
      target = AtPoint(xy[0]!, xy[1]!);
    } else {
      final indexPath = path!.split('.').map(int.tryParse).toList();
      if (indexPath.contains(null)) throw UsageException('--node is an index path, 0.2.1', usage);
      target = AtNode([...indexPath.nonNulls]);
    }
    final (:galley, :by) = await acting();
    final raised = await galley.raise(frame: key, target: target, note: _required('note'), by: by);
    if (_args.flag('json')) {
      c.out.writeln(
        const JsonEncoder.withIndent('  ').convert({
          'mark': raised.mark.toJson(),
          'round': raised.round,
          'node': {'node': raised.node.indexPath.join('.'), ...raised.node.toJson()},
        }),
      );
      return 0;
    }
    c.out.writeln('${raised.mark.id}: raised on ${raised.node} in round ${raised.round}');
    return 0;
  }

  String _required(String option) =>
      _args.option(option) ?? (throw UsageException('--$option is required', usage));
}

final class _Pull extends _GalleyCommand {
  _Pull(super.c) {
    argParser
      ..addFlag('json', help: 'One JSON document, for an agent.')
      ..addFlag('all', help: 'Every mark, not only those waiting on an answer.')
      ..addOption(
        'feature',
        help: 'Only the marks raised on a round of this feature.',
        valueHelp: 'name',
      );
  }

  @override
  String get name => 'pull';

  @override
  String get description => 'The marks waiting on an answer, where each one is now.';

  @override
  Future<int> run() async {
    final (galley: target, by: _) = await acting(needsBy: false);
    final all = _args.flag('all');
    final feature = _args.option('feature')?.trim();
    final work = await workItems(
      target,
      all: all,
      feature: feature,
      imageAt: _imageNamer(c, target),
    );
    // Refused, with --json too: an agent reading the items alone would take a mistyped name
    // for a feature with nothing waiting, which is the mistake this exists to stop.
    if ((feature, work.featureAbsent) case (final f?, final absent?)) {
      throw Refused.missing(absent.said(f));
    }
    if (_args.flag('json')) {
      c.out.writeln(const JsonEncoder.withIndent('  ').convert(work.toJson()));
      return 0;
    }
    final WorkItems(:items, :damaged, :featureUnknown, :ofOtherFeatures, :featureNewest) = work;
    // What the feature's newest round touched (DESIGN D37), first, as `galley status` says it of
    // the galley's newest: where the marks below are to be looked for, and what to check.
    if (featureNewest case FeatureNewest(:final round, :final touched)) {
      final what = 'What round $round, the newest of feature $feature, touched';
      switch (touched) {
        case Known(value: final t):
          c.out.writeln('$what: ${t.said}');
          c.out.writeln(jsonListsTouched(t.touched.length));
        case Unrecorded(:final reason):
          c.out.writeln('$what is not known: $reason.');
      }
    }
    // Said under whatever else is said, so the marks listed can be checked against the whole.
    void other() {
      if (ofOtherFeatures == 0) return;
      final marks = ofOtherFeatures == 1 ? 'mark' : 'marks';
      c.out.writeln('$ofOtherFeatures $marks of other features, or of none, left out.');
    }

    if (items.isEmpty && damaged.isEmpty && featureUnknown.isEmpty) {
      c.out.writeln(switch ((all, feature)) {
        (true, null) => 'No marks.',
        (false, null) => 'Nothing is waiting on an answer.',
        (true, final f?) => 'No mark is of feature $f.',
        (false, final f?) => 'No mark of feature $f is waiting on an answer.',
      });
      other();
      return 0;
    }
    for (final i in items) {
      final mark = i['mark']! as JsonMap;
      final at = (i['anchor']! as JsonMap)['location'];
      final location = at == null ? null : SourceLocation.fromJson(at, 'anchor.location');
      c.out.writeln(
        '${i['id']}  ${i['status']}  ${i['placement']} in round ${i['round']}  ${mark['frame']}\n'
        '    "${mark['note']}" (${mark['by']})${location == null ? '' : '\n    $location'}',
      );
    }
    // Whatever its status: a mark that does not read has no status anyone knows.
    for (final d in damaged) {
      c.out.writeln('${d.id}  does not read: ${d.why}');
    }
    for (final u in featureUnknown) {
      c.out.writeln('${u.id}  may be of feature $feature: ${u.why}');
    }
    other();
    return 0;
  }
}

/// The places reviewers tapped in the preview that Galley had nowhere to go from (DESIGN D22):
/// what to render, or capture, next.
final class _TriedCommand extends _GalleyCommand {
  _TriedCommand(super.c) {
    argParser.addFlag('json', help: 'One JSON document, for an agent.');
  }

  @override
  String get name => 'tried';

  @override
  String get description =>
      'The places reviewers tapped in the preview that it had nowhere to go from.';

  @override
  Future<int> run() async {
    final (galley: target, by: _) = await acting(needsBy: false);
    final tries = await target.tries();
    if (_args.flag('json')) {
      c.out.writeln(
        const JsonEncoder.withIndent('  ').convert({
          'tries': [for (final t in tries) t.toJson()],
        }),
      );
      return 0;
    }
    if (tries.isEmpty) {
      c.out.writeln('No places tried.');
      return 0;
    }
    // By round and screen, each in the order first tried: the screen is where the owner
    // looks, and a place is one on every frame of it (Tried.samePlace).
    final byScreen = <(int, String), List<Tried>>{};
    for (final t in tries) {
      (byScreen[(t.round, t.screen)] ??= []).add(t);
    }
    for (final MapEntry(key: (round, screen), value: places) in byScreen.entries) {
      c.out.writeln('round $round, $screen:');
      for (final t in places) {
        c.out.writeln(switch (t.place) {
          TriedHotspot(:final hotspot) => '  ${hotspot.described}  (${t.by})\n    ${hotspot.id}',
          TriedWidget(:final widget, :final type) =>
            '  a click on $widget${type == null ? '' : ' ($type)'}  (${t.by})',
        });
      }
    }
    return 0;
  }
}

/// Where the review stands (DESIGN D34): whether the newest round is approved, each reviewer's
/// newest verdict, and how many marks are unresolved. Reviewers give verdicts on the canvas;
/// there is no command to give one, since the owner's agent is not a reviewer.
final class _Status extends _GalleyCommand {
  _Status(super.c) {
    argParser
      ..addFlag('json', help: 'One JSON document, for an agent.')
      ..addOption(
        'feature',
        help:
            'Of this feature: its newest round, and the marks raised on its rounds, whatever '
            'round of another feature is newer.',
        valueHelp: 'name',
      );
  }

  @override
  String get name => 'status';

  @override
  String get description =>
      'Whether the newest round is approved, what each reviewer said, what its feature touched, '
      'and what is unresolved.';

  @override
  Future<int> run() async {
    final (galley: target, by: _) = await acting(needsBy: false);
    final status = await galleyStatus(target, feature: _args.option('feature')?.trim());
    if (_args.flag('json')) {
      c.out.writeln(const JsonEncoder.withIndent('  ').convert(status.toJson()));
      return 0;
    }
    final newest = status.newest;
    if (newest == null) {
      c.out.writeln('No finished round yet.');
      return 0;
    }
    c.out.writeln(
      '${status.feature == null ? 'Newest' : 'Newest of ${status.feature}'}: '
      '${_capital('$newest')}, ${status.approved ? 'approved' : 'not approved'}.',
    );
    // What its feature touched (DESIGN D37), as the canvas says it. The frames themselves are
    // in --json: a round with no base is every frame, too many lines for a summary.
    switch (status.newestFeature) {
      case null:
        break;
      case Known(value: final touched):
        c.out.writeln('  What ${newest.feature?.name} touched: ${touched.said}');
        c.out.writeln('  ${jsonListsTouched(touched.touched.length)}');
      case Unrecorded(:final reason):
        c.out.writeln('  What ${newest.feature?.name} touched is not known: $reason.');
    }
    for (final v in status.onNewest) {
      c.out.writeln('  ${_given(v)}');
    }
    // Said, not left out: with no line, "approved by one of three" reads as "approved by all"
    // (DESIGN D36).
    switch (status.everyReviewer) {
      case Known(value: final every):
        for (final r in every.where((r) => r.verdict == null)) {
          c.out.writeln('  ${r.by} has given no verdict on it');
        }
      case Unrecorded(:final reason):
        c.out.writeln('  Who else reviews it is not known: $reason.');
    }
    c.out.writeln(switch (status.newestApproved) {
      null => 'No round is approved.',
      final a when a.round == newest.round => 'It is the newest approved.',
      final a => 'Newest approved: $a.',
    });
    if (status.reviewers.isNotEmpty) {
      c.out.writeln('Each reviewer\'s newest verdict:');
      for (final v in status.reviewers) {
        c.out.writeln('  ${_given(v)}');
      }
    }
    final counts = [
      for (final MapEntry(key: status, value: n) in status.marks.entries)
        if (n > 0) '$n ${status.name}',
    ];
    c.out.writeln(
      '${_marks(status.unresolved)} unresolved'
      '${status.feature == null ? '' : ' of those raised on its rounds'}'
      '${counts.isEmpty ? '' : ' (${counts.join(', ')})'}.',
    );
    if (status.featureUnknown.isNotEmpty) {
      c.out.writeln(
        '${_marks(status.featureUnknown.length)} could be of it, and no count includes them:',
      );
      for (final u in status.featureUnknown) {
        c.out.writeln('  ${u.id}: ${u.why}');
      }
    }
    if (status.damaged.isNotEmpty) {
      c.out.writeln('${_marks(status.damaged.length)} do not read, and no count includes them:');
      for (final d in status.damaged) {
        c.out.writeln('  ${d.id}: ${d.why}');
      }
    }
    return 0;
  }

  static String _given(GivenVerdict v) =>
      '${v.verdict}  (${_marks(v.unresolvedThen)} unresolved then)';

  static String _marks(int n) => n == 1 ? '1 mark' : '$n marks';

  static String _capital(String s) => '${s[0].toUpperCase()}${s.substring(1)}';
}

/// `galley verdict`: a reviewer's word on a round, from the command line, as the canvas gives
/// it, so a reviewer who is an agent, or a person at a terminal, needs no browser.
///
/// On the newest round, or the newest of a feature (DESIGN D40): `--feature cart` gives it on
/// cart's newest round while a round of another feature is newer. The galley refuses any other
/// round ([verdictRefusal]), and a refusal for a round since superseded exits as a conflict.
final class _Verdict extends _GalleyCommand with _OfRound {
  _Verdict(super.c) {
    argParser
      ..addFlag('approve', negatable: false, help: 'Approve the round.')
      ..addFlag('ask-changes', negatable: false, help: 'Ask for changes to it.')
      ..addOption('note', help: 'Why, in a line. Asking for changes, say which.')
      ..addOption(
        'via',
        help:
            'The agent giving it for --by, who must be a reviewer. Defaults to GALLEY_VIA. '
            'Recorded with the verdict, which counts as --by\'s.',
        valueHelp: 'agent',
      );
    addOfRound();
    addBy();
  }

  @override
  String get name => 'verdict';

  @override
  String get invocation =>
      'galley verdict (--approve | --ask-changes) [--feature <name> | --round <n>] --by <name> '
      '[--via <agent>]';

  @override
  String get description =>
      'Approve a round, or ask for changes to it: the newest, or the newest of a feature.';

  @override
  Future<int> run() async {
    final kind = switch ((_args.flag('approve'), _args.flag('ask-changes'))) {
      (true, false) => VerdictKind.approved,
      (false, true) => VerdictKind.changesAsked,
      (true, true) => throw UsageException('--approve or --ask-changes, not both', usage),
      (false, false) => throw UsageException('say which: --approve or --ask-changes', usage),
    };
    final (galley: target, :by) = await acting();
    final round = await ofRound(target);
    final RoundVerdict given;
    try {
      given = await target.giveVerdict(
        round: round,
        kind: kind,
        by: by,
        note: note,
        via: _args.option('via') ?? c.environment['GALLEY_VIA'],
      );
    } on ArgumentError catch (e) {
      throw UsageException('${e.message}', usage);
    }
    if (_args.flag('json')) {
      write({'verdict': given.toJson()});
    } else {
      c.out.writeln('$given.');
    }
    return 0;
  }
}

/// `galley reviewers`: who may give a verdict in a galley on this machine, and `--add` and
/// `--remove` to change it (DESIGN D50).
///
/// Until its owner names one, no verdict is taken here: a name typed is not a reviewer, and an
/// agent must not approve its own round under its own name. A person whose agent gives a
/// verdict for them is named here, and the agent says so with `verdict --via`. In a galley
/// linked to a server the reviewers are its members, listed here and changed with `invite`
/// and `revoke`.
final class _Reviewers extends _GalleyCommand {
  _Reviewers(super.c) {
    argParser
      ..addMultiOption('add', help: 'Name a reviewer. Repeat for more.', valueHelp: 'name')
      ..addMultiOption('remove', help: 'No longer a reviewer. Repeat for more.', valueHelp: 'name');
    addBy();
  }

  @override
  String get name => 'reviewers';

  @override
  String get invocation => 'galley reviewers [--add <name>]... [--remove <name>]... [--by <name>]';

  @override
  String get description => 'Who may give a verdict here, and --add or --remove to change it.';

  @override
  Future<int> run() async {
    final (add, remove) = (_args.multiOption('add'), _args.multiOption('remove'));
    final changing = add.isNotEmpty || remove.isNotEmpty;
    final Recorded<List<String>> reviewers;
    if (link case final l?) {
      if (changing) {
        throw Refused.invalid(
          'the reviewers of a galley linked to ${l.url} are its members: `galley invite` one, '
          'or `galley revoke` one',
        );
      }
      reviewers = await (await acting(needsBy: false)).galley.reviewers();
    } else if (changing) {
      reviewers = Known(await local.changeReviewers(add: add, remove: remove, by: by));
    } else {
      reviewers = await local.reviewers();
    }
    if (_args.flag('json')) {
      c.out.writeln(const JsonEncoder.withIndent('  ').convert({'reviewers': reviewers.toJson()}));
      return 0;
    }
    switch (reviewers) {
      case Known(value: []):
        c.out.writeln('This galley has no reviewers: no verdict is taken until one is named.');
      case Known(value: final names):
        c.out.writeln('Reviewers: ${names.join(', ')}.');
      case Unrecorded(:final reason):
        c.out.writeln('Who reviews this galley is not known: $reason.');
    }
    return 0;
  }
}

final class _AnswerCommand extends _GalleyCommand {
  _AnswerCommand(super.c) {
    argParser
      ..addOption('commit', help: 'The commit with the fix (fixed).', valueHelp: 'sha')
      ..addOption('note', help: 'Why not (wont-fix), what to ask (question), or a remark.');
    addBy();
  }

  @override
  String get name => 'answer';

  @override
  String get invocation => 'galley answer <mark> <fixed|wont-fix|question> [options]';

  @override
  String get description => 'Answer a mark: fixed in a commit, won\'t fix, or a question back.';

  @override
  Future<int> run() async {
    final id = markArg;
    final rest = _args.rest;
    if (rest.length != 2) throw UsageException('give the mark and how it was answered', usage);
    final Answer answer;
    try {
      answer = switch (rest[1]) {
        'fixed' => Answer.fixed(commit: local.fullCommit(_commit()), note: note),
        'wont-fix' => Answer.wontFix(note: note ?? ''),
        'question' => Answer.question(note: note ?? ''),
        final other => throw UsageException('"$other" is not fixed, wont-fix or question', usage),
      };
    } on ArgumentError catch (e) {
      throw UsageException('${e.name}: ${e.message}', usage);
    }
    return record(id, (by, at) => Answered(answer, by: by, at: at));
  }

  String _commit() =>
      _args.option('commit') ?? (throw UsageException('fixed needs --commit <sha>', usage));
}

final class _Verify extends _GalleyCommand {
  _Verify(super.c) {
    addBy();
  }

  @override
  String get name => 'verify';

  @override
  String get invocation => 'galley verify <mark> --by <name>';

  @override
  String get description => 'Accept a mark\'s answer.';

  @override
  Future<int> run() async => record(markArg, (by, at) => Verified(by: by, at: at));
}

final class _Reopen extends _GalleyCommand {
  _Reopen(super.c) {
    argParser.addOption('note', help: 'What is still wrong.');
    addBy();
  }

  @override
  String get name => 'reopen';

  @override
  String get invocation => 'galley reopen <mark> --note <what> --by <name>';

  @override
  String get description => 'Refuse a mark\'s answer, saying what is still wrong.';

  @override
  Future<int> run() async {
    return record(markArg, (by, at) => Reopened(note ?? '', by: by, at: at));
  }
}

final class _Withdraw extends _GalleyCommand {
  _Withdraw(super.c) {
    argParser.addOption('note', help: 'Why: a duplicate of another mark, or a test.');
    addBy();
  }

  @override
  String get name => 'withdraw';

  @override
  String get invocation => 'galley withdraw <mark> --note <why> --by <name>';

  @override
  String get description =>
      'Take back a mark you raised. It is kept, with its history, and waits on no one.';

  @override
  Future<int> run() async => record(markArg, (by, at) => Withdrawn(note ?? '', by: by, at: at));
}

final class _Serve extends _GalleyCommand {
  _Serve(super.c) {
    argParser.addOption(
      'port',
      defaultsTo: '$defaultPort',
      help: 'The loopback port. 0 picks a free one.',
      valueHelp: 'n',
    );
    addWeb();
  }

  /// Fixed, so the canvas's address is the same every time and can be bookmarked. Rejected:
  /// a free port by default. Every run would print a new address to open.
  static const defaultPort = 7340;

  @override
  String get name => 'serve';

  @override
  String get description =>
      'Serve the galley on this machine for the canvas: its rounds, its marks, and new marks '
      'and events. Loopback only. Stops on Ctrl-C.';

  @override
  Future<int> run() async {
    if (link case final l?) {
      // Rejected: serving the directory anyway. Its marks are not the server's, and the canvas
      // would show a galley that looks whole and is not.
      throw Refused.invalid(
        'this galley is linked to ${l.url}, and `serve` shows a galley kept here. Its canvas is '
        'on the server: ${canvasLink(l.url, l.galley)}. `galley unlink` serves this directory '
        'again',
      );
    }
    final port = int.tryParse(_args.option('port')!);
    if (port == null || port < 0 || port > 65535) {
      throw UsageException('--port is 0 to 65535', usage);
    }
    final canvas = await canvasToServe();
    final GalleyServer server;
    try {
      server = await GalleyServer.start(local, port: port, canvas: canvas);
    } on SocketException catch (e) {
      final holder = port == 0 ? null : await portHolder(port);
      throw Refused.environment(
        'could not listen on port $port (${e.osError?.message ?? e.message})'
        '${holder == null ? '' : ': $holder'}',
      );
    }
    c.out.writeln('Serving ${galley.path} at ${server.url}  (Ctrl-C stops it)');
    if (canvas case NoCanvas(:final why)) {
      // Said, not hidden (DESIGN D14): the API still answers, and the address alone would
      // look like a canvas that failed to load.
      c.err.writeln(
        'galley: no canvas at ${server.url}: $why. The API is served; '
        '`--web <dir>` serves a built canvas.',
      );
    }
    await c.untilStopped();
    await server.close();
    return 0;
  }
}

final class _Host extends _GalleyCommand {
  _Host(super.c) {
    argParser
      ..addOption(
        'port',
        defaultsTo: '$defaultPort',
        help: 'The loopback port. 0 picks a free one.',
        valueHelp: 'n',
      )
      ..addOption(
        'data',
        help: 'Where its galleys are kept. Defaults to galley/host under the user data directory.',
        valueHelp: 'dir',
      )
      ..addOption(
        'owner',
        help: 'An email that may sign in and make galleys (GALLEY_OWNERS, on a hosted server).',
        valueHelp: 'email',
      );
    addWeb();
  }

  /// Not `serve`'s, so the two can run at once.
  static const defaultPort = 8090;

  @override
  String get name => 'host';

  @override
  String get description =>
      'Run a Galley server on this machine: Galley\'s zonai project behind its front door, on '
      'loopback. Sign-in codes are written to its data directory, unless GALLEY_SMTP_HOST or '
      'GALLEY_ACCESS_TEAM is set (docs/HOSTING.md). Stops on Ctrl-C.';

  @override
  Future<int> run() async {
    final port = int.tryParse(_args.option('port')!);
    if (port == null || port < 0 || port > 65535) {
      throw UsageException('--port is 0 to 65535', usage);
    }
    final cache = cacheDirectory(c.environment);
    if (cache == null) {
      throw const Refused.environment(
        'there is nowhere to cache the server: set GALLEY_CACHE, or HOME',
      );
    }
    final data =
        _args.option('data') ??
        switch (dataDirectory(c.environment)) {
          final d? => '$d/host',
          null => throw const Refused.environment(
            'there is nowhere to keep its data: give --data <dir>',
          ),
        };
    c.out.writeln('Starting a Galley server (the first start builds it into $cache)');
    final canvas = await canvasToServe();
    final server = await LocalServer.start(
      data: data,
      cache: ArchiveCache(cache, fetch: c.fetch),
      port: port,
      canvas: switch (canvas) {
        CanvasAt(:final directory) => directory,
        NoCanvas() => null,
      },
      // The operator's setting a hosted server reads (DESIGN D18), so `--owner` here is
      // GALLEY_OWNERS there, made by the same hook.
      environment: {'GALLEY_OWNERS': ?_args.option('owner')},
      // The operator's other settings, as GALLEY_ACCESS_TEAM or GALLEY_URL, are read from the
      // environment it was run in, as a hosted server reads them (docs/HOSTING.md).
      inherited: c.environment,
      say: c.out.writeln,
    );
    try {
      if (_args.option('owner') case final owner?) {
        c.out.writeln('${owner.toLowerCase()} can sign in');
      }
      c.out
        ..writeln('Hosting $data at ${server.url}  (Ctrl-C stops it)')
        ..writeln(switch (c.environment['GALLEY_ACCESS_TEAM']) {
          _ when server.writesCodes => 'Sign-in codes are written to ${server.otpDirectory}',
          final team? when team.trim().isNotEmpty =>
            'Reviewers sign in through Cloudflare Access ($team)',
          _ => 'Sign-in codes are mailed through ${c.environment['GALLEY_SMTP_HOST']}',
        });
      if (canvas case NoCanvas(:final why)) {
        // Said, as `serve` says it (DESIGN D14): the API answers, and the CLI works; a
        // reviewer's link would open nothing.
        c.err.writeln(
          'galley: no canvas at ${server.url}: $why. The API is served; `--web <dir>` serves '
          'a built canvas.',
        );
      } else {
        c.out.writeln(
          'The canvas is at ${server.url}; each galley\'s link is printed by '
          '`galley link` and `galley invite`.',
        );
      }
      final stopped = await Future.any([
        c.untilStopped().then((_) => null),
        server.exitCode.then<int?>((code) => code),
      ]);
      if (stopped != null) {
        throw Refused.environment('the server stopped by itself, with exit code $stopped');
      }
      return 0;
    } finally {
      await server.close();
    }
  }
}

final class _Bundle extends _GalleyCommand {
  _Bundle(super.c) {
    argParser.addOption(
      'platform',
      defaultsTo: 'linux-x64',
      help: 'The machine it runs on: ${bundleTargets.join(', ')}.',
      valueHelp: 'name',
    );
    addWeb();
  }

  @override
  String get name => 'bundle';

  @override
  String get invocation => 'galley bundle <dir>';

  @override
  String get description =>
      'Write a Galley server to <dir>, for a machine elsewhere: zonai and Galley\'s project built '
      'for it, the front door, the canvas, a run script and a Dockerfile (docs/HOSTING.md).';

  @override
  Future<int> run() async {
    final rest = _args.rest;
    if (rest.length != 1) throw UsageException('give the directory to write it to', usage);
    final platform = _args.option('platform')!;
    final target = bundleTarget(platform);
    if (target == null) {
      throw UsageException('--platform is ${bundleTargets.join(', ')}, not $platform', usage);
    }
    final cache = cacheDirectory(c.environment);
    if (cache == null) {
      throw const Refused.environment(
        'there is nowhere to cache the server: set GALLEY_CACHE, or HOME',
      );
    }
    final canvas = switch (await canvasToServe()) {
      CanvasAt(:final directory) => directory,
      // Refused, where `host` serves the API alone: a hosted server is for reviewers, and
      // their link would open nothing.
      NoCanvas(:final why) => throw Refused.environment(
        'no canvas to serve: $why. `--web <dir>` bundles a built one.',
      ),
    };
    final build = await GalleySource.resolve().build(
      ArchiveCache(cache, fetch: c.fetch),
      target: target,
      say: c.out.writeln,
    );
    c.out.writeln('Writing a Galley server for $target to ${rest.single}');
    writeBundle(
      to: rest.single,
      build: build,
      canvas: canvas,
      canvasNamed: _args.option('web') == null ? 'release ${c.canvas.version}' : 'a build',
      made: c.now(),
    );
    c.out.writeln(
      // As docs/HOSTING.md says it: flyctl reads fly.toml from the directory it runs in, and
      // builds from it. Fly's docs leave open whether `fly deploy <dir>` reads <dir>'s own.
      'Written. Put a fly.toml in it, then `cd ${rest.single} && fly deploy --ha=false '
      '--remote-only` (docs/HOSTING.md).',
    );
    return 0;
  }
}

/// Where `galley status` and `pull --feature` point an agent for the [n] frames a feature touched; when it touched
/// none, that, rather than "--json lists the 0 frames", which the first adopting team found
/// read oddly on a round that changed nothing.
String jsonListsTouched(int n) => switch (n) {
  0 => 'It touched no frame.',
  1 => '--json lists the frame it touched.',
  _ => '--json lists the $n frames it touched.',
};
