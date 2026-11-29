import 'package:galley_zonai/src/ids.dart';
import 'package:galley_zonai/src/schemas/galleys.dart';
import 'package:galley_zonai/src/schemas/rounds.dart';
import 'package:galley_zonai/src/schemas/users.dart';
import 'package:zonai_schema/zonai_schema.dart';

/// A reviewer's mark, pinned to a widget of a frame of the round it was raised on. Never
/// changed: what happens to it is its events.
final class MarkRow {
  const MarkRow({
    required this.id,
    required this.round,
    required this.galley,
    required this.frame,
    required this.anchor,
    required this.pin,
    required this.note,
    required this.author,
    required this.created,
  });

  final MarksId id;
  final RoundsId round;

  /// The round's galley, kept here so who may read it is one comparison.
  final GalleysId galley;
  final String frame;

  /// galley_core's `Anchor` JSON.
  final Map<String, dynamic> anchor;

  /// galley_core's `PinOffset` JSON.
  final Map<String, dynamic> pin;
  final String note;
  final UsersId author;
  final DateTime created;
}

final class MarkTable extends Table<MarkRow> {
  MarkTable(super.$)
    : id = $.id('id', (s) => s.id, fromString: MarksId.new, generate: MarksId.generate),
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
      frame = $.text('frame', (s) => s.frame),
      anchor = $.map('anchor', (s) => s.anchor),
      pin = $.map('pin', (s) => s.pin),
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
  MarkRow fromRow(RowReader read) => MarkRow(
    id: read(id),
    round: read(round),
    galley: read(galley),
    frame: read(frame),
    anchor: read(anchor),
    pin: read(pin),
    note: read(note),
    author: read(author),
    created: read(created),
  );

  @override
  final IdColumn<MarksId> id;
  final IdColumn<RoundsId> round;
  final IdColumn<GalleysId> galley;
  final TextColumn frame;
  final ColumnType<Map<String, dynamic>> anchor;
  final ColumnType<Map<String, dynamic>> pin;
  final TextColumn note;
  final IdColumn<UsersId> author;
  final DateTimeColumn created;
}

/// `marks_round` serves finishing a round, which reads the marks of the rounds before it.
final marks = table('marks', MarkTable.new, (t) {
  index('marks_galley').on(t.galley);
  index('marks_round').on(t.round);
});
