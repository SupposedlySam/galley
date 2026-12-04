import 'package:galley_zonai/src/operations/round_heads_operations.dart';
import 'package:zonai_schema/zonai_schema.dart';

RoundHeadsRowRules main() => RoundHeadsRowRules();

/// Every row to the server's own reads, and none to anyone else (the table's rules).
final class RoundHeadsRowRules extends ViewRowRules<RoundHeadTable, RoundHead> {
  RoundHeadsRowRules() : super(roundHeads);

  @override
  Future<bool> canView(Jwt? jwt, RoundHead row) async => jwt?.admin.isAdmin ?? false;
}
