import 'geometry.dart';
import 'json.dart';

/// A place on a frame that a tap acts on, and what tapping it did (DESIGN D21).
///
/// Found in the app's semantics: every node that offers a tap. A button, an `InkWell`, a
/// `GestureDetector` with `onTap` and a `ListTile` all offer one, because Flutter gives each a
/// tap action for screen readers. Rejected: guessing from widget types, which would miss an
/// app's own tappable widgets and would list a disabled button, whose semantics offer no tap.
final class Hotspot {
  /// A hotspot at [rect] with identity [id], labelled [label], whose tap [leads] somewhere.
  Hotspot({required this.id, required this.rect, required this.leads, this.label}) {
    if (id.isEmpty) throw ArgumentError.value(id, 'id', 'must not be empty');
  }

  /// Reads the form [toJson] writes.
  factory Hotspot.fromJson(Object? json, String context) {
    final r = JsonReader(json, context);
    try {
      return Hotspot(
        id: r.string('id'),
        rect: r.read('rect', LogicalRect.fromJson),
        label: r.optionalString('label'),
        leads: r.read('leads', Lead.fromJson),
      );
    } on ArgumentError catch (e) {
      throw FormatException('$context.${e.name}: ${e.message}');
    }
  }

  /// What it is across the frames of one screen: the app widget it is in, by where that
  /// widget is constructed and its key, then which of the hotspots in that widget it is, in
  /// the order the semantics list them, such as `lib/home.dart:40:12#0`.
  ///
  /// The same on every device, text scale and locale, where a rect and a label are not. So a
  /// tap explored on one frame of a screen answers for its other frames (DESIGN D21).
  final String id;

  /// Where it is, in the frame's logical pixels, cut to the frame.
  final LogicalRect rect;

  /// What a screen reader says for it, or null when it says nothing.
  final String? label;

  /// What tapping it did.
  final Lead leads;

  /// The JSON form [Hotspot.fromJson] reads.
  JsonMap toJson() => {
    'id': id,
    'rect': rect.toJson(),
    if (label != null) 'label': label,
    'leads': leads.toJson(),
  };

  /// What it is and does, in words: the canvas's tooltip on it, and how `galley tried` lists
  /// it.
  String get described {
    final does = switch (leads) {
      LeadsTo(:final uri) => 'goes to $uri',
      ChangesHere() => 'changes this screen (Galley did not capture how)',
      StaysHere() => 'changes nothing Galley could see',
      LeadUnknown(:final reason) => 'not known: $reason',
    };
    return label == null ? does : '$label: $does';
  }

  @override
  String toString() => '$id → $leads';
}

/// What tapping a hotspot did, found by tapping it in a fresh mount of its frame.
///
/// Sealed, never a nullable uri: "the app went nowhere" and "Galley did not find out" must not
/// be stored in one shape (DESIGN: an unknown is never nothing).
sealed class Lead {
  const Lead();

  /// Reads the form [toJson] writes.
  factory Lead.fromJson(Object? json, String context) {
    final r = JsonReader(json, context);
    final to = r.optionalString('to');
    final unknown = r.optionalString('unknown');
    final same = r.optionalString('same');
    return switch ((to, same, unknown)) {
      (final String uri, null, null) => LeadsTo(Uri.parse(uri)),
      (null, 'changed', null) => const ChangesHere(),
      (null, 'unchanged', null) => const StaysHere(),
      (null, null, final String why) => LeadUnknown(why),
      _ => throw FormatException(
        '$context: exactly one of "to", "same" ("changed" or "unchanged") and "unknown" is '
        'required',
      ),
    };
  }

  /// The JSON form [Lead.fromJson] reads.
  JsonMap toJson();
}

/// The router landed at [uri], another screen.
final class LeadsTo extends Lead {
  /// Leads to [uri].
  const LeadsTo(this.uri);

  /// Where the router said the app was after the tap.
  final Uri uri;

  @override
  JsonMap toJson() => {'to': '$uri'};

  @override
  String toString() => '$uri';
}

/// The router stayed where it was, and what was drawn changed: a dialog, a sheet, a menu, a
/// page pushed without a uri, or the screen's own state. What it showed is not captured.
final class ChangesHere extends Lead {
  /// Changes the screen in place.
  const ChangesHere();

  @override
  JsonMap toJson() => {'same': 'changed'};

  @override
  String toString() => 'changes this screen';
}

/// The router stayed where it was, and nothing drawn changed once the app settled.
final class StaysHere extends Lead {
  /// Does nothing a frame shows.
  const StaysHere();

  @override
  JsonMap toJson() => {'same': 'unchanged'};

  @override
  String toString() => 'nothing visible';
}

/// Galley did not find out, for [reason]: the tap threw, the app has no router to read, or
/// the frame had more hotspots than a round explores.
final class LeadUnknown extends Lead {
  /// Unknown, for [reason].
  const LeadUnknown(this.reason);

  /// Why.
  final String reason;

  @override
  JsonMap toJson() => {'unknown': reason};

  @override
  String toString() => 'unknown ($reason)';
}
