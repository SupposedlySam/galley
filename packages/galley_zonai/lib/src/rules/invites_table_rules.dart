import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/schemas/invites.dart';

InvitesTableRules main() => InvitesTableRules();

final class InvitesTableRules extends GalleyTableRules<InviteTable, Invite> {
  InvitesTableRules() : super(invites);
}
