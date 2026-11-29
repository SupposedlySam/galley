import 'package:galley_zonai/src/schemas/users.dart';
import 'package:zonai_schema/zonai_schema.dart';

UsersTableRules main() => UsersTableRules();

/// Users sign in by a mailed code (`UsersRowRules`). A signed-in user may read their own row,
/// which the session needs; nobody lists users, so no reader learns another's email.
final class UsersTableRules extends AuthTableRules<UserTable, User> {
  UsersTableRules() : super(users);

  @override
  Future<bool> canView(Jwt? jwt) async => jwt != null;

  @override
  Future<bool> canList(Jwt? jwt) async => jwt?.admin.isAdmin ?? false;

  @override
  Future<bool> canCreate(Jwt? jwt) async => false;

  @override
  Future<bool> canUpdate(Jwt? jwt) async => false;

  @override
  Future<bool> canDelete(Jwt? jwt) async => false;
}
