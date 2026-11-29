import 'package:galley_zonai/src/ids.dart';
import 'package:galley_zonai/src/schemas/galleys.dart';
import 'package:galley_zonai/src/schemas/users.dart';
import 'package:zonai_schema/zonai_schema.dart';

/// A user's seat in a galley, as its owner or a reviewer, signing as [alias]. Revoking it
/// takes their access away and leaves everything they wrote, signed.
final class Member {
  const Member({
    required this.id,
    required this.galley,
    required this.user,
    required this.role,
    required this.alias,
    required this.revoked,
    required this.created,
  });

  final MembersId id;
  final GalleysId galley;
  final UsersId user;

  /// `owner` or `reviewer`.
  final String role;
  final String alias;
  final bool revoked;
  final DateTime created;
}

final class MemberTable extends Table<Member> {
  MemberTable(super.$)
    : id = $.id('id', (s) => s.id, fromString: MembersId.new, generate: MembersId.generate),
      galley = $
          .id(
            'galley',
            (s) => s.galley,
            fromString: GalleysId.new,
            generate: GalleysId.generate,
            isPrimaryKey: false,
          )
          .references(() => galleys.id),
      user = $
          .id(
            'user',
            (s) => s.user,
            fromString: UsersId.new,
            generate: UsersId.generate,
            isPrimaryKey: false,
          )
          .references(() => users.id),
      role = $.text('role', (s) => s.role),
      alias = $.text('alias', (s) => s.alias),
      revoked = $.boolean('revoked', (s) => s.revoked),
      created = $.createdAt('created', (s) => s.created);

  @override
  Member fromRow(RowReader read) => Member(
    id: read(id),
    galley: read(galley),
    user: read(user),
    role: read(role),
    alias: read(alias),
    revoked: read(revoked),
    created: read(created),
  );

  @override
  final IdColumn<MembersId> id;
  final IdColumn<GalleysId> galley;
  final IdColumn<UsersId> user;
  final TextColumn role;
  final TextColumn alias;
  final BooleanColumn revoked;
  final DateTimeColumn created;
}

/// One seat per user per galley. An alias is not indexed: two members of one galley may not
/// share one in any case or spacing, which an index cannot say, and the members hook refuses
/// it inside the write (hooks and writes are serialized).
///
/// `members_user` serves every read of what a user may see (`Seats.of`, one per request),
/// which the unique index cannot: its first column is the galley.
final members = table('members', MemberTable.new, (t) {
  uniqueIndex('members_galley_user').on(t.galley, t.user);
  index('members_user').on(t.user);
});
