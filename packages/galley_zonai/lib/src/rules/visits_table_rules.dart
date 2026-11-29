import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/schemas/visits.dart';

VisitsTableRules main() => VisitsTableRules();

final class VisitsTableRules extends GalleyTableRules<VisitTable, VisitRow> {
  VisitsTableRules() : super(visits);
}
