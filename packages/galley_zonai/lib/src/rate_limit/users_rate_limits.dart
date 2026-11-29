import 'package:galley_zonai/src/schemas/users.dart';
import 'package:zonai_schema/zonai_schema.dart';

UsersRateLimits main() => UsersRateLimits();

/// How fast one client may ask for codes and sign in.
///
/// A code is 6 digits, works for 10 minutes and takes 3 tries (zonai 0.16.1, `ai_templates`,
/// "OTP codes"), so a guesser needs a new code every 3 tries, and the limit on asking for one
/// is what bounds them: 10 codes in 15 minutes is 30 guesses in a million. It is per client
/// address, so a guesser stops themselves and no reviewer. A reviewer who mistypes their
/// email a few times still gets a code.
///
/// zonai's password, reset, verification and admin routes are not Galley's (sign-in is by code
/// only, `users_row_rules.dart`); they keep the tight limits below, or zonai's own for admins.
final class UsersRateLimits extends AuthTableRateLimits<UserTable, User> {
  UsersRateLimits() : super(users);

  static const _quarterHour = Duration(minutes: 15);

  @override
  Future<RateLimitPolicy?> authenticatePolicy() async =>
      const RateLimitPolicy(maxRequests: 10, window: _quarterHour);

  @override
  Future<RateLimitPolicy?> signInPolicy() async =>
      const RateLimitPolicy(maxRequests: 20, window: _quarterHour);

  @override
  Future<RateLimitPolicy?> signUpPolicy() async =>
      const RateLimitPolicy(maxRequests: 10, window: Duration(hours: 1));

  @override
  Future<RateLimitPolicy?> refreshTokenPolicy() async =>
      const RateLimitPolicy(maxRequests: 60, window: Duration(hours: 1));

  @override
  Future<RateLimitPolicy?> sendResetPasswordPolicy() async =>
      const RateLimitPolicy(maxRequests: 3, window: Duration(hours: 1));

  @override
  Future<RateLimitPolicy?> sendVerifyEmailPolicy() async =>
      const RateLimitPolicy(maxRequests: 3, window: Duration(hours: 1));
}
