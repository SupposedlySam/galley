import 'dart:typed_data';

import 'package:galley_core/galley_core.dart';

import 'grants.dart';
import 'membership.dart';
import 'sign_in.dart';
import 'store.dart';

/// A server's store that follows the session: each request is made as the session [current]
/// gives at the time it is made, through [connection].
///
/// For a client that stays open for longer than a session lasts, the canvas above all. Its
/// session is renewed while it is open ([SignIn.renewAfter]), and a renewal replaces the
/// token (zonai revokes the one it renews), so a store made once as the first session would
/// be refused from the first renewal on. Following the session, the galley opened keeps
/// working, and what it has read is kept.
///
/// Rejected: opening the galley again after each renewal, which drops what the canvas has
/// read and the reviewer's place in it; and a store whose session a renewal sets, which
/// another tab's renewal (the browser keeps one sign-in for every tab) would not reach.
final class FollowingStore implements GalleyStore {
  /// The store through [connection], as the session [current] gives at each request.
  FollowingStore(this.connection, this.current);

  /// The server.
  final GalleyConnection connection;

  /// The session to make the next request as.
  final Session Function() current;

  /// The store as the session current now. A store is a few small objects, so one per request
  /// costs nothing a request does not dwarf.
  GalleyStore get _now => connection.as(current());

  @override
  Session get session => current();

  @override
  Future<List<Member>> members(String galley) => _now.members(galley);

  @override
  Future<List<Member>> memberships() => _now.memberships();

  @override
  Future<List<String>> invites() => _now.invites();

  @override
  Future<Map<String, String>> galleyNames(List<String> galleys) => _now.galleyNames(galleys);

  @override
  Future<void> invite(String galley, String email) => _now.invite(galley, email);

  @override
  Future<Member> setRevoked(String member, {required bool revoked}) =>
      _now.setRevoked(member, revoked: revoked);

  @override
  Future<String> createGalley(String name, {required String alias}) =>
      _now.createGalley(name, alias: alias);

  @override
  Future<Member> join(String galley, {required String alias}) => _now.join(galley, alias: alias);

  @override
  Future<List<Grant>> grants() => _now.grants();

  @override
  Future<Grant> grant(String who, GrantRole role) => _now.grant(who, role);

  @override
  Future<Grant> revokeGrant(String id) => _now.revokeGrant(id);

  @override
  Future<List<RoundRow>> rounds(String galley, {bool unfinished = false}) =>
      _now.rounds(galley, unfinished: unfinished);

  @override
  Future<String> createRound(
    String galley, {
    required int number,
    required List<String> frames,
    required List<RoundFile> manifest,
  }) => _now.createRound(galley, number: number, frames: frames, manifest: manifest);

  @override
  Future<List<RoundFile>> files(String round) => _now.files(round);

  @override
  Future<void> addFiles(String round, List<RoundFile> files) => _now.addFiles(round, files);

  @override
  Future<bool> hasBytes(String sha256) => _now.hasBytes(sha256);

  @override
  Future<void> putBytes(String sha256, Uint8List bytes) => _now.putBytes(sha256, bytes);

  @override
  Future<Uint8List> bytes(String sha256) => _now.bytes(sha256);

  @override
  FileAt fileAt(String sha256) => _now.fileAt(sha256);

  @override
  Future<void> finishRound(String round, Placements placements) =>
      _now.finishRound(round, placements);

  @override
  Future<List<JsonMap>> marks(String galley) => _now.marks(galley);

  @override
  Future<List<JsonMap>> events(String galley) => _now.events(galley);

  @override
  Future<JsonMap> mark(String id) => _now.mark(id);

  @override
  Future<List<JsonMap>> eventsOf(String mark) => _now.eventsOf(mark);

  @override
  Future<JsonMap> createMark(JsonMap columns) => _now.createMark(columns);

  @override
  Future<void> createEvent(String mark, {required int seq, required JsonMap columns}) =>
      _now.createEvent(mark, seq: seq, columns: columns);

  @override
  Future<VisitRow?> visit(String member) => _now.visit(member);

  @override
  Future<void> saveVisit(String member, Visit next, {VisitRow? over}) =>
      _now.saveVisit(member, next, over: over);

  @override
  Future<List<JsonMap>> tries(String galley) => _now.tries(galley);

  @override
  Future<void> createTried(JsonMap columns) => _now.createTried(columns);

  @override
  Future<List<JsonMap>> verdicts(String galley) => _now.verdicts(galley);

  @override
  Future<JsonMap> createVerdict(JsonMap columns) => _now.createVerdict(columns);
}
