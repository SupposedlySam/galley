import 'package:galley_zonai/src/ids.dart';
import 'package:galley_zonai/src/schemas/galleys.dart';
import 'package:galley_zonai/src/schemas/rounds.dart';
import 'package:zonai_schema/zonai_schema.dart';

/// That a round is finished: every file it lists is stored, and [placements] says where every
/// mark of the galley's earlier rounds lands in it. Its reviewers see a round once it has one.
///
/// A row of its own, not a `finished` flag on the round: a round is then written once and
/// never changed, a round has at most one (the unique index), and the moment it was finished
/// is this row's [created].
final class Finish {
  const Finish({
    required this.id,
    required this.round,
    required this.galley,
    required this.placements,
    required this.created,
  });

  final FinishesId id;
  final RoundsId round;

  /// The round's galley, kept here so who may read it is one comparison.
  final GalleysId galley;

  /// The form galley_core's `Placements.toJson` writes.
  final Map<String, dynamic> placements;
  final DateTime created;
}

final class FinishTable extends Table<Finish> {
  FinishTable(super.$)
    : id = $.id('id', (s) => s.id, fromString: FinishesId.new, generate: FinishesId.generate),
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
      placements = $.map('placements', (s) => s.placements),
      created = $.createdAt('created', (s) => s.created);

  @override
  Finish fromRow(RowReader read) => Finish(
    id: read(id),
    round: read(round),
    galley: read(galley),
    placements: read(placements),
    created: read(created),
  );

  @override
  final IdColumn<FinishesId> id;
  final IdColumn<RoundsId> round;
  final IdColumn<GalleysId> galley;
  final ColumnType<Map<String, dynamic>> placements;
  final DateTimeColumn created;
}

final finishes = table('finishes', FinishTable.new, (t) {
  uniqueIndex('finishes_round').on(t.round);
  index('finishes_galley').on(t.galley);
});
