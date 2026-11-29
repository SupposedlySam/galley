import 'package:galley_zonai/src/schemas/users.dart';
import 'package:zonai_schema/zonai_schema.dart';

UsersRowRules main() => UsersRowRules();

/// A user signs up and in only by a mailed code; who may sign up at all is
/// `UsersHooks.beforeSignUp`. A user reads their own row (zonai's default scope), and nobody
/// changes or removes one: an email is what an invite and every membership were made for.
final class UsersRowRules extends AuthRowRules<UserTable, User> {
  UsersRowRules() : super(users);

  @override
  Future<bool> canSignUp(Jwt? jwt, AuthType authType) async => authType == AuthType.otp;

  @override
  Future<bool> canSignIn(Jwt? jwt, AuthType authType) async => authType == AuthType.otp;

  @override
  Future<bool> canPasswordReset(Jwt? jwt, AuthType authType) async => false;

  @override
  Future<bool> canCreate(Jwt? jwt, User row) async => false;

  @override
  Future<bool> canUpdate(Jwt? jwt, User before, User after) async => false;

  @override
  Future<bool> canDelete(Jwt? jwt, User row) async => false;
}
