import 'package:galley_zonai/src/ids.dart';
import 'package:galley_zonai/src/schemas/galleys.dart';
import 'package:galley_zonai/src/schemas/rounds.dart';
import 'package:galley_zonai/src/schemas/users.dart';
import 'package:zonai_schema/zonai_schema.dart';

/// A reviewer's verdict on a round: approved, or changes asked (galley_core's `RoundVerdict`,
/// docs/DESIGN.md D34). Never changed.
///
/// A reviewer who changes their mind gives another, and their newest on the round is the one
/// that counts. Rejected: one row per reviewer and round, changed in place, which would lose
/// that a round was approved and then not.
final class VerdictRow {
  const VerdictRow({
    required this.id,
    required this.round,
    required this.galley,
    required this.verdict,
    required this.note,
    required this.author,
    required this.created,
  });

  final VerdictsId id;
  final RoundsId round;

  /// The round's galley, kept here so who may read it is one comparison.
  final GalleysId galley;

  /// galley_core's `VerdictKind.json`: `approved` or `changes_asked`.
  final String verdict;

  /// What the reviewer added, or "" for nothing, as an event's note is.
  final String note;
  final UsersId author;

  /// When it was given: the verdict's time (D13).
  final DateTime created;
}

final class VerdictTable extends Table<VerdictRow> {
  VerdictTable(super.$)
    : id = $.id('id', (s) => s.id, fromString: VerdictsId.new, generate: VerdictsId.generate),
      round = $
          .id(
            'round',
            (s) => s.round,
            fromString: RoundsId.new,
            generate: RoundsId.generate,
            isPrimaryKey: false,
          )
          .references(() => rounds.id),
      galley = $
          .id(
            'galley',
            (s) => s.galley,
            fromString: GalleysId.new,
            generate: GalleysId.generate,
            isPrimaryKey: false,
          )
          .references(() => galleys.id),
      verdict = $.text('verdict', (s) => s.verdict),
      note = $.text('note', (s) => s.note),
      author = $
          .id(
            'author',
            (s) => s.author,
            fromString: UsersId.new,
            generate: UsersId.generate,
            isPrimaryKey: false,
          )
          .references(() => users.id),
      created = $.createdAt('created', (s) => s.created);

  @override
  VerdictRow fromRow(RowReader read) => VerdictRow(
    id: read(id),
    round: read(round),
    galley: read(galley),
    verdict: read(verdict),
    note: read(note),
    author: read(author),
    created: read(created),
  );

  @override
  final IdColumn<VerdictsId> id;
  final IdColumn<RoundsId> round;
  final IdColumn<GalleysId> galley;
  final TextColumn verdict;
  final TextColumn note;
  final IdColumn<UsersId> author;
  final DateTimeColumn created;
}

/// `verdicts_galley` serves listing a galley's verdicts.
final verdicts = table('verdicts', VerdictTable.new, (t) {
  index('verdicts_galley').on(t.galley);
});
