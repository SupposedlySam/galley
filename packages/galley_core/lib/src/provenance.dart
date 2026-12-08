import 'commit.dart';
import 'json.dart';

/// A fact about a round that was either recorded or not, never left blank.
///
/// "The packer could not run git" must not be stored in the same shape as "the tree was
/// clean", so an unknown carries its reason (DESIGN.md, "An unknown is never nothing").
sealed class Recorded<T extends Object> {
  const Recorded();

  /// Reads `{"value": v}` or `{"unknown": "why"}`, with [value] reading `v`.
  factory Recorded.fromJson(
    Object? json,
    String context,
    T Function(JsonReader r, String key) value,
  ) {
    final r = JsonReader(json, context);
    final unknown = r.optionalString('unknown');
    final hasValue = (json as Map).containsKey('value');
    return switch ((hasValue, unknown)) {
      (true, null) => Known(value(r, 'value')),
      (false, final String why) => Unrecorded(why),
      _ => throw FormatException('$context: exactly one of "value" and "unknown" is required'),
    };
  }

  /// The JSON form [Recorded.fromJson] reads.
  JsonMap toJson();
}

/// It was recorded: [value].
final class Known<T extends Object> extends Recorded<T> {
  /// Recorded as [value].
  const Known(this.value);

  /// What was recorded.
  final T value;

  @override
  JsonMap toJson() => {'value': value};

  @override
  String toString() => '$value';
}

/// It could not be recorded, for [reason].
final class Unrecorded<T extends Object> extends Recorded<T> {
  /// Not recorded, for [reason]. Throws an [ArgumentError] if [reason] is blank.
  Unrecorded(this.reason) {
    if (reason.trim().isEmpty) throw ArgumentError.value(reason, 'reason', 'must say why');
  }

  /// Why it could not be recorded.
  final String reason;

  @override
  JsonMap toJson() => {'unknown': reason};

  @override
  String toString() => 'unknown ($reason)';
}

/// The version of the files a round is written in: `round.json`'s `format`, `<major>.<minor>`.
///
/// A reader refuses a major it does not know, so a round it would misread is never shown, and
/// reads any minor of a major it knows, keeping the fields it does not
/// (docs/proposals/open-round-format.md § 2). Rejected: the package version, which changes with
/// every fix to the canvas and would make a producer that is not Dart track Galley's releases.
final class RoundFormat {
  /// The format [major].[minor]. Throws an [ArgumentError] if either is negative.
  RoundFormat(this.major, this.minor) {
    if (major < 0 || minor < 0) throw ArgumentError('format $major.$minor: must not be negative');
  }

  /// Reads `<major>.<minor>`.
  factory RoundFormat.parse(String text, String context) {
    final m = RegExp(r'^(0|[1-9]\d*)\.(0|[1-9]\d*)$').firstMatch(text);
    if (m == null) throw FormatException('$context: "$text" is not <major>.<minor>');
    return RoundFormat(int.parse(m[1]!), int.parse(m[2]!));
  }

  /// What this Galley writes.
  static final current = RoundFormat(1, 0);

  /// The majors this Galley reads. A round from before `format` was written is read through
  /// [RoundProvenance.fromJson]'s mapping, not as a major.
  static const readable = {1};

  /// Breaking changes.
  final int major;

  /// Additions a reader of the same [major] may ignore.
  final int minor;

  @override
  bool operator ==(Object other) =>
      other is RoundFormat && other.major == major && other.minor == minor;

  @override
  int get hashCode => Object.hash(major, minor);

  @override
  String toString() => '$major.$minor';
}

/// What wrote a round: [name] (`flutter`, `playwright`), the [version] of the thing that
/// rendered it, and the [runtime] it ran on.
///
/// Replaces 0.6's `flutter: <version>`, which only one producer could write. The two versions
/// are recorded or unknown with a reason, as every fact of a round is.
final class Producer {
  /// A producer. Throws an [ArgumentError] if [name] is not lower-case words joined by `-`, or
  /// [settle] is blank.
  Producer({required this.name, required this.version, required this.runtime, this.settle}) {
    if (!RegExp(r'^[a-z][a-z0-9]*(-[a-z0-9]+)*$').hasMatch(name)) {
      throw ArgumentError.value(name, 'name', 'must be lower-case words joined by "-"');
    }
    if (settle case final s? when s.trim().isEmpty) {
      throw ArgumentError.value(s, 'settle', 'must say how, or be left out');
    }
  }

  /// Reads the form [toJson] writes.
  factory Producer.fromJson(Object? json, String context) {
    final r = JsonReader(json, context);
    return Producer(
      name: r.string('name'),
      version: r.read('version', (j, c) => Recorded.fromJson(j, c, (r, k) => r.string(k))),
      runtime: r.read('runtime', (j, c) => Recorded.fromJson(j, c, (r, k) => r.string(k))),
      settle: r.optionalString('settle'),
    );
  }

  /// The Flutter producer's [name].
  static const flutter = 'flutter';

  /// Who rendered the round. Never unknown: a round nobody claims cannot be compared like with
  /// like.
  final String name;

  /// The version of what rendered it: Flutter's framework version, or the browser's.
  final Recorded<String> version;

  /// What it ran on: `dart 3.13.3`, `chromium 131.0`, an OS and a simulator image.
  final Recorded<String> runtime;

  /// How a producer without [Capability.fakeTime] decides a frame has settled, for example
  /// `network-idle+2-raf`. Null for one that advances a fake clock.
  final String? settle;

  /// The JSON form [Producer.fromJson] reads.
  JsonMap toJson() => {
    'name': name,
    'version': version.toJson(),
    'runtime': runtime.toJson(),
    if (settle != null) 'settle': settle,
  };

  @override
  String toString() => '$name $version on $runtime';
}

/// The registry of what a producer may say it supplied (docs/proposals/open-round-format.md
/// § 3.2). A round leaves out what its producer did not supply, and the canvas says what that
/// leaves unshown rather than showing nothing.
abstract final class Capability {
  /// An element tree with rects.
  static const tree = 'tree';

  /// A `file:line:col` per node.
  static const sourceLocation = 'source-location';

  /// Stable ids the app's authors gave (a key, a test id, a data attribute).
  static const keys = 'keys';

  /// An accessibility label per node, and a digest of the accessibility tree.
  static const a11y = 'a11y';

  /// Tap targets, each with an id ([RoundProvenance.hotspotId]).
  static const hotspots = 'hotspots';

  /// Frames reached by following a tap (DESIGN D23).
  static const afterTap = 'after-tap';

  /// A frame per scroll stop (DESIGN D25).
  static const scrollPages = 'scroll-pages';

  /// Settling under a clock the producer controls.
  static const fakeTime = 'fake-time';

  /// Reserved for frame-by-frame motion (§ 7). No round of format 1 may claim it: what a timed
  /// sequence is has not been designed, and a claim now would be a promise nothing checks.
  static const motion = 'motion';

  /// Every name in format 1's registry.
  static const registry = {
    tree,
    sourceLocation,
    keys,
    a11y,
    hotspots,
    afterTap,
    scrollPages,
    fakeTime,
    motion,
  };
}

/// Where a producer takes each hotspot's id from: one rung, the same for every hotspot of the
/// round (docs/proposals/open-round-format.md § 3.4).
///
/// The id is part of the key of every frame after the tap (`frame_key.dart`), so a rung chosen
/// per hotspot would let a test id added to one button rekey every screen after it, and lose
/// every mark on them. `rect` is not a rung here: every layout change would rekey.
enum HotspotIdRung {
  /// An id the app's authors gave.
  key,

  /// The creation site, `lib/home.dart:40:12#0`: what every Flutter round has used.
  source,

  /// The role, the ancestor path and the order among siblings. Never the label, which a copy
  /// edit or a locale changes.
  a11y;

  /// Reads a rung's [name], refusing any other.
  static HotspotIdRung parse(String text, String context) => values.firstWhere(
    (r) => r.name == text,
    orElse: () => throw FormatException(
      '$context: "$text" is not one of ${values.map((r) => r.name).join(', ')}',
    ),
  );
}

/// Where a round came from: the app's commit, whether its tree had uncommitted changes, what
/// rendered it, and when. Also what the round can show: its [capabilities], and where its
/// hotspot ids come from. Written as the round's `round.json`.
///
/// A reviewer's "this is fixed" means "fixed in this commit". Without the commit a round
/// cannot be matched with the answers that say which commit fixed a mark. A dirty tree is
/// recorded because a round rendered from uncommitted changes shows a commit it does not
/// match.
final class RoundProvenance {
  /// Provenance from its parts. Throws an [ArgumentError] if [at] is not UTC, a known commit is
  /// not a SHA, [format]'s major is not one this Galley reads, a capability is not in the
  /// registry or is [Capability.motion], or [hotspotId] and [Capability.hotspots] disagree.
  RoundProvenance({
    required this.commit,
    required this.dirty,
    required this.producer,
    required this.capabilities,
    required this.hotspotId,
    required this.at,
    RoundFormat? format,
    JsonMap unread = const {},
  }) : format = format ?? RoundFormat.current,
       unread = Map.unmodifiable(unread) {
    if (!at.isUtc) throw ArgumentError.value(at, 'at', 'must be UTC');
    if (commit case Known(:final value) when !isCommitSha(value)) {
      throw ArgumentError.value(value, 'commit', 'must be a 7 to 40 character hex SHA');
    }
    if (!RoundFormat.readable.contains(this.format.major)) {
      throw ArgumentError.value('${this.format}', 'format', 'is not a major this Galley reads');
    }
    for (final key in unread.keys) {
      if (_written.contains(key)) {
        throw ArgumentError.value(key, 'unread', 'is a field this Galley reads');
      }
    }
    if (capabilities case Known(:final value)) {
      // An unregistered name is refused, not kept: within a major the registry grows only by a
      // minor, and a reader of that minor knows the name. A misspelt "hotspot" kept would read
      // as a round that records no taps.
      for (final c in value) {
        if (!Capability.registry.contains(c)) {
          throw ArgumentError.value(c, 'capabilities', 'is not in the registry');
        }
      }
      if (value.contains(Capability.motion)) {
        throw ArgumentError.value(Capability.motion, 'capabilities', 'is reserved in format 1');
      }
      if (value.contains(Capability.hotspots) != (hotspotId != null)) {
        throw ArgumentError.value(
          hotspotId?.name,
          'hotspotId',
          'is required with the "hotspots" capability, and only with it',
        );
      }
    }
  }

  /// Reads the form [toJson] writes, and a round from before `format` was written (0.6 and
  /// earlier) through the mapping in docs/proposals/open-round-format.md § 6: `flutter` becomes
  /// the Flutter [producer]'s version, its hotspots are of the [HotspotIdRung.source] rung, as
  /// every 0.6 id is, and what it did not record is [Unrecorded] with that reason.
  ///
  /// A format whose major this Galley does not read is refused, naming it. Fields this Galley
  /// does not read are kept in [unread] and written back, so nothing a newer minor wrote is
  /// erased.
  factory RoundProvenance.fromJson(Object? json, String context) {
    final r = JsonReader(json, context);
    final map = json as Map<Object?, Object?>;
    try {
      final format = r.optionalString('format');
      if (format == null) return _fromBeforeFormat(r, map);
      final read = RoundFormat.parse(format, '$context.format');
      if (!RoundFormat.readable.contains(read.major)) {
        throw FormatException(
          '$context: format $read, and this Galley reads format '
          '${RoundFormat.readable.join(', ')}: upgrade Galley to read it',
        );
      }
      return RoundProvenance(
        format: read,
        commit: r.read('commit', (j, c) => Recorded.fromJson(j, c, (r, k) => r.string(k))),
        dirty: r.read('dirty', (j, c) => Recorded.fromJson(j, c, (r, k) => r.boolean(k))),
        producer: r.read('producer', Producer.fromJson),
        capabilities: r.read(
          'capabilities',
          (j, c) => Recorded.fromJson(j, c, (r, k) => _capabilities(r, k, '$c.$k')),
        ),
        hotspotId: switch (r.optionalString('hotspotId')) {
          null => null,
          final s => HotspotIdRung.parse(s, '$context.hotspotId'),
        },
        at: r.utcTime('at'),
        unread: _unread(map, _written),
      );
    } on ArgumentError catch (e) {
      throw FormatException('$context.${e.name}: ${e.message}');
    }
  }

  static RoundProvenance _fromBeforeFormat(JsonReader r, Map<Object?, Object?> map) =>
      RoundProvenance(
        commit: r.read('commit', (j, c) => Recorded.fromJson(j, c, (r, k) => r.string(k))),
        dirty: r.read('dirty', (j, c) => Recorded.fromJson(j, c, (r, k) => r.boolean(k))),
        producer: Producer(
          name: Producer.flutter,
          version: r.read('flutter', (j, c) => Recorded.fromJson(j, c, (r, k) => r.string(k))),
          runtime: Unrecorded(_beforeFormat),
        ),
        // Rejected: the capabilities the Flutter producer has now. Which of them an old round
        // had depends on its version (scroll pages, the semantics digest from 0.5.34) and its
        // host (after-tap can be turned off), and round.json recorded neither.
        capabilities: Unrecorded(_beforeFormat),
        hotspotId: HotspotIdRung.source,
        at: r.utcTime('at'),
        unread: _unread(map, const {'commit', 'dirty', 'flutter', 'at'}),
      );

  static JsonMap _unread(Map<Object?, Object?> map, Set<String> read) => {
    for (final MapEntry(:key, :value) in map.entries)
      if (!read.contains(key)) key as String: value,
  };

  static const _beforeFormat = 'the round was packed before round.json had a format (0.6)';

  /// The fields [toJson] writes, which [unread] never holds.
  static const _written = {
    'format',
    'commit',
    'dirty',
    'producer',
    'capabilities',
    'hotspotId',
    'at',
  };

  static Set<String> _capabilities(JsonReader r, String key, String context) {
    final names = <String>{};
    for (final c in r.list(key)) {
      if (c is! String) throw FormatException('$context: $c is not a string');
      if (!names.add(c)) throw FormatException('$context: "$c" is listed twice');
    }
    return Set.unmodifiable(names);
  }

  /// The version of the files the round is written in.
  final RoundFormat format;

  /// The app's commit (`git rev-parse HEAD`).
  final Recorded<String> commit;

  /// Whether the app's working tree had changes not in [commit].
  final Recorded<bool> dirty;

  /// What rendered the round.
  final Producer producer;

  /// What the round's producer supplied, from [Capability.registry]. Unknown for a round from
  /// before format 1, which did not say.
  final Recorded<Set<String>> capabilities;

  /// Where each hotspot's id comes from. Null if, and only if, the round says it has no
  /// [Capability.hotspots]. A round from before format 1 is [HotspotIdRung.source].
  final HotspotIdRung? hotspotId;

  /// When the round was packed, in UTC.
  final DateTime at;

  /// The fields of `round.json` this Galley does not read, kept to be written back.
  final JsonMap unread;

  /// Whether the round says its producer supplied [capability]; null if the round did not say.
  bool? has(String capability) => switch (capabilities) {
    Known(:final value) => value.contains(capability),
    Unrecorded() => null,
  };

  /// The JSON form [RoundProvenance.fromJson] reads. A round read from before format 1 is
  /// written in format 1, with the mapping's unknowns.
  JsonMap toJson() => {
    ...unread,
    'format': '$format',
    'commit': commit.toJson(),
    'dirty': dirty.toJson(),
    'producer': producer.toJson(),
    // Sorted, so two packs of the same round write the same bytes.
    'capabilities': switch (capabilities) {
      Known(:final value) => {
        'value': [...value]..sort(),
      },
      Unrecorded(:final reason) => {'unknown': reason},
    },
    if (hotspotId case final rung?) 'hotspotId': rung.name,
    'at': at.toIso8601String(),
  };
}
