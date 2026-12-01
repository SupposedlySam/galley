import 'json.dart';

/// What a frame's screen has below its view (DESIGN D25): how far its main scroll view goes on
/// past the fold, and whether the next page down was captured as a frame of its own.
///
/// Recorded on every frame that rendered, whether or not a page of it was captured, so a frame
/// whose content goes on says so (principle 1: an unknown is never nothing). A screen with no
/// main scroll view, or one at its end, is [Below] 0, never absent: absent is a round packed
/// before 0.5.17, which did not read it.
final class Below {
  /// [extent] logical pixels below the view, with the next page [captured] or not. Throws an
  /// [ArgumentError] for a negative [extent], and for a next page captured with nothing below,
  /// which no page could show.
  Below(this.extent, {this.captured = false}) {
    if (extent < 0 || extent.isNaN) {
      throw ArgumentError.value(extent, 'extent', 'must be 0 or more logical pixels');
    }
    if (captured && extent == 0) {
      throw ArgumentError('a next page captured with nothing below: no page could show it');
    }
  }

  /// Reads the form [toJson] writes. Both fields are required: a missing one is never
  /// defaulted.
  factory Below.fromJson(Object? json, String context) {
    final r = JsonReader(json, context);
    try {
      return Below(r.number('extent'), captured: r.boolean('captured'));
    } on ArgumentError catch (e) {
      throw FormatException('$context: ${e.message}');
    }
  }

  /// How many logical pixels the main scroll view goes on past the view: 0 at its end, or
  /// when the screen has none.
  final double extent;

  /// Whether the next page down is a frame of the round ([FrameKey.onPage]).
  final bool captured;

  /// Whether anything is below the view.
  bool get more => extent > 0;

  /// The JSON form [Below.fromJson] reads.
  JsonMap toJson() => {'extent': extent, 'captured': captured};

  @override
  bool operator ==(Object other) =>
      other is Below && other.extent == extent && other.captured == captured;

  @override
  int get hashCode => Object.hash(extent, captured);

  @override
  String toString() => '${extent.toStringAsFixed(0)} px below${captured ? ', captured' : ''}';
}
