import 'package:galley_zonai/src/ids.dart';
import 'package:galley_zonai/src/schemas/users.dart';
import 'package:zonai_schema/zonai_schema.dart';

/// One app's review: its rounds, their marks, and who may see them. Its [owner] is the user
/// who made it, and the one membership with the owner's role.
final class Galley {
  const Galley({required this.id, required this.name, required this.owner, required this.created});

  final GalleysId id;
  final String name;
  final UsersId owner;
  final DateTime created;
}

final class GalleyTable extends Table<Galley> {
  GalleyTable(super.$)
    : id = $.id('id', (s) => s.id, fromString: GalleysId.new, generate: GalleysId.generate),
      name = $.text('name', (s) => s.name),
      owner = $
          .id(
            'owner',
            (s) => s.owner,
            fromString: UsersId.new,
            generate: UsersId.generate,
            isPrimaryKey: false,
          )
          .references(() => users.id),
      created = $.createdAt('created', (s) => s.created);

  @override
  Galley fromRow(RowReader read) =>
      Galley(id: read(id), name: read(name), owner: read(owner), created: read(created));

  @override
  final IdColumn<GalleysId> id;
  final TextColumn name;
  final IdColumn<UsersId> owner;
  final DateTimeColumn created;
}

final galleys = table('galleys', GalleyTable.new);
