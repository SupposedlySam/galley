import 'package:galley_zonai/src/galley/galley_rules.dart';
import 'package:galley_zonai/src/schemas/files.dart';

FilesTableRules main() => FilesTableRules();

final class FilesTableRules extends GalleyTableRules<FileTable, RoundFileRow> {
  FilesTableRules() : super(files);
}
