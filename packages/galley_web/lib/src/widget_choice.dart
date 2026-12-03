import 'package:galley_core/galley_core.dart';

/// One choice a reviewer is offered under a click: every widget at the point that fills the
/// same box, which on screen is one thing.
///
/// Observed on the first adopter's search field: `TextField`, `Column`, `Semantics` and
/// `MergeSemantics` at one point, all 320 × 89 with one label. Four rows that look alike are one
/// choice to a designer, who cannot tell which to pick and gains nothing by picking. Rejected:
/// dropping the framework's wrappers by name (`Semantics`, `Padding`, …), which would make a
/// list of names to keep current and still leave an app's own wrappers in.
///
/// Pure, so the composer draws it and a test reads it.
final class WidgetChoice {
  WidgetChoice._(this.nodes);

  /// [candidates], deepest first as [FrameTree.allAt] gives them, as choices: those with the
  /// same box made one, in the order their deepest comes.
  static List<WidgetChoice> of(List<WidgetNode> candidates) {
    final byRect = <LogicalRect, List<WidgetNode>>{};
    for (final n in candidates) {
      (byRect[n.rect] ??= []).add(n);
    }
    return [for (final nodes in byRect.values) WidgetChoice._(List.unmodifiable(nodes))];
  }

  /// The widgets it stands for, deepest first.
  final List<WidgetNode> nodes;

  /// The widget a mark on it is pinned to: the deepest, the most particular thing in the box,
  /// as a click on one widget alone was before. Its anchor, not its siblings', is what the
  /// next round looks for (DESIGN D6).
  WidgetNode get node => nodes.first;

  /// What a designer sees of it, as [describe] names it from the first label, key and kind of
  /// thing in the box, such as `"Search notes" · text field`.
  String get title => describe(
    label: nodes.map((n) => n.semanticsLabel).nonNulls.firstOrNull,
    key: nodes.map((n) => humanKey(n.key)).nonNulls.firstOrNull,
    kind: nodes.map((n) => kindOf(n.type)).nonNulls.firstOrNull,
    size: node.rect,
  );

  /// Its widgets' types, then its size: `TextField · Column · Semantics · 320 × 89`. For the
  /// app's developer, in a tooltip: a designer is shown the [title] (DESIGN D20).
  String get detail => [...nodes.map((n) => n.type), _size(node.rect)].join(' · ');

  /// What a designer calls a widget: its [label], quoted, or else its [key] in words, then the
  /// [kind] of thing it is. With none of those, the area it covers, `area 320 × 89`.
  ///
  /// Never the widget's type: `Padding` or `_HeroCard` is the app's structure, not what is on
  /// the screen. Observed: the composer offered `FilledButton · App` to designers, who asked
  /// what to pick. Rejected: the type as the last resort, which is that.
  ///
  /// A label is shown by its first line, cut ([shortLabel]): a section's or a card's label is
  /// every line in it.
  static String describe({String? label, String? key, String? kind, LogicalRect? size}) {
    final short = label == null ? null : shortLabel(label);
    final named = short != null ? '"$short"' : key;
    if (named == null && kind == null) return size == null ? 'an area' : 'area ${_size(size)}';
    return [?named, ?kind].join(' · ');
  }

  /// What [anchor] was pinned to, in [describe]'s words.
  static String describeAnchor(Anchor anchor) => describe(
    label: anchor.semanticsLabel,
    key: humanKey(anchor.key),
    kind: kindOf(anchor.type),
    size: anchor.rect,
  );

  /// A widget's key in words, or null when it says nothing a designer can read.
  ///
  /// The capture keeps a `ValueKey`'s `toString()` (`Capture.stableKey`): `[<'add_note'>]` for a
  /// string, `[<3>]` for a number. A string is the app's name for the widget, so it is shown as
  /// words, `add note`. A number is a position in a list, which names nothing.
  static String? humanKey(String? key) {
    if (key == null) return null;
    final quoted = RegExp(r"^\[<'(.*)'>\]$").firstMatch(key);
    final inner = quoted?.group(1) ?? (key.startsWith('[<') ? null : key);
    if (inner == null || inner.trim().isEmpty || num.tryParse(inner) != null) return null;
    return inner
        .replaceAllMapped(RegExp('([a-z0-9])([A-Z])'), (m) => '${m[1]} ${m[2]}')
        .replaceAll(RegExp(r'[_\-.]+'), ' ')
        .trim()
        .toLowerCase();
  }

  /// What a designer calls a widget of [type], or null when it is not one of these. Matched on
  /// the type's name, so an app's own `SearchField` or `PrimaryButton` is a field or a button.
  static String? kindOf(String type) {
    final t = type.toLowerCase();
    for (final (word, kind) in _kinds) {
      if (t.endsWith(word)) return kind;
    }
    return null;
  }

  // Longer words first: `IconButton` is a button, not an icon.
  static const _kinds = [
    ('textfield', 'text field'),
    ('textformfield', 'text field'),
    ('searchbar', 'search field'),
    ('field', 'field'),
    ('button', 'button'),
    ('checkbox', 'checkbox'),
    ('switch', 'switch'),
    ('slider', 'slider'),
    ('chip', 'chip'),
    ('listtile', 'list row'),
    ('appbar', 'top bar'),
    ('navigationbar', 'navigation bar'),
    ('tabbar', 'tabs'),
    ('card', 'card'),
    ('dialog', 'dialog'),
    ('image', 'image'),
    ('icon', 'icon'),
    ('richtext', 'text'),
    ('text', 'text'),
  ];

  static String _size(LogicalRect r) => '${_px(r.width)} × ${_px(r.height)}';

  static String _px(double v) => v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);
}
