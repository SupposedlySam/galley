/// The most of a label [shortLabel] keeps.
const labelLength = 60;

/// [label] as a person names a widget by it: its first line with words on it, cut at
/// [labelLength] characters with "…", or null when no line has any.
///
/// A widget that merges its children's semantics, as a section or a card does, has every line
/// in it for a label: a thread named one in fifteen lines, a preview's title ran to two, and
/// `galley tried` broke a listing across lines (each observed on the first adopting app). The
/// whole label is still the anchor's and the hotspot's, and re-anchoring matches it (DESIGN
/// D6); only the words shown are cut.
String? shortLabel(String label) {
  final line = label.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).firstOrNull;
  if (line == null) return null;
  return line.length <= labelLength ? line : '${line.substring(0, labelLength).trimRight()}…';
}
