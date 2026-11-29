import 'package:galley_zonai/src/ids.dart';
import 'package:galley_zonai/src/schemas/galleys.dart';
import 'package:galley_zonai/src/schemas/marks.dart';
import 'package:galley_zonai/src/schemas/users.dart';
import 'package:zonai_schema/zonai_schema.dart';

/// Event [seq] of a mark: answered, verified, reopened or withdrawn (galley_server's
/// `eventRow` writes the columns). [seq] is the writer's: the length of the history they read,
/// plus one. Of two writers who read the same history, the index lets one land.
final class EventRow {
  const EventRow({
    required this.id,
    required this.mark,
    required this.galley,
    required this.seq,
    required this.kind,
    required this.answer,
    required this.commit,
    required this.note,
    required this.author,
    required this.created,
  });

  final EventsId id;
  final MarksId mark;

  /// The mark's galley, kept here so who may read it is one comparison.
  final GalleysId galley;
  final int seq;
  final String kind;
  final String answer;
  final String commit;
  final String note;
  final UsersId author;
  final DateTime created;
}

final class EventTable extends Table<EventRow> {
  EventTable(super.$)
    : id = $.id('id', (s) => s.id, fromString: EventsId.new, generate: EventsId.generate),
      mark = $
          .id(
            'mark',
            (s) => s.mark,
            fromString: MarksId.new,
            generate: MarksId.generate,
            isPrimaryKey: false,
          )
          .references(() => marks.id),
      galley = $
          .id(
            'galley',
            (s) => s.galley,
            fromString: GalleysId.new,
            generate: GalleysId.generate,
            isPrimaryKey: false,
          )
          .references(() => galleys.id),
      seq = $.integer('seq', (s) => s.seq),
      kind = $.text('kind', (s) => s.kind),
      answer = $.text('answer', (s) => s.answer),
      commit = $.text('commit', (s) => s.commit),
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
  EventRow fromRow(RowReader read) => EventRow(
    id: read(id),
    mark: read(mark),
    galley: read(galley),
    seq: read(seq),
    kind: read(kind),
    answer: read(answer),
    commit: read(commit),
    note: read(note),
    author: read(author),
    created: read(created),
  );

  @override
  final IdColumn<EventsId> id;
  final IdColumn<MarksId> mark;
  final IdColumn<GalleysId> galley;
  final IntColumn seq;
  final TextColumn kind;
  final TextColumn answer;
  final TextColumn commit;
  final TextColumn note;
  final IdColumn<UsersId> author;
  final DateTimeColumn created;
}

final events = table('events', EventTable.new, (t) {
  uniqueIndex('events_mark_seq').on(t.mark, t.seq);
  index('events_galley').on(t.galley);
});
