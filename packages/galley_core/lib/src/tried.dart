import 'frame_key.dart';
import 'frame_tree.dart';
import 'hotspot.dart';
import 'json.dart';

/// A place a reviewer tapped in the preview that Galley had nowhere to go from (DESIGN D22): a
/// hotspot whose screen the round did not render, or whose tap changed the screen in place, or
/// did nothing, or is not known; or a click on no hotspot at all.
///
/// Kept so the owner learns where reviewers expected the app to go, which is the round's own
/// list of what to render or capture next. One place is kept once per reviewer and round
/// however often it is tapped ([samePlace], [withTried]).
final class Tried {
  /// [by] tried [place] on [frame] of round [round]. Throws an [ArgumentError] for a round
  /// below 1, a blank [by], or a [frame] with no screen.
  Tried({required this.round, required this.frame, required this.place, required String by})
    : by = by.trim() {
    if (round < 1) throw ArgumentError.value(round, 'round', 'is not a round');
    if (this.by.isEmpty) throw ArgumentError.value(by, 'by', 'must say who tried it');
    if (frame[FrameKey.screenAxis] == null) {
      throw ArgumentError.value('$frame', 'frame', 'has no ${FrameKey.screenAxis}');
    }
  }

  /// Reads the form [toJson] writes.
  factory Tried.fromJson(Object? json, String context) {
    final r = JsonReader(json, context);
    final FrameKey frame;
    try {
      frame = FrameKey.parse(r.string('frame'));
    } on FormatException catch (e) {
      throw FormatException('$context.frame: ${e.message}');
    }
    try {
      return Tried(
        round: r.integer('round'),
        frame: frame,
        place: TriedPlace.fromJson(json, context),
        by: r.string('by'),
      );
    } on ArgumentError catch (e) {
      throw FormatException('$context.${e.name}: ${e.message}');
    }
  }

  /// The round it was tried in.
  final int round;

  /// The frame it was first tried on. Any frame of [screen] would say the same place.
  final FrameKey frame;

  /// What was tapped.
  final TriedPlace place;

  /// Who tried it: a reviewer's name, or on a server, the member's alias.
  final String by;

  /// The screen [frame] is of.
  String get screen => frame[FrameKey.screenAxis]!;

  /// Whether [other] is this place: the same [round], [screen], place and reviewer.
  ///
  /// The screen, not the frame: a place's id is the same on every device, text size and state
  /// of its screen (DESIGN D21), and a reviewer who switches device and taps the same button
  /// tried one place, not two.
  bool samePlace(Tried other) =>
      other.round == round &&
      other.screen == screen &&
      other.place.id == place.id &&
      other.by == by;

  /// `{"round", "frame", "by"}` and the place's own fields ([TriedPlace.toJson]).
  JsonMap toJson() => {'round': round, 'frame': '$frame', 'by': by, ...place.toJson()};

  @override
  String toString() => '$by tried ${place.id} on $frame of round $round';
}

/// [kept] with [next] after it, or [kept] itself when it has [next]'s place already
/// ([Tried.samePlace]): what every galley keeps.
List<Tried> withTried(List<Tried> kept, Tried next) =>
    kept.any(next.samePlace) ? kept : [...kept, next];

/// What a reviewer tapped: a [TriedHotspot] or a [TriedWidget].
///
/// Sealed, so a click on no hotspot is never stored as a hotspot with no lead: "Galley found a
/// tap here and could not follow it" and "Galley found no tap here" are different findings
/// for the owner (DESIGN: an unknown is never nothing).
sealed class TriedPlace {
  const TriedPlace();

  /// Reads the place from [json], a [Tried]'s fields: exactly one of `hotspot` and `widget`.
  factory TriedPlace.fromJson(Object? json, String context) {
    final r = JsonReader(json, context);
    final map = json! as JsonMap;
    return switch ((map.containsKey('hotspot'), map.containsKey('widget'))) {
      (true, false) => TriedHotspot(r.read('hotspot', Hotspot.fromJson)),
      (false, true) => TriedWidget(r.string('widget'), type: r.optionalString('type')),
      _ => throw FormatException('$context: exactly one of "hotspot" and "widget" is required'),
    };
  }

  /// Which place on its screen this is: the same on every frame of the screen, and never the
  /// same for a hotspot and a widget.
  String get id;

  /// Its fields in a [Tried]'s JSON.
  JsonMap toJson();
}

/// A hotspot whose tap the preview could not follow, with what the round found it does.
final class TriedHotspot extends TriedPlace {
  /// [hotspot], tried.
  const TriedHotspot(this.hotspot);

  /// The hotspot as the frame had it: its id, label and lead.
  final Hotspot hotspot;

  @override
  String get id => 'hotspot ${hotspot.id}';

  @override
  JsonMap toJson() => {'hotspot': hotspot.toJson()};
}

/// A click on no hotspot, on the app [widget] under it.
final class TriedWidget extends TriedPlace {
  /// A click on [widget], a widget of type [type].
  const TriedWidget(this.widget, {this.type});

  /// The click at ([x], [y]) in the frame's logical pixels: the deepest widget there that the
  /// app constructs, named as a hotspot's widget is (`lib/home.dart:40:12` and its key).
  ///
  /// A widget the recorder kept with no location (a `RichText` a `Text` builds) names the
  /// nearest one around it that has one, as a hotspot names its widget from the semantics
  /// node's owner up. Under none: `outside the app`, as for a hotspot. On a frame whose
  /// widgets were not read: [notRead].
  factory TriedWidget.at(FrameTree? tree, double x, double y) {
    if (tree == null) return const TriedWidget(notRead);
    final under = tree.allAt(x, y);
    for (final node in under) {
      if (node.location case final at?) {
        return TriedWidget('$at${node.key ?? ''}', type: node.type);
      }
    }
    return TriedWidget('outside the app', type: under.firstOrNull?.type);
  }

  /// Where a click on a frame whose widgets were not read was: not known.
  static const notRead = 'not known: the frame\'s widgets were not read';

  /// The widget, as `file:line:column` and its key, `outside the app`, or [notRead].
  final String widget;

  /// The type of the widget clicked on, when it is known.
  final String? type;

  @override
  String get id => 'widget $widget';

  @override
  JsonMap toJson() => {'widget': widget, 'type': ?type};
}
