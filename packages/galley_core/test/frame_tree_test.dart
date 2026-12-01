import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

import 'trees.dart';

void main() {
  group('validation', () {
    for (final (name, nodes) in <(String, List<WidgetNode>)>[
      (
        'no root first',
        [
          node([0], 'A'),
        ],
      ),
      ('a second root', [root, node([], 'B')]),
      (
        'a repeated path',
        [
          root,
          node([0], 'A'),
          node([0], 'B'),
        ],
      ),
      (
        'a child before its parent',
        [
          root,
          node([0, 0], 'A'),
          node([0], 'B'),
        ],
      ),
    ]) {
      test('refuses $name', () => expect(() => tree(nodes), throwsArgumentError));
    }

    test('json turns a broken tree into a FormatException', () {
      final json = tree([root]).toJson()
        ..['nodes'] = [
          root.toJson(),
          node([3, 1], 'Orphan').toJson(),
        ];
      expect(() => FrameTree.fromJson(json, 'tree'), throwsFormatException);
    });
  });

  test('round-trips through json', () {
    final t = tree([
      root,
      node([0], 'Column', rect: const LogicalRect(0, 0, 400, 300)),
      node([0, 0], 'Text', key: 'title', label: 'Title', at: loc(4, 7)),
      node(
        [0, 1],
        'Card',
        rect: const LogicalRect(0, 250, 400, 100),
        visible: const LogicalRect(0, 250, 400, 50),
      ),
    ]);
    final back = FrameTree.fromJson(t.toJson(), 'tree');
    expect(back.toJson(), t.toJson());
    expect(back.at([0, 0])?.key, 'title');
    expect(back.at([9]), isNull);
    expect(back.at([0, 1])?.visible, const LogicalRect(0, 250, 400, 50));
    expect(back.at([0, 0])?.visible, isNull, reason: 'a node no ancestor clips has no visible');
  });

  group('deepestAt', () {
    final t = tree([
      root,
      node([0], 'Card', rect: const LogicalRect(0, 0, 200, 100)),
      node([0, 0], 'Text', rect: const LogicalRect(10, 10, 50, 20)),
      // Painted after [0, 0], overlapping it: it is on top.
      node([0, 1], 'Badge', rect: const LogicalRect(40, 10, 30, 20)),
    ]);

    test('picks the deepest node', () => expect(t.deepestAt(15, 15)?.type, 'Text'));
    test('among equals, the one painted last', () => expect(t.deepestAt(45, 15)?.type, 'Badge'));
    test('falls back to the ancestor', () => expect(t.deepestAt(150, 50)?.type, 'Card'));
    test('right and bottom edges are outside', () {
      expect(t.deepestAt(200, 50)?.type, 'App');
      expect(t.deepestAt(500, 900), isNull);
    });
  });

  group('allAt', () {
    final t = tree([
      root,
      node([0], 'Card', rect: const LogicalRect(0, 0, 200, 100)),
      node([0, 0], 'Text', rect: const LogicalRect(10, 10, 50, 20)),
      node([0, 1], 'Badge', rect: const LogicalRect(40, 10, 30, 20)),
      // Overflows its parent: at (100, 150) it is there, and the Tile it belongs to is not.
      node([1], 'Tile', rect: const LogicalRect(0, 100, 50, 50)),
      node([1, 0], 'Shadow', rect: const LogicalRect(0, 100, 300, 100)),
    ]);
    List<String> at(double x, double y) => [for (final n in t.allAt(x, y)) n.type];

    test('every widget under the point, deepest first, the one on top first among equals', () {
      expect(at(45, 15), ['Badge', 'Text', 'Card', 'App']);
      expect(at(15, 15), ['Text', 'Card', 'App']);
    });
    test('not an ancestor the point is outside of', () {
      expect(at(100, 150), ['Shadow', 'App']);
    });
    test('its first is deepestAt, wherever the point is', () {
      for (final (x, y) in [(45.0, 15.0), (15.0, 15.0), (100.0, 150.0), (200.0, 50.0)]) {
        expect(t.allAt(x, y).first, same(t.deepestAt(x, y)), reason: '$x,$y');
      }
      expect(t.allAt(500, 900), isEmpty);
    });
  });

  // Observed on the first adopting app: a bar pinned below a scroll view, and the view's content
  // running on under the bar, clipped by the view. The content is deeper than the bar, so with
  // boxes alone a click on the bar's button found the content the reader could not see.
  group('a widget its ancestors clip', () {
    final t = tree([
      root,
      node([0], 'Scroll', rect: const LogicalRect(0, 0, 400, 500)),
      node(
        [0, 0],
        'Column',
        rect: const LogicalRect(0, 0, 400, 1200),
        visible: const LogicalRect(0, 0, 400, 500),
      ),
      node(
        [0, 0, 0],
        'Card',
        rect: const LogicalRect(0, 450, 400, 100),
        visible: const LogicalRect(0, 450, 400, 50),
      ),
      node(
        [0, 0, 0, 0],
        'Label',
        rect: const LogicalRect(10, 520, 100, 20),
        visible: const LogicalRect(10, 520, 0, 0),
      ),
      node([1], 'Bar', rect: const LogicalRect(0, 500, 400, 60)),
    ]);
    List<String> at(double x, double y) => [for (final n in t.allAt(x, y)) n.type];

    test('is not under a point its clip leaves out', () {
      expect(at(50, 530), ['Bar', 'App']);
      expect(t.deepestAt(50, 530)?.type, 'Bar');
    });
    test('is under a point inside what its clip leaves', () {
      expect(at(50, 470), ['Card', 'Column', 'Scroll', 'App']);
    });
    test('is not what drew a region its clip leaves out', () {
      expect(t.deepestContaining(const LogicalRect(10, 505, 20, 10))?.type, 'Bar');
      expect(t.deepestContaining(const LogicalRect(10, 455, 20, 10))?.type, 'Card');
    });
  });

  group('deepestContaining', () {
    final t = tree([
      root,
      node([0], 'Card', rect: const LogicalRect(0, 0, 200, 100)),
      node([0, 0], 'Text', rect: const LogicalRect(10, 10, 50, 20)),
      node([0, 1], 'Badge', rect: const LogicalRect(40, 10, 30, 20)),
    ]);

    test('the smallest widget holding all of the region', () {
      expect(t.deepestContaining(const LogicalRect(12, 12, 5, 5))?.type, 'Text');
    });
    test('a region over two siblings goes to their parent', () {
      expect(t.deepestContaining(const LogicalRect(12, 12, 50, 5))?.type, 'Card');
    });
    test('a region that sticks out of every widget but the root is the root', () {
      expect(t.deepestContaining(const LogicalRect(150, 50, 100, 10))?.type, 'App');
    });
    test('among equals, the one on top', () {
      expect(t.deepestContaining(const LogicalRect(45, 12, 5, 5))?.type, 'Badge');
    });
    test('a region outside the frame has no culprit', () {
      expect(t.deepestContaining(const LogicalRect(390, 790, 20, 20)), isNull);
    });
    test('edges count as inside: a region exactly the Text is the Text', () {
      expect(t.deepestContaining(const LogicalRect(10, 10, 50, 20))?.type, 'Text');
    });
  });
}
