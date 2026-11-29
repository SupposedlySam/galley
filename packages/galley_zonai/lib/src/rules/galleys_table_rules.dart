import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/schemas/galleys.dart';

GalleysTableRules main() => GalleysTableRules();

final class GalleysTableRules extends GalleyTableRules<GalleyTable, Galley> {
  GalleysTableRules() : super(galleys);
}
