import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley_web/src/board_view.dart';
import 'package:galley_web/src/canvas_view.dart';
import 'package:galley_web/src/composer.dart';
import 'package:galley_web/src/frame_tile.dart';
import 'package:galley_web/src/pointer_navigation.dart';
import 'package:material_ui/material_ui.dart';

import 'canvas_widget_test.dart' show apiOf, boardOf, clickButton, pumpCanvas, showFrame;
import 'support.dart';

// Figma's pointer navigation (DESIGN D20), asserted as the view it leaves: by how far it moved,
// and which scene point is under the pointer, not only that it moved.

void expectMoved(Offset actual, Offset expected, {String? reason}) {
  expect((actual - expected).distance, closeTo(0, 1e-6), reason: '$reason: moved $actual');
}

void main() {
  group('the arithmetic', () {
    test('a wheel pans against its turn, Shift turns the vertical across', () {
      expect(wheelPan(const Offset(0, 40), shift: false), const Offset(0, -40));
      expect(wheelPan(const Offset(15, 40), shift: false), const Offset(-15, -40));
      expect(wheelPan(const Offset(0, 40), shift: true), const Offset(-40, 0));
      expect(wheelPan(const Offset(40, 0), shift: true), const Offset(-40, 0), reason: 'macOS');
      expect(wheelPan(const Offset(10, 30), shift: true), const Offset(-40, 0));
    });

    test('a pan is in screen pixels at any zoom', () {
      final m = Matrix4.identity()..scaleByDouble(0.1, 0.1, 0.1, 1);
      final moved = panned(m, const Offset(30, 20)).getTranslation();
      expect((moved.x, moved.y), (30.0, 20.0));
      expect(panned(m, const Offset(30, 20)).getMaxScaleOnAxis(), closeTo(0.1, 1e-12));
    });

    test('a zoom keeps its focal point still, scales z too, and stays in limits', () {
      final m = Matrix4.identity()
        ..translateByDouble(40, 70, 0, 1)
        ..scaleByDouble(0.5, 0.5, 0.5, 1);
      const focal = Offset(300, 200);
      final z = zoomedAt(m, focal, 2, min: 0.01, max: 6);
      expect(z.getMaxScaleOnAxis(), closeTo(1, 1e-12));
      expect(z.getColumn(2).z, closeTo(1, 1e-12));
      Offset scene(Matrix4 a) => MatrixUtils.transformPoint(Matrix4.inverted(a), focal);
      expect((scene(z) - scene(m)).distance, closeTo(0, 1e-9));
      expect(zoomedAt(m, focal, 100, min: 0.01, max: 6).getMaxScaleOnAxis(), closeTo(6, 1e-12));
      expect(zoomedAt(m, focal, 1e-9, min: 0.01, max: 6).getMaxScaleOnAxis(), closeTo(0.01, 1e-12));
    });
  });

  group('on the board', () {
    late BoardViewState board;
    late TransformationController view;
    late Offset at, boardTopLeft;
    final mouse = TestPointer(1, PointerDeviceKind.mouse);

    Future<void> open(WidgetTester tester) async {
      await pumpCanvas(tester, apiOf());
      board = boardOf(tester);
      view = tester
          .widget<InteractiveViewer>(find.byType(InteractiveViewer))
          .transformationController!;
      // Off the middle: a zoom about the middle would look right for the wrong reason.
      boardTopLeft = tester.getTopLeft(find.byType(BoardView));
      at = boardTopLeft + const Offset(300, 170);
    }

    Future<void> wheel(WidgetTester tester, Offset delta) async {
      await tester.sendEventToBinding(mouse.hover(at));
      await tester.sendEventToBinding(mouse.scroll(delta));
      await tester.pump();
    }

    // [p] is a point of the screen; the board's own space starts under the toolbar.
    Offset sceneAt(Offset p) =>
        MatrixUtils.transformPoint(Matrix4.inverted(view.value), p - boardTopLeft);
    Offset shift() => Offset(view.value.getTranslation().x, view.value.getTranslation().y);
    CanvasView viewOf(WidgetTester tester) => tester.widget<BoardView>(find.byType(BoardView)).view;

    testWidgets('the wheel pans up and down, by the turn, and does not zoom', (tester) async {
      await open(tester);
      final (scale, was) = (board.scale, shift());

      await wheel(tester, const Offset(0, 40));
      expectMoved(shift() - was, const Offset(0, -40));
      await wheel(tester, const Offset(0, -100));
      expectMoved(shift() - was, const Offset(0, 60));
      expect(board.scale, scale);
    });

    testWidgets('Shift and the wheel pan left and right, from a vertical or a sideways turn', (
      tester,
    ) async {
      await open(tester);
      final (scale, was) = (board.scale, shift());
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);

      await wheel(tester, const Offset(0, 40));
      expectMoved(shift() - was, const Offset(-40, 0), reason: 'Windows, Linux: the vertical turn');
      await wheel(tester, const Offset(25, 0));
      expectMoved(shift() - was, const Offset(-65, 0), reason: 'macOS: the sideways turn it sends');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);

      expect(board.scale, scale);
    });

    testWidgets('a sideways turn pans across without Shift', (tester) async {
      await open(tester);
      final was = shift();

      await wheel(tester, const Offset(30, 0));

      expectMoved(shift() - was, const Offset(-30, 0));
    });

    for (final key in [LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.controlLeft]) {
      testWidgets('${key.keyLabel} and the wheel zoom about the pointer, and do not pan', (
        tester,
      ) async {
        await open(tester);
        final (scale, under) = (board.scale, sceneAt(at));
        await tester.sendKeyDownEvent(key);

        await wheel(tester, const Offset(0, -100));
        await tester.sendKeyUpEvent(key);

        expect(board.scale, closeTo(scale * math.exp(0.5), 1e-9));
        expect((sceneAt(at) - under).distance, closeTo(0, 1e-6), reason: 'the pointer holds');
      });
    }

    testWidgets('the zoom of the wheel stops at the limits', (tester) async {
      await open(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);

      await wheel(tester, const Offset(0, -100000));
      expect(board.scale, BoardViewState.maxScale);
      await wheel(tester, const Offset(0, 100000));
      expect(board.scale, BoardViewState.minScale);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    });

    testWidgets('a browser pinch (a scale signal) zooms about the pointer', (tester) async {
      await open(tester);
      final (scale, under) = (board.scale, sceneAt(at));

      await tester.sendEventToBinding(mouse.hover(at));
      await tester.sendEventToBinding(PointerScaleEvent(position: at, scale: 1.5));
      await tester.pump();

      expect(board.scale, closeTo(scale * 1.5, 1e-9));
      expect((sceneAt(at) - under).distance, closeTo(0, 1e-6));
    });

    testWidgets("a trackpad's two-finger drag pans in any direction, by the drag", (tester) async {
      await open(tester);
      final (scale, was) = (board.scale, shift());
      final pad = TestPointer(2, PointerDeviceKind.trackpad);

      await tester.sendEventToBinding(pad.panZoomStart(at));
      await tester.sendEventToBinding(pad.panZoomUpdate(at, pan: const Offset(30, -20)));
      await tester.sendEventToBinding(pad.panZoomUpdate(at, pan: const Offset(-10, 45)));
      await tester.sendEventToBinding(pad.panZoomEnd());
      await tester.pump();

      expectMoved(shift() - was, const Offset(-10, 45), reason: 'the whole drag, once');
      expect(board.scale, scale);
    });

    testWidgets("a trackpad's pinch zooms about the fingers, once, by its scale", (tester) async {
      await open(tester);
      final (scale, under) = (board.scale, sceneAt(at));
      final pad = TestPointer(2, PointerDeviceKind.trackpad);

      await tester.sendEventToBinding(pad.panZoomStart(at));
      await tester.sendEventToBinding(pad.panZoomUpdate(at, scale: 1.2));
      await tester.sendEventToBinding(pad.panZoomUpdate(at, scale: 1.5));
      await tester.sendEventToBinding(pad.panZoomEnd());
      await tester.pump();

      expect(board.scale, closeTo(scale * 1.5, 1e-6));
      expect((sceneAt(at) - under).distance, closeTo(0, 1e-3), reason: 'the fingers hold');
    });

    testWidgets('a pinch that also drags carries what is under the fingers with them', (
      tester,
    ) async {
      await open(tester);
      final (scale, under) = (board.scale, sceneAt(at));
      final pad = TestPointer(2, PointerDeviceKind.trackpad);

      await tester.sendEventToBinding(pad.panZoomStart(at));
      await tester.sendEventToBinding(pad.panZoomUpdate(at, pan: const Offset(20, 10), scale: 1.5));
      await tester.sendEventToBinding(pad.panZoomEnd());
      await tester.pump();

      expect(board.scale, closeTo(scale * 1.5, 1e-6));
      const moved = Offset(20, 10);
      expect((sceneAt(at + moved) - under).distance, closeTo(0, 1e-3));
    });

    testWidgets('a drag pans with the Move tool, and Space makes no difference to that', (
      tester,
    ) async {
      await open(tester);
      final was = shift();

      await tester.dragFrom(at, const Offset(50, 30));
      expectMoved(shift() - was, const Offset(50, 30));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      await tester.dragFrom(at, const Offset(-20, 10));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);

      expectMoved(shift() - was, const Offset(30, 40));
    });

    group('with Space held', () {
      testWidgets('a drag with the Comment tool pans, and comments nothing', (tester) async {
        await open(tester);
        await showFrame(tester, keyOf('home', pixel7));
        final onFrame = tester.getTopLeft(find.byType(FrameTile).first) + const Offset(210, 340);
        // A drag that starts on a frame gives up the pointer's slop to the frame's own tap
        // before it pans, so the measure is what the Move tool's drag of the same frame moves.
        var was = shift();
        await tester.dragFrom(onFrame, const Offset(60, 25));
        final plain = shift() - was;
        expect(plain.dx, greaterThan(30), reason: 'it did pan');
        expect(plain.dy, greaterThan(10));
        await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
        was = shift();

        await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
        expect(viewOf(tester).panHeld, isTrue);
        await tester.dragFrom(onFrame + plain, const Offset(60, 25));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
        await tester.pump();

        expectMoved(shift() - was, plain, reason: 'as far as with the Move tool');
        expect(find.byType(Composer), findsNothing);
        expect(viewOf(tester).panHeld, isFalse, reason: 'let go');
        expect(viewOf(tester).tool, CanvasTool.comment, reason: 'the tool is still in hand');
      });

      testWidgets('a click with the Comment tool marks nothing, and marks once Space is let go', (
        tester,
      ) async {
        await open(tester);
        await showFrame(tester, keyOf('home', pixel7));
        await tester.sendKeyEvent(LogicalKeyboardKey.keyC);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
        await clickButton(tester);
        expect(find.byType(Composer), findsNothing);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
        await clickButton(tester);

        expect(find.byType(Composer), findsOneWidget);
      });

      testWidgets('a space typed in the note is a space, not a pan', (tester) async {
        await open(tester);
        await showFrame(tester, keyOf('home', pixel7));
        await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
        await clickButton(tester);
        await tester.showKeyboard(find.widgetWithText(TextField, 'Add a comment'));

        await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
        expect(viewOf(tester).panHeld, isFalse);
        await tester.enterText(find.byType(TextField), 'a b');
        await tester.sendKeyUpEvent(LogicalKeyboardKey.space);

        expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'a b');
        // Still the Comment tool's: a click on the frame places a comment.
        await clickButton(tester);
        expect(find.byType(Composer), findsOneWidget);
      });
    });

    testWidgets('a click with the Comment tool still marks, with no Space and no wheel', (
      tester,
    ) async {
      await open(tester);
      await showFrame(tester, keyOf('home', pixel7));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);

      await clickButton(tester);

      expect(find.byType(Composer), findsOneWidget);
    });
  });
}
