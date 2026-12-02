import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/capture.dart';
import 'package:galley_core/galley_core.dart';

import 'support/toy_app.dart';
import 'toy_host.dart';

void main() {
  group('TreeRecorder: what of a widget can be seen', () {
    late FrameTree tree;
    WidgetNode keyed(String key) => tree.nodes.singleWhere((n) => n.key == "[<'$key'>]");

    Future<void> record(WidgetTester tester) async {
      await tester.pumpWidget(const ClippedScreen());
      tree = TreeRecorder(packageRoot: packageRoot(), sourceRoots: ['test/support']).record(tester);
    }

    testWidgets('a widget a scroll view clips keeps its box, and records the part seen', (
      tester,
    ) async {
      await record(tester);
      final height = tree.bounds.height;
      final under = keyed('runs under');
      expect(under.rect, LogicalRect(0, 100, tree.bounds.width, 2000));
      expect(under.visible, LogicalRect(0, 100, tree.bounds.width, height - 60 - 100));
    });

    testWidgets('a widget the clip leaves out entirely is seen nowhere', (tester) async {
      await record(tester);
      final below = keyed('below');
      expect(below.visible, isNotNull);
      expect(below.visible!.width * below.visible!.height, 0);
    });

    testWidgets('a widget no clip cuts records no visible: inside the view, outside it, and '
        'poking out through a stack that does not clip', (tester) async {
      await record(tester);
      expect(
        [
          for (final k in ['top', 'bar', 'pokes up']) keyed(k).visible,
        ],
        [null, null, null],
      );
      // The population: the frame has clipped widgets, so the nulls above are not a recorder
      // that records none.
      expect(tree.nodes.where((n) => n.visible != null), isNotEmpty);
    });

    testWidgets('a click on the bar finds the bar, not the deeper content under it', (
      tester,
    ) async {
      await record(tester);
      final keys = [for (final n in tree.allAt(400, keyed('bar').rect.top + 50)) n.key];
      expect(keys, contains("[<'bar'>]"));
      expect(keys, isNot(contains("[<'runs under'>]")));
      expect(tree.deepestAt(400, 300)?.key, "[<'runs under'>]");
      expect(tree.deepestAt(10, keyed('bar').rect.top - 10)?.key, "[<'pokes up'>]");
    });
  });

  group('ScreenPixels: what a follow compares (DESIGN D29)', () {
    ScreenPixels screen(List<int> bytes, {int width = 2, int height = 1, int offset = 0}) {
      final buffer = Uint8List(offset + bytes.length)..setAll(offset, bytes);
      return ScreenPixels(
        width: width,
        height: height,
        rgba: Uint8List.view(buffer.buffer, offset, bytes.length),
      );
    }

    final pixels = [1, 2, 3, 255, 4, 5, 6, 255];

    test('the same pixels are the same, however their bytes lie in memory', () {
      expect(screen(pixels).sameAs(screen([...pixels])), isTrue);
      expect(screen(pixels).sameAs(screen(pixels, offset: 1)), isTrue);
    });

    test('one byte different, aligned or not, is a different screen', () {
      for (var i = 0; i < pixels.length; i++) {
        final changed = [...pixels]..[i] ^= 1;
        expect(screen(pixels).sameAs(screen(changed)), isFalse, reason: 'byte $i');
        expect(screen(pixels, offset: 1).sameAs(screen(changed, offset: 1)), isFalse);
      }
    });

    test('the same bytes at another size are another screen', () {
      expect(screen(pixels).sameAs(screen(pixels, width: 1, height: 2)), isFalse);
    });
  });
}
