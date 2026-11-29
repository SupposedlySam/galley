import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/schemas/marks.dart';

MarksTableRules main() => MarksTableRules();

final class MarksTableRules extends GalleyTableRules<MarkTable, MarkRow> {
  MarksTableRules() : super(marks);
}
