import 'package:zonai_schema/zonai_schema.dart';

/// How fast one client may read and write a Galley table: set, never zonai's default (D19).
///
/// Each limit is per client address (the rightmost `X-Forwarded-For`, set by the front door;
/// see `config/app_config.dart`), per table and operation, in a fixed window of a minute. A
/// request over it is answered 429 with `Retry-After` before any rule runs.
///
/// The numbers are what the heaviest honest client needs, with room:
/// - **Reads, 600 a minute.** The canvas lists each table once on opening and again on each
///   change it is told of. Seen under zonai's default of 100: a burst of about ten lists was
///   refused.
/// - **Creates, 120 a minute.** A push writes its file rows a hundred to a `POST /db/many`
///   (galley_server's `ZonaiTables.manyAtOnce`), and zonai counts each as one create, so a
///   round of 1,000 files is 10. A reviewer raising a mark every half second is still under
///   it. Seen on 2026-11-29, before 0.5.2: a push that wrote a row per request met this limit
///   at about the 120th of 467 files. The bytes are the front door's, but each upload's check
///   is reads here: one list of `files` for a `HEAD`, and a list of `files` and of `finishes`
///   for a `PUT`.
/// - **Updates, 30 a minute.** Only an owner revoking a reviewer updates a row.
/// - **Deletes and custom operations** have no use, since no rule allows them; they are
///   limited as updates are, so a client that hammers one is stopped before its rules run.
///
/// Rejected: no limit for a signed-in client. Signing up is by invitation only, but an
/// invited account is one stolen token away from being anyone's.
base class GalleyRateLimits<T extends Table<R>, R> extends TableRateLimits<T, R> {
  /// The limits of [table].
  const GalleyRateLimits(super.table);

  /// The limit on reads.
  static const reads = RateLimitPolicy(maxRequests: 600, window: Duration(minutes: 1));

  /// The limit on creates.
  static const creates = RateLimitPolicy(maxRequests: 120, window: Duration(minutes: 1));

  /// The limit on everything else.
  static const changes = RateLimitPolicy(maxRequests: 30, window: Duration(minutes: 1));

  @override
  Future<RateLimitPolicy?> getPolicy() async => reads;

  @override
  Future<RateLimitPolicy?> limitPolicy() async => reads;

  @override
  Future<RateLimitPolicy?> countPolicy() async => reads;

  @override
  Future<RateLimitPolicy?> createPolicy() async => creates;

  @override
  Future<RateLimitPolicy?> updatePolicy() async => changes;

  @override
  Future<RateLimitPolicy?> deletePolicy() async => changes;

  @override
  Future<RateLimitPolicy?> customPolicy(String? operation) async => changes;
}
