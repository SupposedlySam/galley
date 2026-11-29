import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:galley_core/galley_core.dart';
import 'package:galley_server/galley_server.dart';

final home = FrameKey({'screen': 'home'});

/// One finished round of one frame, `home`, with a tree of a root and a button, and its image.
Map<String, List<int>> roundFiles({String note = ''}) {
  final tree = FrameTree(
    bounds: const LogicalRect(0, 0, 400, 800),
    nodes: [
      WidgetNode(indexPath: const [], type: 'App', rect: const LogicalRect(0, 0, 400, 800)),
      WidgetNode(
        indexPath: const [0],
        type: 'FilledButton',
        rect: const LogicalRect(10, 10, 100, 40),
      ),
    ],
  );
  final record = FrameRecord(
    key: home,
    scenario: 'base',
    uri: Uri.parse('/home'),
    landing: LandedAt(Uri.parse('/home')),
    status: FrameStatus.rendered,
    device: DeviceProfile.pixel7,
    essential: true,
    errors: const [],
    tree: 'trees/0.json',
  ).toJson()..['image'] = 'frames/0.png';
  List<int> j(Object? o) => utf8.encode(jsonEncode(o));
  return {
    'index.json': j(RoundManifest(frames: ['records/0.json'], planned: 1).toJson()),
    'records/0.json': j(record),
    'trees/0.json': j(tree.toJson()),
    'frames/0.png': [1, 2, 3, ...utf8.encode(note)],
  };
}

/// [content] as a push sends it: its frames, its files, and the round read from them.
Future<({List<FrameKey> frames, List<PushFile> files, Round round})> pushable(
  Map<String, List<int>> content,
) async {
  final stored = await StoredRound.read(
    MemoryRoundFiles({
      for (final MapEntry(:key, :value) in content.entries)
        if (key.endsWith('.json')) key: jsonDecode(utf8.decode(value)),
    }),
  );
  return (
    frames: [for (final f in stored.frames) f.record.key],
    files: [
      for (final MapEntry(:key, :value) in content.entries)
        PushFile(
          path: key,
          sha256: '${sha256.convert(value)}',
          size: value.length,
          read: () async => Uint8List.fromList(value),
        ),
    ],
    round: stored.round,
  );
}
