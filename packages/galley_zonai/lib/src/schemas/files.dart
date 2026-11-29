import 'package:galley_zonai/src/ids.dart';
import 'package:galley_zonai/src/schemas/galleys.dart';
import 'package:galley_zonai/src/schemas/rounds.dart';
import 'package:zonai_schema/zonai_schema.dart';

/// That round [round] holds the bytes named [sha256] at [path]. The bytes themselves are kept
/// once by their hash, by the front door (docs/DESIGN.md D19), which asks this table whether
/// a reader may fetch them.
final class RoundFileRow {
  const RoundFileRow({
    required this.id,
    required this.round,
    required this.galley,
    required this.path,
    required this.sha256,
    required this.size,
    required this.created,
  });

  final FilesId id;
  final RoundsId round;

  /// The round's galley, kept here so who may read it is one comparison.
  final GalleysId galley;
  final String path;
  final String sha256;
  final int size;
  final DateTime created;
}

final class FileTable extends Table<RoundFileRow> {
  FileTable(super.$)
    : id = $.id('id', (s) => s.id, fromString: FilesId.new, generate: FilesId.generate),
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
      path = $.text('path', (s) => s.path),
      sha256 = $.text('sha256', (s) => s.sha256),
      size = $.integer('size', (s) => s.size),
      created = $.createdAt('created', (s) => s.created);

  @override
  RoundFileRow fromRow(RowReader read) => RoundFileRow(
    id: read(id),
    round: read(round),
    galley: read(galley),
    path: read(path),
    sha256: read(sha256),
    size: read(size),
    created: read(created),
  );

  @override
  final IdColumn<FilesId> id;
  final IdColumn<RoundsId> round;
  final IdColumn<GalleysId> galley;
  final TextColumn path;
  final TextColumn sha256;
  final IntColumn size;
  final DateTimeColumn created;
}

final files = table('files', FileTable.new, (t) {
  uniqueIndex('files_round_path').on(t.round, t.path);
  index('files_sha256').on(t.sha256);
});
