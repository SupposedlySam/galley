import 'package:galley_core/galley_core.dart';
import 'package:material_ui/material_ui.dart';

/// The colour a mark's [status] is drawn in, on the board and in the panel alike, so a pin and
/// its row in the list read as one thing.
///
/// Red waits on the app (open, reopened), amber waits on the reviewer (answered), green and
/// grey are done. Rejected: one colour per status with no grouping, which makes a reviewer
/// learn five colours to answer the one question they have: is this waiting on me?
Color statusColor(MarkStatus status) => switch (status) {
  MarkStatus.open || MarkStatus.reopened => const Color(0xFFE5484D),
  MarkStatus.answered => const Color(0xFFE09A12),
  MarkStatus.verified => const Color(0xFF30A46C),
  MarkStatus.withdrawn => const Color(0xFF8B8D98),
};

/// What a designer calls [status] (DESIGN D20): the words of the tools they review in. The
/// event behind "Resolved" is still `Verified`; only how it reads changed.
String statusLabel(MarkStatus status) => switch (status) {
  MarkStatus.open => 'Open',
  MarkStatus.answered => 'Answered',
  MarkStatus.reopened => 'Reopened',
  MarkStatus.verified => 'Resolved',
  MarkStatus.withdrawn => 'Withdrawn',
};

/// The letter a person is shown by, on a pin and beside what they said: the first of their
/// name, or `?` for a name with none, so a pin is never blank.
String initialOf(String name) {
  final t = name.trim();
  return t.isEmpty ? '?' : t.characters.first.toUpperCase();
}

/// A colour of a person's own, the same on every page: the same name always gives the same
/// colour, so three reviewers' comments are told apart at a glance.
Color personColor(String name) {
  const palette = [
    Color(0xFF0D99FF),
    Color(0xFF9747FF),
    Color(0xFF14AE5C),
    Color(0xFFF24822),
    Color(0xFFFFA629),
    Color(0xFF0FA958),
    Color(0xFFE93D82),
    Color(0xFF6B7280),
  ];
  // A fixed hash, not `String.hashCode`, which the platform may vary.
  var h = 0;
  for (final c in name.trim().toLowerCase().codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return palette[h % palette.length];
}

/// A person's initial in a circle of their colour.
class Avatar extends StatelessWidget {
  /// [name]'s avatar, [size] across.
  const Avatar(this.name, {super.key, this.size = 24});

  /// Whose.
  final String name;

  /// Its diameter.
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(color: personColor(name), shape: BoxShape.circle),
    child: Text(
      initialOf(name),
      style: TextStyle(color: Colors.white, fontSize: size * 0.5, fontWeight: FontWeight.w600),
    ),
  );
}

/// A comment's status as a small chip, in its colour.
class StatusChip extends StatelessWidget {
  /// The chip of [status].
  const StatusChip(this.status, {super.key});

  /// Which.
  final MarkStatus status;

  @override
  Widget build(BuildContext context) {
    final color = statusColor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        statusLabel(status),
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }
}

/// A comment pinned to a frame: its author's initial in its status's colour, one size on
/// screen at any zoom, ringed when selected.
///
/// The author's initial, as Figma's pins show their author's face: with three reviewers on one
/// round, who said it is the first thing asked of a pin. The status stays its colour.
class Pin extends StatelessWidget {
  /// A pin for [mark], at the board's [scale].
  const Pin({
    super.key,
    required this.mark,
    required this.scale,
    required this.selected,
    required this.onTap,
  });

  /// The mark.
  final Mark mark;

  /// The board's zoom, divided out so the pin is [size] screen pixels across.
  final double scale;

  /// Whether its thread is open.
  final bool selected;

  /// Opens its thread.
  final VoidCallback onTap;

  /// Its diameter on screen.
  static const size = 24.0;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: '${statusLabel(mark.status)} · ${mark.by}: ${mark.note}',
    child: GestureDetector(
      onTap: onTap,
      child: PinDot(
        letter: initialOf(mark.by),
        color: statusColor(mark.status),
        scale: scale,
        selected: selected,
      ),
    ),
  );
}

/// The dot a [Pin] draws, and the one a comment being written is placed with.
class PinDot extends StatelessWidget {
  /// A dot with [letter] on [color], at the board's [scale].
  const PinDot({
    super.key,
    required this.letter,
    required this.color,
    required this.scale,
    this.selected = false,
  });

  /// What it says.
  final String letter;

  /// Its fill.
  final Color color;

  /// The board's zoom, divided out.
  final double scale;

  /// Whether it is ringed.
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final d = Pin.size / scale;
    return Container(
      width: d,
      height: d,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? const Color(0xFF0D99FF) : Colors.white,
          width: (selected ? 3 : 2) / scale,
        ),
        boxShadow: [BoxShadow(blurRadius: 4 / scale, color: Colors.black38)],
      ),
      child: Text(
        letter,
        style: TextStyle(color: Colors.white, fontSize: 11 / scale, fontWeight: FontWeight.w700),
      ),
    );
  }
}
