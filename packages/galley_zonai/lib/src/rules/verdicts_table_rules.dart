import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/schemas/verdicts.dart';

VerdictsTableRules main() => VerdictsTableRules();

final class VerdictsTableRules extends GalleyTableRules<VerdictTable, VerdictRow> {
  VerdictsTableRules() : super(verdicts);
}
