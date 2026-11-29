/// The judge a Galley server's hooks call before every write (docs/DESIGN.md D15, D19).
library;

export 'package:galley_core/galley_core.dart' show JsonMap, Visit;

export 'src/judge.dart';
export 'src/membership.dart' show Member, MemberRole;
export 'src/rows.dart';
export 'src/writes.dart';
export 'src/zonai_rows.dart';
