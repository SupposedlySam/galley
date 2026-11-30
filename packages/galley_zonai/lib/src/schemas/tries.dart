import 'package:galley_zonai/src/ids.dart';
import 'package:galley_zonai/src/schemas/galleys.dart';
import 'package:galley_zonai/src/schemas/rounds.dart';
import 'package:galley_zonai/src/schemas/users.dart';
import 'package:zonai_schema/zonai_schema.dart';

/// A place a reviewer tapped in the preview that Galley had nowhere to go from (galley_core's
/// `Tried`, docs/DESIGN.md D22). Never changed.
///
/// Kept once per reviewer: the unique index on (round, screen, place, author) refuses a second
/// try of the place with a 409, which the client reads as kept already. Rejected: a count on
/// one row, changed on each tap. A row changed in place loses who tried it and when, and two
/// taps at once would race to write it.
final class TriedRow {
  const TriedRow({
    required this.id,
    required this.round,
    required this.galley,
    required this.frame,
    required this.screen,
    required this.place,
    required this.tapped,
    required this.author,
    required this.created,
  });

  final TriesId id;
  final RoundsId round;

  /// The round's galley, kept here so who may read it is one comparison.
  final GalleysId galley;

  /// The frame it was first tried on.
  final String frame;

  /// The frame's screen: one place on every frame of it.
  final String screen;

  /// galley_core's `TriedPlace.id`: which place on the screen.
  final String place;

  /// galley_core's `TriedPlace` JSON: the hotspot as the frame had it, or the widget clicked.
  final Map<String, dynamic> tapped;
  final UsersId author;
  final DateTime created;
}

final class TriedTable extends Table<TriedRow> {
  TriedTable(super.$)
    : id = $.id('id', (s) => s.id, fromString: TriesId.new, generate: TriesId.generate),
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
      screen = $.text('screen', (s) => s.screen),
      place = $.text('place', (s) => s.place),
      tapped = $.map('tapped', (s) => s.tapped),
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
  TriedRow fromRow(RowReader read) => TriedRow(
    id: read(id),
    round: read(round),
    galley: read(galley),
    frame: read(frame),
    screen: read(screen),
    place: read(place),
    tapped: read(tapped),
    author: read(author),
    created: read(created),
  );

  @override
  final IdColumn<TriesId> id;
  final IdColumn<RoundsId> round;
  final IdColumn<GalleysId> galley;
  final TextColumn frame;
  final TextColumn screen;
  final TextColumn place;
  final ColumnType<Map<String, dynamic>> tapped;
  final IdColumn<UsersId> author;
  final DateTimeColumn created;
}

/// `tries_galley` serves listing a galley's places tried.
final tries = table('tries', TriedTable.new, (t) {
  uniqueIndex('tries_place').on(t.round, t.screen, t.place, t.author);
  index('tries_galley').on(t.galley);
});
