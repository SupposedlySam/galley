import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:galley_core/galley_core.dart';
import 'package:galley_server/galley_server.dart';

final home = FrameKey({'screen': 'home'});

/// The frame of the sheet that home's guide button, built on [line], opens (DESIGN D23).
FrameKey guideSheet(int line) => home.withValue(FrameKey.afterAxis, 'line$line');

/// One finished round of one frame, `home`, with a tree of a root and a button, and its image.
/// With [guideLine], also the sheet a guide button built on that line opens, sharing the tree.
Map<String, List<int>> roundFiles({String note = '', int? guideLine}) {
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
    if (guideLine case final line?)
      'records/1.json': j(
        FrameRecord(
          key: guideSheet(line),
          scenario: 'base',
          uri: Uri.parse('/home'),
          landing: LandedAt(Uri.parse('/home')),
          status: FrameStatus.rendered,
          device: DeviceProfile.pixel7,
          essential: true,
          errors: const [],
          tree: 'trees/0.json',
          after: Hotspot(
            id: 'lib/home.dart:$line:5#0',
            rect: const LogicalRect(10, 60, 100, 40),
            label: 'Size guide',
            leads: ChangesHere.captured('line$line'),
          ),
        ).toJson(),
      ),
    'index.json': j(
      RoundManifest(
        frames: ['records/0.json', if (guideLine != null) 'records/1.json'],
        planned: guideLine == null ? 1 : 2,
      ).toJson(),
    ),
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
