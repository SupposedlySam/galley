import 'dart:io';

import 'package:galley_server/galley_server.dart' show OperatorSettings;
import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/galley/seats.dart';
import 'package:galley_zonai/src/galley/server_reads.dart';
import 'package:galley_zonai/src/schemas/galleys.dart';
import 'package:zonai_schema/zonai_schema.dart';

GalleysRowRules main() => GalleysRowRules();

/// A galley is read by its members, and made by an owner the operator named in
/// `GALLEY_OWNERS` ([OperatorSettings.isOwner]), for themselves, in the same batch as their
/// owner's membership (`MembersRowRules.canCreate`). A galley made alone has no member, so
/// nobody can read or change it; it is refused nowhere, and harms nobody.
///
/// Only an owner makes one, because an invite lets its email sign up as a user, and a user
/// who could make a galley could push rounds to it: up to 5,000 files of 20 MB each, again
/// and again, on a disk the operator pays for and has no quota on (DESIGN D15). The operator
/// chose who is an owner; an owner chose who is invited, to review. Rejected: a quota per
/// user, which would still let every reviewer of every galley fill a share of the disk with
/// rounds nobody asked them to push; reviewing never needs a galley of one's own.
///
/// The writer's email is read from their row, as the server, rather than from the token's
/// copy of the user (`Jwt.user`): a row is what sign-up wrote, and nobody changes it
/// (`UsersRowRules.canUpdate`). The environment is read on each make, as `UsersHooks` reads
/// it on each sign-up, so an owner added or removed needs only a restart. A removed owner's
/// galleys stay theirs: nothing is erased, and only the making of a new one is refused.
final class GalleysRowRules extends GalleyRowRules<GalleyTable, Galley> {
  GalleysRowRules() : super(galleys);

  @override
  Future<Where> scopeOf(Jwt jwt) async =>
      In('id', (await Seats.of(jwt.userId.value)).galleys.toList());

  @override
  Future<bool> canCreate(Jwt? jwt, Galley row) async {
    final writer = writerOf(jwt);
    if (writer == null || row.owner.value != writer) return false;
    final email = switch (await ServerReads.byId('users', writer)) {
      {'email': final String email} => email,
      _ => null,
    };
    return email != null && OperatorSettings.from(Platform.environment).isOwner(email);
  }
}
