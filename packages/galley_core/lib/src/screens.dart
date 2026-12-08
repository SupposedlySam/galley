import 'frame_key.dart';
import 'json.dart';
import 'plan.dart';
import 'provenance.dart';

/// A scenario and the screens it is shown on: the subjects of a round, before any axis.
///
/// This is the one derivation of subjects from screens, for every producer. The Flutter producer
/// builds it from a host's scenarios, and a producer that is not Dart sends it to `galley plan`
/// (open round format § 3.1). Two copies would drift, and a drifted screen id moves every mark
/// on that screen off its frame (DESIGN D5).
final class ScreenScenario {
  /// A scenario named [name], shown on [screens].
  ///
  /// [name] becomes the `scenario` value of every frame key, so it must be a [FrameKey] id. Throws
  /// an [ArgumentError] if it is not, or if [screens] is empty.
  ScreenScenario(this.name, {required List<Uri> screens}) : screens = List.unmodifiable(screens) {
    if (!FrameKey.isValidId(name)) {
      throw ArgumentError.value(name, 'name', 'must be letters, digits, "_", "-" or "."');
    }
    if (screens.isEmpty) {
      throw ArgumentError.value(screens, 'screens', 'scenario "$name" shows no screen');
    }
  }

  /// The scenario's id.
  final String name;

  /// Where it is reviewed, one uri per screen.
  final List<Uri> screens;

  @override
  String toString() => name;
}

/// A frame of a round of screens: the plan's frame plus the scenario and uri it shows.
final class ScreenFrame {
  /// A planned frame of [scenario] on [uri].
  const ScreenFrame(this.planned, {required this.scenario, required this.uri});

  /// The planner's frame.
  final PlannedFrame planned;

  /// The scenario it shows.
  final ScreenScenario scenario;

  /// The screen it shows. The key holds only [screenId] of it, which is not reversible.
  final Uri uri;

  /// Its key.
  FrameKey get key => planned.key;

  /// Whether it is in the essential set ([FramePlanner]).
  bool get essential => planned.essential;
}

/// Axis ids a producer may not declare: the subject's own, and those a producer adds while
/// rendering (`after` by following a tap, D23; `scroll` by paging, D25). A declared `after` axis
/// would be indistinguishable from a followed tap. `variant` is declared through its own field.
const reservedAxisIds = {
  'scenario',
  FrameKey.screenAxis,
  FrameKey.afterAxis,
  FrameKey.scrollAxis,
  'variant',
};

/// The frames of a round: [scenarios] × their screens as subjects, planned across [axes] and,
/// when there are any, the `variant` axis of [variants] (DESIGN D9).
///
/// Throws an [ArgumentError] if an axis id is reserved ([reservedAxisIds]), two uris spell one
/// screen id, one scenario name is shown twice on a screen, or the planner refuses the input.
/// Two scenarios of one name on different screens are planned: their frames' keys differ by
/// screen, and each frame keeps its own scenario, as `galley` always has.
List<ScreenFrame> planScreens({
  required List<ScreenScenario> scenarios,
  required List<FrameAxis> axes,
  List<String> variants = const [],
}) {
  for (final axis in axes) {
    if (reservedAxisIds.contains(axis.id)) {
      throw ArgumentError.value(axis.id, 'axes', 'is reserved: a producer may not declare it');
    }
  }
  final bySubject = <FrameKey, (ScreenScenario, Uri)>{};
  final idsSeen = <String, Uri>{};
  final subjects = <Map<String, String>>[];
  for (final scenario in scenarios) {
    for (final uri in scenario.screens) {
      final screen = screenId(uri);
      // Two uris can spell one id ("/a/b" and "/a.b"). Say which two, here, instead of letting
      // the planner refuse a "repeated subject" that names neither.
      final clash = idsSeen[screen];
      if (clash != null && clash != uri) {
        throw ArgumentError('screens $clash and $uri both have the frame id "$screen"');
      }
      idsSeen[screen] = uri;
      final subject = {'scenario': scenario.name, FrameKey.screenAxis: screen};
      subjects.add(subject);
      bySubject[FrameKey(subject)] = (scenario, uri);
    }
  }
  final all = [...axes, if (variants.isNotEmpty) FrameAxis('variant', variants)];
  return [
    for (final planned in const FramePlanner().plan(subjects: subjects, axes: all))
      () {
        final key = planned.key;
        final (scenario, uri) =
            bySubject[FrameKey({
              'scenario': key['scenario']!,
              FrameKey.screenAxis: key[FrameKey.screenAxis]!,
            })]!;
        return ScreenFrame(planned, scenario: scenario, uri: uri);
      }(),
  ];
}

/// The `screen` id of [uri]: its path segments joined by `.`, then its query, sorted, as
/// `.name-value`. Any character a [FrameKey] id cannot hold becomes `_`.
///
/// `/` is `root`. For example `/orders/new` is `orders.new`, and `/feed?tab=saved` is
/// `feed.tab-saved`.
///
/// Readable, not reversible: the frame record keeps the uri itself. A collision between two uris
/// is refused by [planScreens], so it can never merge two screens into one frame.
String screenId(Uri uri) {
  final parts = [
    ...uri.pathSegments.where((s) => s.isNotEmpty),
    for (final e in (uri.queryParameters.entries.toList()..sort((a, b) => a.key.compareTo(b.key))))
      '${e.key}-${e.value}',
  ];
  if (parts.isEmpty) return 'root';
  return parts.join('.').replaceAll(_notAnId, '_');
}

final _notAnId = RegExp(r'[^A-Za-z0-9_.\-]');

/// What a producer asks `galley plan --axes <file>` to plan, read from that file.
///
/// ```json
/// {
///   "format": "1.0",
///   "scenarios": [{"name": "signed-in", "screens": ["/", "/orders/new"]}],
///   "axes": [{"id": "device", "values": ["desktop-1440", "phone-390"]}],
///   "variants": ["compact"]
/// }
/// ```
///
/// Axes are crossed in the order given, and the first value of each is its reference. A field
/// this Galley does not read is refused, not kept: unlike a round, the file is written for this
/// one call by a producer that has just checked the version (§ 3.1), so an unread field is a
/// typo, and a typo read as "no variants" would plan a round that silently leaves them out.
final class PlanRequest {
  /// A request.
  PlanRequest({required this.scenarios, required this.axes, this.variants = const []});

  /// Reads the file's JSON. Throws a [FormatException] naming the field that is wrong.
  factory PlanRequest.fromJson(Object? json, String context) {
    final r = JsonReader(json, context);
    final map = json! as JsonMap;
    final unread = map.keys.toSet().difference(_fields);
    if (unread.isNotEmpty) {
      throw FormatException('$context: ${unread.join(', ')} is not read by this Galley');
    }
    final format = RoundFormat.parse(r.string('format'), '$context.format');
    if (!RoundFormat.readable.contains(format.major)) {
      throw FormatException(
        '$context: format $format, and this Galley reads format '
        '${RoundFormat.readable.join(', ')}: upgrade Galley to read it',
      );
    }
    T wrap<T>(String at, T Function() build) {
      try {
        return build();
      } on ArgumentError catch (e) {
        throw FormatException('$at: ${e.message}');
      }
    }

    return PlanRequest(
      scenarios: r.readList('scenarios', (j, c) {
        final s = JsonReader(j, c);
        final screens = s.readList('screens', (u, uc) {
          if (u is! String || !u.startsWith('/')) {
            throw FormatException('$uc: expected a path starting with "/", got $u');
          }
          return Uri.parse(u);
        });
        return wrap(c, () => ScreenScenario(s.string('name'), screens: screens));
      }),
      axes: r.readList('axes', (j, c) {
        final a = JsonReader(j, c);
        final values = a.readList('values', (v, vc) {
          if (v is! String) throw FormatException('$vc: expected a string');
          return v;
        });
        return wrap(c, () => FrameAxis(a.string('id'), values));
      }),
      variants:
          r.readOptionalList('variants', (v, c) {
            if (v is! String) throw FormatException('$c: expected a string');
            return v;
          }) ??
          const [],
    );
  }

  static const _fields = {'format', 'scenarios', 'axes', 'variants'};

  /// The scenarios and their screens.
  final List<ScreenScenario> scenarios;

  /// The axes, crossed in this order.
  final List<FrameAxis> axes;

  /// The variant axis's values, or none.
  final List<String> variants;

  /// The frames to render. Throws an [ArgumentError] as [planScreens] does.
  List<ScreenFrame> plan() => planScreens(scenarios: scenarios, axes: axes, variants: variants);

  /// The answer `galley plan` prints: every frame's key, its values, scenario, uri and whether
  /// it is essential, in plan order.
  static JsonMap answer(List<ScreenFrame> frames) => {
    'format': '${RoundFormat.current}',
    'frames': [
      for (final f in frames)
        {
          'key': '${f.key}',
          'values': f.key.values,
          'scenario': f.scenario.name,
          'uri': '${f.uri}',
          'essential': f.essential,
        },
    ],
  };
}
