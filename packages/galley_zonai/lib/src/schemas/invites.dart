import 'package:galley_zonai/src/ids.dart';
import 'package:galley_zonai/src/schemas/galleys.dart';
import 'package:zonai_schema/zonai_schema.dart';

/// That [email] may join [galley] as a reviewer. Open while the galley has no member who
/// signed in with it; nothing marks it used, so nothing about it is ever changed.
final class Invite {
  const Invite({
    required this.id,
    required this.galley,
    required this.email,
    required this.created,
  });

  final InvitesId id;
  final GalleysId galley;

  /// Trimmed and lower-cased, as `SignIn.emailOf` makes it.
  final String email;
  final DateTime created;
}

final class InviteTable extends Table<Invite> {
  InviteTable(super.$)
    : id = $.id('id', (s) => s.id, fromString: InvitesId.new, generate: InvitesId.generate),
      galley = $
          .id(
            'galley',
            (s) => s.galley,
            fromString: GalleysId.new,
            generate: GalleysId.generate,
            isPrimaryKey: false,
          )
          .references(() => galleys.id),
      email = $.text('email', (s) => s.email),
      created = $.createdAt('created', (s) => s.created);

  @override
  Invite fromRow(RowReader read) =>
      Invite(id: read(id), galley: read(galley), email: read(email), created: read(created));

  @override
  final IdColumn<InvitesId> id;
  final IdColumn<GalleysId> galley;
  final TextColumn email;
  final DateTimeColumn created;
}

final invites = table('invites', InviteTable.new, (t) {
  uniqueIndex('invites_galley_email').on(t.galley, t.email);
  index('invites_email').on(t.email);
});
