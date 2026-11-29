import 'package:galley_zonai/src/galley/galley_rate_limits.dart';
import 'package:galley_zonai/src/schemas/files.dart';
import 'package:zonai_schema/zonai_schema.dart';

FilesRateLimits main() => FilesRateLimits();

final class FilesRateLimits extends GalleyRateLimits<FileTable, RoundFileRow> {
  FilesRateLimits() : super(files);

  /// The front door asks, with the caller's token, whether they may read a file before it
  /// serves or stores one (D19): a list of `files` per frame. A round's grid opens with every
  /// thumbnail at once, and the first adopter's round has 467 files.
  @override
  Future<RateLimitPolicy?> limitPolicy() async =>
      const RateLimitPolicy(maxRequests: 3000, window: Duration(minutes: 1));
}
