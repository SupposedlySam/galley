import 'dart:async';

import 'feature.dart';
import 'frame_key.dart';
import 'frame_tree.dart';
import 'galley.dart';
import 'json.dart';
import 'refused.dart';
import 'stored_round.dart';
import 'verdict.dart';

/// What a galley holds, listed for an agent that reviews without the canvas: its rounds, a
/// round's frames, and a frame's widget tree. `galley rounds`, `galley frames` and `galley tree`
/// print these, and `galley mcp` answers with them, so the two never describe a galley
/// differently.
///
/// Every one reads through [Galley], so a galley on a server is listed as one on this machine.
/// An image is named by [ImageNamer]: the caller says how a round's file becomes one an agent can
/// open, a path on this machine, which on a server means fetching it first.

/// Every finished round, oldest first: its number, the feature it names, and whether it is
/// approved (DESIGN D34). The rounds' feature files alone are read, not the rounds: on a server
/// a round read whole is a fetch for each of its records and trees.
Future<JsonMap> roundsListed(Galley galley) async {
  final numbers = await galley.rounds();
  final approvals = Approvals.of(await galley.verdicts());
  return {
    'newest': numbers.lastOrNull,
    'rounds': [
      for (final n in numbers)
        {
          'round': n,
          'feature': (await galley.feature(n))?.toJson(),
          'approved': approvals.approved(n),
        },
    ],
  };
}

/// Which round a listing is of: [round] when given; else the newest round naming [feature],
/// when given; else the newest. Refused when the galley has no round, when [round] is not a
/// finished one, and when no round names [feature]: a listing of the wrong round would read as
/// the right one.
Future<int> roundFor(Galley galley, {int? round, String? feature}) async {
  final numbers = await galley.rounds();
  if (numbers.isEmpty) throw const Refused.missing('the galley has no finished round yet');
  if (round != null) {
    if (feature != null) throw const Refused.invalid('give a round or a feature, not both');
    if (!numbers.contains(round)) {
      throw Refused.missing('round $round is not a finished round; the newest is ${numbers.last}');
    }
    return round;
  }
  if (feature == null) return numbers.last;
  final seen = <String>{};
  for (final n in numbers.reversed) {
    final RoundFeature? f = await galley.feature(n);
    if (f?.name == feature) return n;
    if (f != null) seen.add(f.name);
  }
  throw Refused.missing(
    'no round names the feature "$feature"'
    '${seen.isEmpty ? '' : '; rounds name ${(seen.toList()..sort()).join(', ')}'}',
  );
}

/// Every frame of round [n], in the round's order: its key, status, the image to open (named by
/// [image], or null for a frame with none), whether it has a widget tree, and its record as the
/// round keeps it (open round format § 2).
///
/// With [image] null, no frame's image is named, and [imagesUnnamed] says why under `images`:
/// on a server, naming one is fetching it, and a round of 900 frames is 900 fetches to list it.
/// Rejected: naming them as URLs, which an agent cannot open without the user's token; and
/// leaving the key out unexplained, which reads as frames with no image.
Future<JsonMap> framesListed(
  Galley galley,
  int n, {
  required ImageNamer? image,
  String? imagesUnnamed,
}) async => {
  'round': n,
  ...await roundFramesListed(
    await galley.round(n),
    image: image == null ? null : (path) => image(n, path),
    imagesUnnamed: imagesUnnamed,
  ),
};

/// [framesListed] of a round already read, which need not be one of a galley's: a producer's
/// render not yet adopted, read where it was staged (`galley frames --dir`). Without `round`:
/// the caller says what the round is. [image] names a file of it by its path in the round.
Future<JsonMap> roundFramesListed(
  StoredRound stored, {
  required FutureOr<String> Function(String path)? image,
  String? imagesUnnamed,
}) async {
  if ((image == null) == (imagesUnnamed == null)) {
    throw ArgumentError('name the images, or say why they are not named, not both or neither');
  }
  return {
    'feature': stored.feature?.toJson(),
    'images': ?imagesUnnamed,
    'frames': [
      for (final f in stored.frames)
        {
          'key': '${f.record.key}',
          'status': f.record.status.name,
          if (image != null)
            'image': switch (f.record.image) {
              final path? => await image(path),
              null => null,
            },
          'tree': f.tree != null,
          'record': f.record.toJson(),
        },
    ],
  };
}

/// Frame [key]'s widget tree in round [n]: every node with its index path written as `mark
/// --node` takes it, and the scale between the tree's logical pixels and the image's.
///
/// With [at], the nodes whose box holds that point, deepest first, as the canvas offers them
/// under a click ([FrameTree.allAt]). An agent looking at the image finds a point there; this
/// says what is under it, and `mark --node` pins to it.
///
/// Refused when the round has no such frame, or the frame no tree: an empty list would read as
/// a screen with nothing on it.
Future<JsonMap> treeListed(
  Galley galley,
  int n,
  FrameKey key, {
  required ImageNamer image,
  ({double x, double y})? at,
}) async => {
  'round': n,
  ...await roundTreeListed(
    await galley.round(n),
    key,
    of: 'round $n',
    image: (path) => image(n, path),
    at: at,
  ),
};

/// [treeListed] of a round already read, as [roundFramesListed] is: [of] names the round in a
/// refusal.
Future<JsonMap> roundTreeListed(
  StoredRound stored,
  FrameKey key, {
  required String of,
  required FutureOr<String> Function(String path) image,
  ({double x, double y})? at,
}) async {
  final frame = stored.round.frame(key);
  if (frame == null) throw Refused.missing('$of has no frame $key');
  final tree = frame.tree;
  if (tree == null) {
    throw Refused.missing(
      'frame $key of $of has no widget tree'
      '${frame.record.errors.isEmpty ? '' : ': it is an error frame'}',
    );
  }
  final device = frame.record.device;
  JsonMap node(WidgetNode w) => {'node': w.indexPath.join('.'), ...w.toJson()};
  return {
    'frame': '$key',
    'image': switch (frame.record.image) {
      final path? => await image(path),
      null => null,
    },
    // Rects are in logical pixels; the image is in physical ones, this many to each.
    'pixel_ratio': device.pixelRatio,
    'bounds': tree.bounds.toJson(),
    if (at case (:final x, :final y)) 'at': [for (final w in tree.allAt(x, y)) node(w)],
    'nodes': [for (final w in tree.nodes) node(w)],
  };
}
