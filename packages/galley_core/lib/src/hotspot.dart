import 'frame_key.dart';
import 'geometry.dart';
import 'json.dart';
import 'label.dart';

/// A place on a frame that a tap acts on, and what tapping it did (DESIGN D21).
///
/// Found in the app's semantics: every node that offers a tap. A button, an `InkWell`, a
/// `GestureDetector` with `onTap` and a `ListTile` all offer one, because Flutter gives each a
/// tap action for screen readers. Rejected: guessing from widget types, which would miss an
/// app's own tappable widgets and would list a disabled button, whose semantics offer no tap.
final class Hotspot {
  /// A hotspot at [rect] with identity [id], labelled [label], whose tap [leads] somewhere.
  /// Its [site] is the producer's, or, left out, [sourceSite] of [id]: what a Flutter id has
  /// always had. Throws an [ArgumentError] if [id] or [site] is empty.
  Hotspot({required this.id, required this.rect, required this.leads, this.label, String? site})
    : site = site ?? sourceSite(id) {
    if (id.isEmpty) throw ArgumentError.value(id, 'id', 'must not be empty');
    if (this.site.isEmpty) throw ArgumentError.value(site, 'site', 'must not be empty');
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
        // A round from before format 1 wrote no site, and is read with the one its id gives.
        site: r.optionalString('site'),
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

  /// What of [id] survives an edit, as the producer judges it for its rung: what a mark on the
  /// screen after this tap looks for when the id itself is gone (DESIGN D23). Not an identity:
  /// two hotspots can share a site, so a match on it alone is only ever a tap that could be the
  /// one.
  ///
  /// Written, not parsed out of the id (docs/proposals/open-round-format.md § 3.4): only the
  /// producer knows which part of its id moves. Rejected: a parse per rung in the core, which
  /// would make every producer's id a format the core must know.
  final String site;

  /// A `source` id without the line and column, which any edit above the widget moves: its
  /// file, its key and which of the widget's hotspots it is, such as `lib/home.dart#0`. The
  /// whole id when it names no line, as for a tap outside the app.
  static String sourceSite(String id) => switch (_located.firstMatch(id)) {
    final m? => '${m[1]}${m[2]}',
    null => id,
  };

  // Lazy on the file, so a key holding `:1:2` cannot be read as the line and column.
  static final _located = RegExp(r'^(.+?):\d+:\d+(.*#\d+)$');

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
    'site': site,
    if (label != null) 'label': label,
    'leads': leads.toJson(),
  };

  /// What it is and does, in words, on one line: how `galley tried` lists it.
  ///
  /// The parts are joined by a dash, and an unknown's reason is in brackets, not after colons:
  /// a reason is often worded with a colon of its own ("not followed: ..."), and colons
  /// joining the parts read as "Size: not known: not followed: ..." (observed on the first
  /// adopting app).
  ///
  /// By its label's first line ([shortLabel]): a card's label is every line in it.
  String get described => switch (label == null ? null : shortLabel(label!)) {
    final name? => '$name — $does',
    null => does,
  };

  /// What tapping it does, in words, without what it is: the canvas's tooltip shows the two
  /// on lines of their own.
  String get does => switch (leads) {
    LeadsTo(:final uri) => 'goes to $uri',
    ChangesHere(after: null) => 'changes this screen (Galley did not capture how)',
    ChangesHere() => 'changes this screen',
    StaysHere() => 'changes nothing Galley could see',
    GoesBack() => 'goes back to the screen before the tap',
    LeadUnknown(:final reason) => 'not known ($reason)',
  };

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
    final after = r.optionalString('after');
    if (after != null && to == null && same != 'changed') {
      throw FormatException(
        '$context: "after" is only for a lead with "to", or whose "same" is "changed"',
      );
    }
    return switch ((to, same, unknown)) {
      (final String uri, null, null) when after != null => _captured(
        () => LeadsTo.captured(Uri.parse(uri), after),
        context,
      ),
      (final String uri, null, null) => LeadsTo(Uri.parse(uri)),
      (null, 'changed', null) when after != null => _captured(
        () => ChangesHere.captured(after),
        context,
      ),
      (null, 'changed', null) => const ChangesHere(),
      (null, 'unchanged', null) => const StaysHere(),
      (null, 'before', null) => const GoesBack(),
      (null, null, final String why) => LeadUnknown(why),
      _ => throw FormatException(
        '$context: exactly one of "to", "same" ("changed", "unchanged" or "before") and '
        '"unknown" is required',
      ),
    };
  }

  static Lead _captured(Lead Function() lead, String context) {
    try {
      return lead();
    } on ArgumentError catch (e) {
      throw FormatException('$context.after: ${e.message}');
    }
  }

  /// The value of [FrameKey.afterAxis] on the frames that show the screen after the tap, or
  /// null when no frame of it was captured: a [ChangesHere] or a [LeadsTo] Galley captured
  /// (DESIGN D23, D26), never any other lead.
  ///
  /// On the lead, so what follows a tap into its captured frame (the packer, a record, the
  /// canvas) asks one question and does not switch on the kinds that can be captured.
  String? get after => null;

  /// [after], checked: what a key can hold ([FrameKey.isValidId]), or an [ArgumentError].
  static String _checked(String after) {
    if (!FrameKey.isValidId(after)) {
      throw ArgumentError.value(after, 'after', 'cannot be a frame key\'s value');
    }
    return after;
  }

  /// The JSON form [Lead.fromJson] reads.
  JsonMap toJson();
}

/// The router landed at [uri], another screen.
///
/// Usually not captured: the canvas moves to [uri]'s own frame, the screen as the app opens
/// it. A screen that only a tap can open, because the tap hands it what it shows in memory
/// ([GalleyHost.opensByTapOnly] in package:galley), is captured as the screen after the tap
/// (DESIGN D26), with [after] naming the frame, as a [ChangesHere] is.
final class LeadsTo extends Lead {
  /// Leads to [uri], whose screen after the tap was not captured.
  const LeadsTo(this.uri) : after = null;

  /// Leads to [uri], and the screen after the tap is the frame whose [FrameKey.afterAxis] is
  /// [after]. Throws an [ArgumentError] when [after] cannot be a key's value.
  LeadsTo.captured(this.uri, String after) : after = Lead._checked(after);

  /// Where the router said the app was after the tap.
  final Uri uri;

  @override
  final String? after;

  @override
  JsonMap toJson() => {'to': '$uri', 'after': ?after};

  @override
  String toString() => '$uri';
}

/// The router stayed where it was, and what was drawn changed: a dialog, a sheet, a menu, a
/// page pushed without a uri, or the screen's own state.
///
/// What it showed is a frame of its own when it was captured (DESIGN D23): the frame tapped,
/// with [FrameKey.afterAxis] set to [after]. Not captured in a round packed before 0.5.11, or
/// by a host that turned it off, and then [after] is null and the canvas says so.
final class ChangesHere extends Lead {
  /// Changes the screen in place, and what it showed was not captured.
  const ChangesHere() : after = null;

  /// Changes the screen in place, and what it showed is the frame whose [FrameKey.afterAxis]
  /// is [after]. Throws an [ArgumentError] when [after] cannot be a key's value
  /// ([FrameKey.isValidId]).
  ChangesHere.captured(String after) : after = Lead._checked(after);

  /// The value of [FrameKey.afterAxis] on the frames that show what it changed to, or null when
  /// that was not captured.
  ///
  /// The same on every frame of a screen, as the hotspot's id is: each frame's own capture is
  /// its key with this added, on its own device, text size, theme and language.
  @override
  final String? after;

  @override
  JsonMap toJson() => {'same': 'changed', 'after': ?after};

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

/// The router stayed where it was, and the screen went back to what it showed before the tap
/// that the hotspot's frame is the screen after (DESIGN D23): a sheet's Cancel, a menu's
/// close, a dialog's "Don't skip".
///
/// Only a hotspot of such a frame leads back: on a screen as the app opens it there is no tap
/// before to go back to. Found by comparing the pixels and the app's widgets with the screen
/// before that tap, as [StaysHere] compares them with the screen before its own.
///
/// Rejected: recording it as a [ChangesHere], whose frame is not captured. It is a dead end
/// in the preview, where the reviewer knows the screen it shows (observed on the first
/// adopting app: "Don't skip" on a "Skip this week" dialog said Galley did not know).
final class GoesBack extends Lead {
  /// Goes back to the screen before the tap.
  const GoesBack();

  @override
  JsonMap toJson() => {'same': 'before'};

  @override
  String toString() => 'back to before the tap';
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
