import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/schemas/finishes.dart';

FinishesTableRules main() => FinishesTableRules();

final class FinishesTableRules extends GalleyTableRules<FinishTable, Finish> {
  FinishesTableRules() : super(finishes);
}
