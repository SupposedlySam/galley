import 'package:galley_zonai/src/ids.dart';
import 'package:galley_zonai/src/schemas/rounds.dart';
import 'package:zonai_schema/zonai_schema.dart';

ViewOperations<RoundHead> main() => ViewOperations(roundHeads, RoundHeadsQuery());

/// A round without what it renders: its id, its galley and its number. What the hooks ask of a
/// galley's rounds, read without the frames and manifest each round's row carries (DESIGN D32).
///
/// Observed: a mark, an answer, a visit and a finish each read every round of the galley whole,
/// about a megabyte a round on the first adopting app, for nothing but their numbers. Rejected:
/// a `number` copied onto each finish, which a finish written before it would lack, and which
/// a client would have to be trusted to write rightly.
///
/// Only the server reads it: a member reads `rounds`, under its scope. Both its rules refuse
/// anyone else, each alone enough, as zonai refuses a view's writes twice.
///
/// A view (`zonai_schema`'s `ViewOperations`): declared here, under `operationsPath`, as the
/// migration generator never reads that, so no table is made for it.
final class RoundHead {
  const RoundHead({required this.id, required this.galley, required this.number});

  final RoundsId id;
  final GalleysId galley;
  final int number;
}

final class RoundHeadTable extends Table<RoundHead> {
  RoundHeadTable(super.$)
    : id = $.id('id', (s) => s.id, fromString: RoundsId.new, generate: RoundsId.generate),
      galley = $.id(
        'galley',
        (s) => s.galley,
        fromString: GalleysId.new,
        generate: GalleysId.generate,
        isPrimaryKey: false,
      ),
      number = $.integer('number', (s) => s.number);

  @override
  RoundHead fromRow(RowReader read) =>
      RoundHead(id: read(id), galley: read(galley), number: read(number));

  @override
  final IdColumn<RoundsId> id;
  final IdColumn<GalleysId> galley;
  final IntColumn number;
}

final roundHeads = table('round_heads', RoundHeadTable.new);

/// Every round's id, galley and number, from `rounds` alone, each under its own name so that a
/// `where` on `galley` reads as it does on the table.
final class RoundHeadsQuery extends ViewQuery<RoundHead> {
  @override
  SelectFromBuilder<dynamic, dynamic, dynamic> query() => db
      .select(
        rounds.id.aliasedAs('id'),
        rounds.galley.aliasedAs('galley'),
        rounds.number.aliasedAs('number'),
      )
      .from(rounds);

  @override
  SelectFromBuilder<dynamic, dynamic, dynamic> countQuery() =>
      db.select(count(rounds.id)).from(rounds);
}
