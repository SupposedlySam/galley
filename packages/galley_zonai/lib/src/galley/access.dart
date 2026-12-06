import 'dart:io';

import 'package:galley_server/galley_server.dart' show GrantRole, Grants, OperatorSettings;
import 'package:galley_zonai/src/galley/server_reads.dart';
import 'package:zonai_schema/zonai_schema.dart';

/// What an email may do on this server beyond the galleys it was invited to (DESIGN D38): make
/// galleys, and grant others that. The one place the sign-up hook, the galleys' rule and the
/// grants' rules ask it.
///
/// Read on every ask, the environment's owners and the grants alike, so a grant given or
/// revoked holds from the next request, and an owner added to the environment from the next
/// start. Nothing is cached: a sign-up and a new galley are rare, and each is one indexed read
/// (`grants_who`).
abstract final class Access {
  /// What [email] may do, or null for nothing: [Grants.roleOf] the operator's owners and the
  /// standing grants to the email and its domain.
  static Future<GrantRole?> of(String email) async => Grants.roleOf(
    email,
    owners: OperatorSettings.from(Platform.environment).owners,
    granted: [
      for (final g in await ServerReads.all(
        'grants',
        And([In('who', Grants.covering(email)), const Eq('revoked', false)]),
      ))
        switch (g['role']) {
          'admin' => GrantRole.admin,
          'maker' => GrantRole.maker,
          // A role the hook would not have let in: damage, which grants nothing.
          _ => null,
        },
    ].nonNulls,
  );

  /// What user [user] may do, by the email on their row. Their row, as the server reads it,
  /// rather than the token's copy (`Jwt.user`): a row is what sign-up wrote, and nobody changes
  /// it (`UsersRowRules.canUpdate`).
  static Future<GrantRole?> ofUser(String user) async => switch (await emailOf(user)) {
    final email? => of(email),
    null => null,
  };

  /// The email on user [user]'s row, or null when there is no such user.
  static Future<String?> emailOf(String user) async =>
      switch (await ServerReads.byId('users', user)) {
        {'email': final String email} => email,
        _ => null,
      };

  /// Whether [jwt] may read and write the grants: the server itself, or an admin.
  static Future<bool> administers(Jwt? jwt) async {
    if (jwt == null) return false;
    if (jwt.admin.isAdmin) return true;
    return await ofUser(jwt.userId.value) == GrantRole.admin;
  }
}
