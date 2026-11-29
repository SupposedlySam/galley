import 'package:galley_zonai/src/galley/server_reads.dart';
import 'package:zonai_schema/zonai_schema.dart';

/// A user's unrevoked memberships: the galleys they may read, the ones they own, and the
/// membership rows themselves. What every scope and most write rules are made of.
///
/// Read as the server ([ServerReads]), so a scope never reads through a scope. A revoked
/// membership is no seat: its user keeps nothing they could read, though everything they
/// wrote stays, signed.
///
/// A scope built from this is cached by zonai for 5 seconds per session (`__utils.dart`,
/// `_tableAccessCacheTtl`, 0.16.1), and a write does not clear it. So a revoked member can
/// still read for up to 5 seconds, and a seat just taken can be invisible to its own session
/// for as long. DESIGN D19 records both.
final class Seats {
  Seats._(List<Row> rows)
    : galleys = {for (final m in rows) m['galley']! as String},
      owned = {
        for (final m in rows)
          if (m['role'] == 'owner') m['galley']! as String,
      },
      members = {for (final m in rows) m['id']! as String};

  /// [user]'s seats.
  static Future<Seats> of(String user) async => Seats._(
    await ServerReads.all('members', And([Eq('user', user), const Eq('revoked', false)])),
  );

  /// The galleys they are a member of.
  final Set<String> galleys;

  /// The galleys they own. A member row with role `owner` is only ever the galley's owner's
  /// (`MemberRowRules.canCreate`), so this needs no read of `galleys`.
  final Set<String> owned;

  /// Their membership ids.
  final Set<String> members;

  /// The ids of the finished rounds of their galleys: the rounds a reviewer may see.
  Future<List<String>> finishedRounds() async => [
    for (final f in await ServerReads.all('finishes', In('galley', galleys.toList())))
      f['round']! as String,
  ];
}
