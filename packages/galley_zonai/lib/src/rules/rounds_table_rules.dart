import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/schemas/rounds.dart';

RoundsTableRules main() => RoundsTableRules();

final class RoundsTableRules extends GalleyTableRules<RoundTable, Round> {
  RoundsTableRules() : super(rounds);
}
