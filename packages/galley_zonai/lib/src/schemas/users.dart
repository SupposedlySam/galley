import 'package:galley_zonai/src/ids.dart';
import 'package:zonai_schema/zonai_schema.dart';

/// Someone who signs in: an owner the operator named, or a reviewer an owner invited
/// (docs/DESIGN.md D15). There is no password: a code mailed to the address signs them in.
final class User {
  const User({
    required this.id,
    required this.email,
    required this.isVerified,
    required this.created,
  });

  final UsersId id;
  final String email;
  final bool isVerified;
  final DateTime created;
}

final class UserTable extends AuthTable<User> with OtpAuth {
  UserTable(super.$)
    : id = $.id('id', (s) => s.id, fromString: UsersId.new, generate: UsersId.generate),
      email = $.email<String>('email', (s) => s.email),
      isVerified = $.isVerified('is_verified', (s) => s.isVerified),
      created = $.createdAt('created', (s) => s.created);

  @override
  User fromRow(RowReader read) =>
      User(id: read(id), email: read(email), isVerified: read(isVerified), created: read(created));

  @override
  final IdColumn<UsersId> id;
  @override
  final EmailColumn email;
  @override
  final IsVerifiedColumn isVerified;
  final DateTimeColumn created;
}

final users = authTable('users', UserTable.new);
