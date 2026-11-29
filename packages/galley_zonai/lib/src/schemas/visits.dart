import 'package:galley_zonai/src/ids.dart';
import 'package:galley_zonai/src/schemas/members.dart';
import 'package:zonai_schema/zonai_schema.dart';

/// A member's visit (galley_core's `Visit`, docs/DESIGN.md D17): the round they opened last,
/// [latest], and the one before it, [before].
///
/// Kept as a chain, each visit [over] the one before it ('' for the first), rather than one
/// row changed in place: a row is then never changed, and two tabs that read the same visit
/// cannot both write over it, because the index lets one (member, over) land.
final class VisitRow {
  const VisitRow({
    required this.id,
    required this.member,
    required this.over,
    required this.latest,
    required this.before,
    required this.created,
  });

  final VisitsId id;
  final MembersId member;

  /// The id of the visit this one follows, or '' for the member's first.
  final String over;
  final int latest;
  final int? before;
  final DateTime created;
}

final class VisitTable extends Table<VisitRow> {
  VisitTable(super.$)
    : id = $.id('id', (s) => s.id, fromString: VisitsId.new, generate: VisitsId.generate),
      member = $
          .id(
            'member',
            (s) => s.member,
            fromString: MembersId.new,
            generate: MembersId.generate,
            isPrimaryKey: false,
          )
          .references(() => members.id),
      over = $.text('over', (s) => s.over),
      latest = $.integer('latest', (s) => s.latest),
      before = $.integer('before', (s) => s.before),
      created = $.createdAt('created', (s) => s.created);

  @override
  VisitRow fromRow(RowReader read) => VisitRow(
    id: read(id),
    member: read(member),
    over: read(over),
    latest: read(latest),
    before: read(before),
    created: read(created),
  );

  @override
  final IdColumn<VisitsId> id;
  final IdColumn<MembersId> member;
  final TextColumn over;
  final IntColumn latest;
  final ColumnType<int?> before;
  final DateTimeColumn created;
}

final visits = table('visits', VisitTable.new, (t) {
  uniqueIndex('visits_member_over').on(t.member, t.over);
});
