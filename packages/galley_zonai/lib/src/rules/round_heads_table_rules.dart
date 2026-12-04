import 'package:galley_zonai/src/operations/round_heads_operations.dart';
import 'package:zonai_schema/zonai_schema.dart';

RoundHeadsTableRules main() => RoundHeadsTableRules();

/// The round heads are the server's own reads ([ServerReads], an admin's), and nobody else's:
/// a client reads `rounds`, under its scope. A view's rules refuse every write themselves.
/// Tested served: the owner and both reviewers are refused it (`served_test.dart`).
final class RoundHeadsTableRules extends ViewTableRules<RoundHeadTable, RoundHead> {
  RoundHeadsTableRules() : super(roundHeads);

  @override
  Future<bool> canView(Jwt? jwt) async => jwt?.admin.isAdmin ?? false;

  @override
  Future<bool> canList(Jwt? jwt) async => jwt?.admin.isAdmin ?? false;
}
