import 'below.dart';
import 'device.dart';
import 'frame_key.dart';
import 'geometry.dart';
import 'hotspot.dart';
import 'json.dart';
import 'sha256.dart';

/// How a frame's render ended.
enum FrameStatus {
  /// It settled, it was captured, and the two renders agreed.
  rendered,

  /// It was still animating when the settle budget ran out. Galley stopped every ticker and
  /// captured that state. The picture is real but not one a user waits to see, so the card says
  /// so.
  frozen,

  /// It threw, landed on another screen, or rendered differently twice. The frame is an error
  /// card, never a missing frame (DESIGN.md, "An unknown is never nothing").
  error,
}

/// Where the app was when the frame was captured.
///
/// This is a sealed type and not a nullable uri. "Galley could not read it" must never be
/// stored in the same shape as "it matched".
sealed class Landing {
  const Landing();

  /// Reads the form [toJson] writes.
  factory Landing.fromJson(Object? json, String context) {
    final r = JsonReader(json, context);
    final uri = r.optionalString('uri');
    final unknown = r.optionalString('unknown');
    return switch ((uri, unknown)) {
      (final String u, null) => LandedAt(Uri.parse(u)),
      (null, final String why) => LandingUnknown(why),
      _ => throw FormatException('$context: exactly one of "uri" and "unknown" is required'),
    };
  }

  /// The JSON form [Landing.fromJson] reads.
  JsonMap toJson();
}

/// The app's router reported [uri].
final class LandedAt extends Landing {
  /// Landed at [uri].
  const LandedAt(this.uri);

  /// What the router reported, as its parser would restore it.
  final Uri uri;

  /// Whether this is the screen [expected] names. The paths must match, ignoring a trailing
  /// `/`. The query parameters must match too, in any order. The fragment is ignored, because
  /// a router does not navigate on it.
  bool isAt(Uri expected) => _path(uri) == _path(expected) && _sameQuery(uri, expected);

  static String _path(Uri u) {
    final p = u.path;
    return p.length > 1 && p.endsWith('/') ? p.substring(0, p.length - 1) : (p.isEmpty ? '/' : p);
  }

  static bool _sameQuery(Uri a, Uri b) {
    final qa = a.queryParametersAll, qb = b.queryParametersAll;
    if (qa.length != qb.length) return false;
    for (final MapEntry(:key, :value) in qa.entries) {
      final other = qb[key];
      if (other == null || other.length != value.length) return false;
      for (var i = 0; i < value.length; i++) {
        if (other[i] != value[i]) return false;
      }
    }
    return true;
  }

  @override
  JsonMap toJson() => {'uri': uri.toString()};

  @override
  String toString() => '$uri';
}

/// Galley could not tell where the app was, for [reason]. For example, the app has no `Router`.
/// A frame with this landing is never reported as having reached its screen.
final class LandingUnknown extends Landing {
  /// Unknown, for [reason].
  const LandingUnknown(this.reason);

  /// Why Galley could not tell.
  final String reason;

  @override
  JsonMap toJson() => {'unknown': reason};

  @override
  String toString() => 'unknown ($reason)';
}

/// Something Galley noticed about a frame that a reviewer should know, short of an error.
final class Finding {
  /// A finding of [kind], explained by [message], optionally at [rect].
  Finding({required this.kind, required this.message, this.rect}) {
    if (!FrameKey.isValidId(kind)) throw ArgumentError.value(kind, 'kind', 'not a valid id');
  }

  /// Reads the form [toJson] writes.
  factory Finding.fromJson(Object? json, String context) {
    final r = JsonReader(json, context);
    try {
      return Finding(
        kind: r.string('kind'),
        message: r.string('message'),
        rect: r.readOptional('rect', LogicalRect.fromJson),
      );
    } on ArgumentError catch (e) {
      throw FormatException('$context: ${e.message}');
    }
  }

  /// A short id: `missing-font`, `network-image`, `frozen`.
  final String kind;

  /// What was observed, in a sentence.
  final String message;

  /// Where on the frame, in logical pixels, when it has a place.
  final LogicalRect? rect;

  /// The JSON form [Finding.fromJson] reads.
  JsonMap toJson() => {'kind': kind, 'message': message, if (rect != null) 'rect': rect!.toJson()};

  @override
  String toString() => '$kind: $message';
}

/// Everything a round keeps about one frame, apart from its pixels and its tree, which are
/// files of their own named here.
final class FrameRecord {
  /// A record. An [FrameStatus.error] record must carry at least one error, and the other
  /// statuses carry none. That way the status and the errors can never disagree. A digest of
  /// [pixels] needs an [image]: the digest of an image not kept is of nothing a reviewer sees.
  FrameRecord({
    required this.key,
    required this.scenario,
    required this.uri,
    required this.landing,
    required this.status,
    required this.device,
    required this.essential,
    List<String> errors = const [],
    List<Finding> findings = const [],
    this.screenName,
    this.image,
    this.pixels,
    this.semantics,
    this.tree,
    List<Hotspot>? hotspots,
    this.after,
    this.below,
  }) : errors = List.unmodifiable(errors),
       findings = List.unmodifiable(findings),
       hotspots = hotspots == null ? null : List.unmodifiable(hotspots) {
    if ((status == FrameStatus.error) != errors.isNotEmpty) {
      throw ArgumentError(
        'frame $key: status ${status.name} with ${errors.length} error(s); an error record '
        'needs an error, and only an error record may have one',
      );
    }
    if (status == FrameStatus.error && hotspots != null) {
      throw ArgumentError('frame $key: an error record with hotspots, from a render that failed');
    }
    if (status == FrameStatus.error && below != null) {
      throw ArgumentError(
        'frame $key: an error record with what is below it, from a render that '
        'failed',
      );
    }
    final digest = pixels;
    if (digest != null && image == null) {
      throw ArgumentError('frame $key: a digest of pixels with no image');
    }
    if (digest != null && !Sha256.isName(digest)) {
      throw ArgumentError.value(digest, 'pixels', 'is not a SHA-256 in lower-case hex');
    }
    if (semantics case final s? when !Sha256.isName(s)) {
      throw ArgumentError.value(s, 'semantics', 'is not a SHA-256 in lower-case hex');
    }
    if (status == FrameStatus.error && semantics != null) {
      throw ArgumentError('frame $key: an error record with a digest of its semantics');
    }
    final afterValue = key[FrameKey.afterAxis];
    final tapped = after?.leads.after;
    if (afterValue != tapped || (after == null) != (afterValue == null)) {
      throw ArgumentError(
        'frame $key: shows the screen after ${after == null ? 'no tap' : 'tap ${after!.id}'}, '
        'which changed it to ${tapped ?? 'nothing captured'}; the key and the tap must agree',
      );
    }
    if (screenName case final n? when n.trim().isEmpty) {
      throw ArgumentError('frame $key: a screen name that is blank');
    }
  }

  /// Reads the form [toJson] writes.
  factory FrameRecord.fromJson(Object? json, String context) {
    final r = JsonReader(json, context);
    final statusName = r.string('status');
    final key = r.string('key');
    try {
      return FrameRecord(
        key: FrameKey.parse(key),
        scenario: r.string('scenario'),
        uri: Uri.parse(r.string('uri')),
        landing: r.read('landing', Landing.fromJson),
        status: FrameStatus.values.firstWhere(
          (s) => s.name == statusName,
          orElse: () => throw FormatException('$context.status: unknown "$statusName"'),
        ),
        device: r.read('device', DeviceProfile.fromJson),
        essential: r.boolean('essential'),
        errors: [
          for (final (i, e) in r.list('errors').indexed)
            e is String ? e : throw FormatException('$context.errors[$i]: expected a string'),
        ],
        findings: r.readList('findings', Finding.fromJson),
        screenName: r.optionalString('screen_name'),
        image: r.optionalString('image'),
        pixels: r.optionalString('pixels'),
        semantics: r.optionalString('semantics'),
        tree: r.optionalString('tree'),
        hotspots: r.readOptionalList('hotspots', Hotspot.fromJson),
        after: r.readOptional('after', Hotspot.fromJson),
        below: r.readOptional('below', Below.fromJson),
      );
    } on ArgumentError catch (e) {
      throw FormatException('$context: ${e.message}');
    }
  }

  /// The frame's identity.
  final FrameKey key;

  /// The scenario it shows.
  final String scenario;

  /// The screen it was meant to show.
  final Uri uri;

  /// Where it actually was.
  final Landing landing;

  /// How the render ended.
  final FrameStatus status;

  /// The device it was rendered on, with the provenance of its numbers.
  final DeviceProfile device;

  /// Whether it is in the essential set (DESIGN D9).
  final bool essential;

  /// What went wrong, one message each. Empty unless [status] is [FrameStatus.error].
  final List<String> errors;

  /// What a reviewer should know.
  final List<Finding> findings;

  /// What the app calls the screen for its reviewers (`GalleyHost.screenNames` in galley), or
  /// null when it names none. Shown, never matched on: the frame's identity is [key], whose
  /// `screen` is the uri's id, so naming a screen, or renaming it, carries every mark on it
  /// forward. Rejected: putting the name in the key, which would retire every mark on a screen
  /// the day it is named. Null too in a round packed before 0.3.12, which did not record it.
  final String? screenName;

  /// The PNG, relative to the round directory. Null when nothing could be captured.
  final String? image;

  /// The tree JSON, relative to the round directory. Null when nothing could be recorded.
  final String? tree;

  /// The SHA-256, in lower-case hex, of the pixels [image] holds: of their width and height,
  /// then their RGBA bytes (`FramePixels.digest` in galley, which writes it). Null when nothing
  /// was captured, and in a round packed before 0.3.10, which did not record it.
  ///
  /// What says whether the frame changed between two rounds ([FrameChange]). Of the pixels,
  /// not of the PNG: an encoder may write the same pixels as other bytes, and every frame of a
  /// round packed by a newer Flutter would then read as changed. Rejected: the SHA-256 that a
  /// server's manifest keeps of each file, which is of the PNG, and which a galley on this
  /// machine (D12) does not have.
  final String? pixels;

  /// The SHA-256, in lower-case hex, of what a screen reader and a tap find on the frame: each
  /// node's words, flags, actions and rect (`semanticsDigest` in galley, which writes it, says
  /// what is in it and what is kept out). Null on an error frame, when semantics were off, when
  /// the frame's two renders read differently, and in a round packed before 0.5.34.
  ///
  /// What finds a change no pixel shows (DESIGN D37): a frame whose [pixels] are the same in
  /// two rounds and whose digest differs changed ([FrameChanged.unseen]). Rejected: comparing
  /// the [tree], whose source lines any edit above a widget moves.
  final String? semantics;

  /// Where a tap acts on the frame and what it did (DESIGN D21), or null when they were not
  /// recorded: the frame did not render, or the round was packed before 0.5.3. Empty is a
  /// frame recorded with nothing to tap, never one not recorded.
  final List<Hotspot>? hotspots;

  /// The tap whose change this frame shows (DESIGN D23), as the frame it was tapped on had it,
  /// or null for a frame as the app opens it. A lead whose [Lead.after] is this frame's
  /// [FrameKey.afterAxis], a [ChangesHere] or a [LeadsTo] to a screen only a tap opens (D26):
  /// the record refuses any other.
  final Hotspot? after;

  /// What is below the frame's view (DESIGN D25): how far its main scroll view goes on, and
  /// whether the next page down is a frame of the round. Null on an error frame, whose view is
  /// not its screen, and in a round packed before 0.5.17, which did not read it; 0, never
  /// null, when nothing is below.
  final Below? below;

  /// The frame [after] was tapped on, or null for a frame no tap made: in a chain of taps, the
  /// screen after the taps before it ([FrameKey.beforeTap]).
  FrameKey? get before => after == null ? null : key.beforeTap;

  /// The JSON form [FrameRecord.fromJson] reads.
  JsonMap toJson() => {
    'key': key.toString(),
    'scenario': scenario,
    'uri': uri.toString(),
    'landing': landing.toJson(),
    'status': status.name,
    'device': device.toJson(),
    'essential': essential,
    'errors': errors,
    'findings': [for (final f in findings) f.toJson()],
    if (screenName != null) 'screen_name': screenName,
    if (image != null) 'image': image,
    if (pixels != null) 'pixels': pixels,
    if (semantics != null) 'semantics': semantics,
    if (tree != null) 'tree': tree,
    if (hotspots case final h?) 'hotspots': [for (final s in h) s.toJson()],
    if (after case final a?) 'after': a.toJson(),
    if (below case final b?) 'below': b.toJson(),
  };
}
