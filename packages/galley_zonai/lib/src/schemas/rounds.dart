import 'package:galley_zonai/src/ids.dart';
import 'package:galley_zonai/src/schemas/galleys.dart';
import 'package:zonai_schema/zonai_schema.dart';

/// Round [number] of a galley: the frames it renders and every file it holds, as its owner's
/// push made it. Written once and never changed; a [Finish] is what makes it seen.
final class Round {
  const Round({
    required this.id,
    required this.galley,
    required this.number,
    required this.frames,
    required this.manifest,
    required this.created,
  });

  final RoundsId id;
  final GalleysId galley;
  final int number;

  /// Its frames' keys, in order.
  final List<String> frames;

  /// Its files, each `{path, sha256, size}`.
  final List<Map<String, dynamic>> manifest;
  final DateTime created;
}

final class RoundTable extends Table<Round> {
  RoundTable(super.$)
    : id = $.id('id', (s) => s.id, fromString: RoundsId.new, generate: RoundsId.generate),
      galley = $
          .id(
            'galley',
            (s) => s.galley,
            fromString: GalleysId.new,
            generate: GalleysId.generate,
            isPrimaryKey: false,
          )
          .references(() => galleys.id),
      number = $.integer('number', (s) => s.number),
      frames = $.list('frames', (s) => s.frames, fromJson: (j) => j as String),
      manifest = $.list(
        'manifest',
        (s) => s.manifest,
        fromJson: (j) => Map<String, dynamic>.from(j as Map),
      ),
      created = $.createdAt('created', (s) => s.created);

  @override
  Round fromRow(RowReader read) => Round(
    id: read(id),
    galley: read(galley),
    number: read(number),
    frames: read(frames),
    manifest: read(manifest),
    created: read(created),
  );

  @override
  final IdColumn<RoundsId> id;
  final IdColumn<GalleysId> galley;
  final IntColumn number;
  final ColumnType<List<String>> frames;
  final ColumnType<List<Map<String, dynamic>>> manifest;
  final DateTimeColumn created;
}

final rounds = table('rounds', RoundTable.new, (t) {
  uniqueIndex('rounds_galley_number').on(t.galley, t.number);
});
