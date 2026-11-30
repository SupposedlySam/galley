import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/schemas/tries.dart';

TriesTableRules main() => TriesTableRules();

final class TriesTableRules extends GalleyTableRules<TriedTable, TriedRow> {
  TriesTableRules() : super(tries);
}
