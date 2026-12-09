import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley_core/galley_core.dart';
import 'package:galley_web/src/app.dart';
import 'package:galley_web/src/board.dart';
import 'package:galley_web/src/board_view.dart';
import 'package:galley_web/src/canvas_model.dart';
import 'package:galley_web/src/compare.dart';
import 'package:galley_web/src/composer.dart';
import 'package:galley_web/src/frame_images.dart';
import 'package:galley_web/src/frame_tile.dart';
import 'package:galley_web/src/marks.dart';
import 'package:galley_web/src/page_address.dart';
import 'package:galley_web/src/preview.dart';
import 'package:galley_web/src/side_panel.dart';
import 'package:galley_web/src/toolbar.dart';
import 'package:galley_web/src/widget_choice.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

/// Four flows, one frame each: a board 4,776 pixels tall, which fits the 1,000-pixel board
/// at about 20%, well under [BoardViewState.thumbnailBelow].
final _keys = [
  for (final s in ['home', 'items', 'cart', 'me']) keyOf(s, pixel7),
];
final _home = _keys.first;

/// The canvas over [api], as [reviewer], loaded, with a board of [board] (1,600 × 1,000 unless
/// said) under the toolbar.
Future<CanvasModel> pumpCanvas(
  WidgetTester tester,
  FakeGalley api, {
  String reviewer = 'Owner',
  Size board = const Size(1600, 1000),
  PageAddress? address,
  SignedIn? signedIn,
}) async {
  tester.view
    ..physicalSize = Size(board.width, board.height + CanvasToolbar.height)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  DateTime now() => DateTime.utc(2026, 11, 26);
  final model = signedIn == null
      ? CanvasModel(api, reviewer: reviewer, now: now)
      : CanvasModel.signedIn(api, signedIn, now: now);
  await tester.pumpWidget(
    GalleyCanvasApp(
      model: model,
      address: address ?? MemoryPageAddress(Uri.parse('http://galley.test/')),
    ),
  );
  await tester.pump();
  // The zoom readout follows a fit made during layout one frame late.
  await tester.pump();
  expect(model.state, isA<Shown>(), reason: 'the canvas loaded');
  return model;
}

FakeGalley apiOf([List<Mark> marks = const []]) {
  final api = FakeGalley(files: roundFiles(_keys));
  for (final m in marks) {
    api.seed(m);
  }
  return api;
}

BoardViewState boardOf(WidgetTester tester) => tester.state<BoardViewState>(find.byType(BoardView));

List<FrameTile> tiles(WidgetTester tester) =>
    tester.widgetList<FrameTile>(find.byType(FrameTile)).toList();

/// What [finder] finds on the board's frames and their pins, not in the side panel.
Finder onTiles(Finder finder) => find.descendant(
  of: find.byWidgetPredicate((w) => w is FrameTile || w is FramePins),
  matching: finder,
);

/// Moves the view to [key] at full size, as "Show on board" does.
Future<void> showFrame(WidgetTester tester, FrameKey key) async {
  boardOf(tester).showFrame(key);
  await tester.pump();
}

/// Presses [key], with Shift held when [shift].
Future<void> press(WidgetTester tester, LogicalKeyboardKey key, {bool shift = false}) async {
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pump();
}

/// Clicks the home frame's button, shown at full size: inside the tile's caption and bezel.
Future<void> clickButton(WidgetTester tester) async {
  final tile = tester.getTopLeft(find.byType(FrameTile).first);
  await tester.tapAt(tile + const Offset(Board.bezel + 205, Board.tileLabel + Board.bezel + 326));
  await tester.pump();
}

/// What the composer says the comment is on.
String composerOn(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const ValueKey('composer on'))).textSpan!.toPlainText();

/// Whether the toolbar's tool [name] is the one in hand.
bool toolOn(WidgetTester tester, String name) => tester
    .widget<IconButton>(
      find.descendant(of: find.byKey(ValueKey('tool $name')), matching: find.byType(IconButton)),
    )
    .isSelected!;

/// The keys of the comment cards listed, top to bottom.
List<String> listed(WidgetTester tester) => [
  for (final c in tester.widgetList<CommentCard>(find.byType(CommentCard)))
    (c.key! as ValueKey<String>).value,
];

void main() {
  final t = DateTime.utc(2026, 11, 26, 10);
  final answered = Answered(
    Answer.fixed(commit: 'abc1234'),
    by: 'Claude',
    at: t,
  );
  final resolved = [answered, Verified(by: 'Tester', at: t)];

  group('the board, fitted', () {
    testWidgets('draws every frame as a thumbnail, at the zoom it reports', (tester) async {
      await pumpCanvas(tester, apiOf());

      final board = boardOf(tester);
      final drawn = tiles(tester);
      // The fit: 0.95 of the board's height in the view (its width fits with room).
      expect(board.scale, closeTo(1000 / 4776 * 0.95, 1e-9));
      expect(drawn.map((t) => t.tile.frame.record.key), _keys, reason: 'every frame is in view');
      expect(drawn.map((t) => (t.scale, t.thumbnail)), [
        for (final _ in _keys) (board.scale, true),
      ]);
      expect(
        find.descendant(of: find.byKey(const ValueKey('zoom')), matching: find.text('20%')),
        findsOneWidget,
        reason: 'the toolbar reads the zoom the fit made',
      );
    });

    testWidgets("names each flow 14 pixels tall on screen, its label's bottom on its line", (
      tester,
    ) async {
      await pumpCanvas(tester, apiOf());
      final scale = boardOf(tester).scale;

      for (final (i, flow) in ['home', 'items', 'cart', 'me'].indexed) {
        final label = tester.widget<Text>(find.text(flow));
        expect(label.style!.fontSize! * scale, closeTo(14, 1e-9), reason: flow);
        // Its row's line, on screen: where the row's tiles start, less the column label.
        final tile = find.byType(FrameTile).at(i);
        final tilesTop = tester.getTopLeft(tile).dy;
        final line = tilesTop - Board.columnLabel * scale;
        expect(tester.getBottomLeft(find.text(flow)).dy, closeTo(line, 1), reason: flow);
      }
    });
  });

  testWidgets('a frame shown on the board is at full size, and no longer a thumbnail', (
    tester,
  ) async {
    await pumpCanvas(tester, apiOf());

    await showFrame(tester, _keys[2]);

    expect(boardOf(tester).scale, 1.0, reason: '952 of the 914 pixels fit, so it is not enlarged');
    final shown = tiles(tester).singleWhere((t) => t.tile.frame.record.key == _keys[2]);
    expect((shown.scale, shown.thumbnail), (1.0, false));
  });

  group('the zoom', () {
    testWidgets('steps about the middle on + and -, fits on Shift+1, and is 100% on Shift+0', (
      tester,
    ) async {
      await pumpCanvas(tester, apiOf());
      final board = boardOf(tester);
      final fitted = board.scale;

      await press(tester, LogicalKeyboardKey.equal);
      expect(board.scale, closeTo(fitted * 1.25, 1e-9));
      await press(tester, LogicalKeyboardKey.minus);
      await press(tester, LogicalKeyboardKey.minus);
      expect(board.scale, closeTo(fitted / 1.25, 1e-9));

      await press(tester, LogicalKeyboardKey.digit1, shift: true);
      expect(board.scale, closeTo(fitted, 1e-9));

      await press(tester, LogicalKeyboardKey.digit0, shift: true);
      await tester.pump();
      expect(board.scale, closeTo(1, 1e-9));
      expect(
        find.descendant(of: find.byKey(const ValueKey('zoom')), matching: find.text('100%')),
        findsOneWidget,
      );
    });

    // Observed on the first adopting app: fitted to the top left, a board wider than the view
    // is tall left the middle of the view empty, and four presses of + zoomed it out of view.
    testWidgets('fits the board centred, so + keeps the middle of the board in view', (
      tester,
    ) async {
      await pumpCanvas(tester, apiOf());
      final view = boardOf(tester).widget;
      final board = view.model.board ?? view.shown.board;
      Rect onScreen() => MatrixUtils.transformRect(
        view.transform.value,
        Rect.fromLTWH(0, 0, board.width, board.height),
      );
      // The view's own middle: the side panel takes the rest of the window.
      final middle = tester.getSize(find.byType(BoardView)).center(Offset.zero);

      final fitted = onScreen();
      expect(fitted.center.dx, closeTo(middle.dx, 1e-6), reason: 'as far from left as right');
      expect(fitted.center.dy, closeTo(middle.dy, 1e-6), reason: 'as far from top as bottom');
      expect(
        fitted.width,
        lessThan(middle.dx),
        reason: 'the population: a board narrower than the view, which the fit did move',
      );
      expect(fitted.height, closeTo(950, 1e-6));

      for (var i = 0; i < 4; i++) {
        await press(tester, LogicalKeyboardKey.equal);
      }
      final zoomed = onScreen();
      expect(zoomed.width, closeTo(fitted.width * math.pow(1.25, 4), 1e-6));
      expect(zoomed.center.dx, closeTo(middle.dx, 1e-6), reason: 'the middle stays still');
      expect(zoomed.center.dy, closeTo(middle.dy, 1e-6), reason: 'the middle stays still');
    });

    testWidgets('is the toolbar\'s too: −, + and Fit', (tester) async {
      await pumpCanvas(tester, apiOf());
      final board = boardOf(tester);
      final fitted = board.scale;

      await tester.tap(find.byTooltip('Zoom in (+)'));
      await tester.pump();
      expect(board.scale, closeTo(fitted * 1.25, 1e-9));
      await tester.tap(find.byTooltip('Zoom to fit (Shift+1)'));
      await tester.pump();
      expect(board.scale, closeTo(fitted, 1e-9));
      await tester.tap(find.byTooltip('Zoom out (−)'));
      await tester.pump();
      expect(board.scale, closeTo(fitted / 1.25, 1e-9));
    });
  });

  group("a frame's caption and badge", () {
    testWidgets('count the comments still open, in red', (tester) async {
      await pumpCanvas(
        tester,
        apiOf([
          buttonMark('open', _home),
          buttonMark('answered', _home, history: [answered]),
          buttonMark('done', _home, history: resolved),
        ]),
      );
      final caption = find.ancestor(of: find.text('2'), matching: find.byType(Tooltip));

      expect(tester.widget<Tooltip>(caption).message, '2 open, 1 closed');
      expect(onTiles(find.byIcon(Icons.circle)), findsOneWidget);
      expect(find.text('2 open'), findsOneWidget, reason: 'the thumbnail badge');
    });

    testWidgets('show closed comments apart, and no badge, when nothing is open', (tester) async {
      await pumpCanvas(
        tester,
        apiOf([
          buttonMark('done', _home, history: resolved),
          buttonMark(
            'gone',
            _home,
            history: [Withdrawn('dupe', by: 'Tester', at: t)],
          ),
        ]),
      );

      final caption = find.ancestor(of: find.text('2'), matching: find.byType(Tooltip));
      expect(tester.widget<Tooltip>(caption).message, '0 open, 2 closed');
      expect(onTiles(find.byIcon(Icons.check_circle_outline)), findsOneWidget);
      expect(onTiles(find.byIcon(Icons.circle)), findsNothing);
      expect(onTiles(find.textContaining(' open')), findsNothing, reason: 'no badge');
      expect(find.text('Resolved 2'), findsOneWidget, reason: 'the list still has both');
    });

    // On the badge's size, not where it is drawn: the test font's glyphs are each a full em
    // wide, so its text wraps inside the frame capped or not, and a width check passed both.
    double badgeSize(WidgetTester tester) =>
        tester.widget<Text>(find.text('1 open')).style!.fontSize!;

    testWidgets('draw the badge 14 pixels tall on screen while that fits its frame', (
      tester,
    ) async {
      // A board that shows a frame at 30%: (48 + 0.3 × 914) pixels tall.
      await pumpCanvas(
        tester,
        apiOf([buttonMark('open', _home)]),
        board: const Size(1600, 48 + 0.3 * 914),
      );
      await showFrame(tester, _home);

      final shown = tiles(tester).singleWhere((t) => t.tile.frame.record.key == _home);
      expect(boardOf(tester).scale, closeTo(0.3, 1e-9));
      expect(shown.thumbnail, isTrue);
      expect(badgeSize(tester) * 0.3, closeTo(14, 1e-9));
    });

    testWidgets('cap the badge at a sixth of its frame when 14 pixels would not fit', (
      tester,
    ) async {
      await pumpCanvas(tester, apiOf([buttonMark('open', _home)]));

      expect(14 / boardOf(tester).scale, greaterThan(411 / 6), reason: 'the cap applies here');
      expect(badgeSize(tester), 411 / 6);
    });
  });

  group('zoomed out, a frame', () {
    for (final tool in ['move', 'comment']) {
      testWidgets('opens on a click with the $tool tool, and nothing is commented', (tester) async {
        final api = apiOf();
        await pumpCanvas(tester, api);
        expect(boardOf(tester).scale, lessThan(BoardViewState.thumbnailBelow));
        await tester.tap(find.byKey(ValueKey('tool $tool')));
        await tester.pump();

        await tester.tap(find.byType(FrameTile).first);
        await tester.pump();

        expect(find.byType(Composer), findsNothing);
        expect(api.marksById, isEmpty);
        expect(boardOf(tester).scale, 1.0, reason: 'shown as "Show on board" shows it');
        final home = tiles(tester).singleWhere((t) => t.tile.frame.record.key == _home);
        expect((home.thumbnail, home.markable), (false, true));
      });
    }

    testWidgets('is named across its top, whole on hover, and not once it is large', (
      tester,
    ) async {
      final model = await pumpCanvas(tester, apiOf());
      final board = (model.state as Shown).board;
      final names = [for (final k in _keys) board.nameOf(k)];
      expect(names.first, 'home · base · pixel-7');

      for (final name in names) {
        expect(onTiles(find.text(name)), findsOneWidget, reason: name);
        expect(find.byTooltip(name), findsOneWidget, reason: name);
      }
      expect(tiles(tester).map((t) => t.markable), everyElement(isFalse));

      await showFrame(tester, _home);
      expect(onTiles(find.text(names.first)), findsNothing);
      expect(find.byTooltip(names.first), findsNothing);
    });
  });

  group('commenting', () {
    final app = WidgetChoice.of([treeWithButton(pixel7).nodes[0]]).single.title;

    testWidgets('is not what a click does with the Move tool, which is in hand at first', (
      tester,
    ) async {
      final api = apiOf();
      await pumpCanvas(tester, api);
      await showFrame(tester, _home);
      expect((toolOn(tester, 'move'), toolOn(tester, 'comment')), (true, false));

      await clickButton(tester);

      expect(find.byType(Composer), findsNothing);
      expect(find.byKey(const ValueKey('draft pin')), findsNothing);
      expect(api.marksById, isEmpty);
    });

    testWidgets('with C, a click opens the composer at the pin, on the deepest widget', (
      tester,
    ) async {
      await pumpCanvas(tester, apiOf());
      await showFrame(tester, _home);

      await press(tester, LogicalKeyboardKey.keyC);
      expect(toolOn(tester, 'comment'), isTrue);
      await clickButton(tester);

      expect(composerOn(tester), 'On add · button', reason: 'led by what tells it apart');
      expect(onTiles(find.text('add · button')), findsOneWidget, reason: 'outlined on the frame');
      // Its name above its box, not over what it names.
      final tag = find.byKey(const ValueKey('tag above'));
      final box = find.ancestor(of: tag, matching: find.byType(Stack)).first;
      expect(tester.getRect(box).height, greaterThan(40), reason: 'the control: the button\'s box');
      expect(tester.getRect(tag).bottom, closeTo(tester.getRect(box).top, 0.5));
      expect(find.byKey(const ValueKey('tag inside')), findsNothing);
      final pin = tester.getCenter(find.byKey(const ValueKey('draft pin')));
      final composer = tester.getTopLeft(find.byType(Composer));
      expect(composer.dx, greaterThan(pin.dx), reason: 'beside the pin, not over it');
      expect((composer.dx - pin.dx), lessThan(Pin.size + 24), reason: 'and next to it');
      expect(find.byType(AlertDialog), findsNothing, reason: 'no dialog over the frame');
    });

    testWidgets('steps out to what is around the widget, and back in, outlining each', (
      tester,
    ) async {
      await pumpCanvas(tester, apiOf());
      await showFrame(tester, _home);
      await press(tester, LogicalKeyboardKey.keyC);
      await clickButton(tester);
      final inside = find.byTooltip('Select what is inside it');
      final around = find.byTooltip('Select what is around it');
      bool enabled(Finder f) =>
          tester
              .widget<IconButton>(find.ancestor(of: f, matching: find.byType(IconButton)).first)
              .onPressed !=
          null;
      expect((enabled(around), enabled(inside)), (true, false));

      await tester.tap(around);
      await tester.pump();
      expect(composerOn(tester), 'On $app');
      expect(onTiles(find.text(app)), findsOneWidget);
      expect(onTiles(find.text('add · button')), findsNothing);
      expect((enabled(around), enabled(inside)), (false, true));
      // The whole frame's widget has no room above it, so its name goes inside.
      expect(find.byKey(const ValueKey('tag inside')), findsOneWidget);
      expect(find.byKey(const ValueKey('tag above')), findsNothing);

      await tester.tap(inside);
      await tester.pump();
      expect(composerOn(tester), 'On add · button');
    });

    testWidgets('posts on Enter, on the widget chosen, and opens its thread', (tester) async {
      final api = apiOf();
      final model = await pumpCanvas(tester, api);
      await showFrame(tester, _home);
      await press(tester, LogicalKeyboardKey.keyC);
      await clickButton(tester);
      final note = find.widgetWithText(TextField, 'Add a comment');

      await tester.enterText(note, 'make it primary');
      await press(tester, LogicalKeyboardKey.enter, shift: true);
      expect(api.marksById, isEmpty, reason: 'Shift+Enter is a new line, not Post');

      await press(tester, LogicalKeyboardKey.enter);
      await tester.pump();

      final raised = api.marksById.values.single.$1;
      expect(
        (raised.anchor.type, raised.note, raised.by),
        ('FilledButton', 'make it primary', 'Owner'),
      );
      expect(model.selected, raised.id, reason: 'its thread is open');
      expect(find.byType(Composer), findsNothing);
      expect(toolOn(tester, 'comment'), isTrue, reason: 'the tool stays in hand for the next');
    });

    testWidgets('posts nothing empty: Post waits for a note', (tester) async {
      final api = apiOf();
      await pumpCanvas(tester, api);
      await showFrame(tester, _home);
      await press(tester, LogicalKeyboardKey.keyC);
      await clickButton(tester);
      final post = find.widgetWithText(FilledButton, 'Post');

      expect(tester.widget<FilledButton>(post).onPressed, isNull);
      await press(tester, LogicalKeyboardKey.enter);
      expect(api.marksById, isEmpty);
      await tester.enterText(find.widgetWithText(TextField, 'Add a comment'), '  ');
      await tester.pump();
      expect(tester.widget<FilledButton>(post).onPressed, isNull, reason: 'blank is empty');
    });

    testWidgets('drops the comment on Esc, then puts the tool down on a second', (tester) async {
      final api = apiOf();
      await pumpCanvas(tester, api);
      await showFrame(tester, _home);
      await press(tester, LogicalKeyboardKey.keyC);
      await clickButton(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Add a comment'), 'half a thought');

      await press(tester, LogicalKeyboardKey.escape);
      expect(find.byType(Composer), findsNothing);
      expect(find.byKey(const ValueKey('draft pin')), findsNothing);
      expect(toolOn(tester, 'comment'), isTrue, reason: 'one step back at a time');

      await press(tester, LogicalKeyboardKey.escape);
      expect(toolOn(tester, 'move'), isTrue);
      expect(api.marksById, isEmpty);
    });

    testWidgets('drops the comment when the Move tool is taken, and does not bring it back', (
      tester,
    ) async {
      final api = apiOf();
      await pumpCanvas(tester, api);
      await showFrame(tester, _home);
      await press(tester, LogicalKeyboardKey.keyC);
      await clickButton(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Add a comment'), 'half a thought');
      expect(find.byType(Composer), findsOneWidget, reason: 'the control: a comment is open');

      // The toolbar's button, as V is a letter while the field has the focus.
      await tester.tap(find.byKey(const ValueKey('tool move')));
      await tester.pump();
      expect(toolOn(tester, 'move'), isTrue);
      expect(find.byType(Composer), findsNothing);
      expect(find.byKey(const ValueKey('draft pin')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('tool comment')));
      await tester.pump();
      expect(find.byType(Composer), findsNothing, reason: 'the comment left was dropped');
      expect(api.marksById, isEmpty);
    });

    testWidgets('takes no shortcut while typing: a V or C is a letter', (tester) async {
      await pumpCanvas(tester, apiOf());
      await showFrame(tester, _home);
      await press(tester, LogicalKeyboardKey.keyC);
      await clickButton(tester);
      await tester.showKeyboard(find.widgetWithText(TextField, 'Add a comment'));

      await press(tester, LogicalKeyboardKey.keyV);
      await press(tester, LogicalKeyboardKey.keyC, shift: true);

      expect(toolOn(tester, 'comment'), isTrue, reason: 'V did not take the Move tool');
      expect(find.byType(Composer), findsOneWidget, reason: 'the comment was not dropped');
      expect(find.byKey(const ValueKey('draft pin')), findsOneWidget, reason: 'pins not hidden');
    });

    testWidgets('asks the name in the composer of someone who has not said it, and posts as it', (
      tester,
    ) async {
      final api = apiOf();
      final model = await pumpCanvas(tester, api, reviewer: '');
      await showFrame(tester, _home);
      await press(tester, LogicalKeyboardKey.keyC);
      await clickButton(tester);
      Finder inComposer(String text) => find.descendant(
        of: find.byType(Composer),
        matching: find.widgetWithText(TextField, text),
      );
      final post = find.widgetWithText(FilledButton, 'Post');

      await tester.enterText(inComposer('Add a comment'), 'make it primary');
      await tester.pump();
      expect(tester.widget<FilledButton>(post).onPressed, isNull, reason: 'no name yet');

      await tester.enterText(inComposer('Your name'), 'Rae');
      await tester.pump();
      await tester.tap(post);
      await tester.pump();
      await tester.pump();

      expect(api.marksById.values.single.$1.by, 'Rae');
      expect(model.reviewer, 'Rae');
      expect(api.opens, [(1, 'Rae')], reason: 'the name given is a visit, as on the toolbar');
      expect(find.widgetWithText(TextField, 'Your name'), findsNothing, reason: 'asked once');
    });

    testWidgets('says why a click on a frame with no widget tree comments on nothing', (
      tester,
    ) async {
      final files = roundFiles(_keys)..remove('trees/0.json');
      final api = FakeGalley(files: files);
      await pumpCanvas(tester, api);
      await showFrame(tester, _home);
      await press(tester, LogicalKeyboardKey.keyC);

      await clickButton(tester);

      expect(find.byType(Composer), findsNothing);
      expect(find.textContaining('no widget tree'), findsOneWidget);
    });
  });

  group('the pins', () {
    testWidgets('hide on Shift+C and come back, and the comments stay listed', (tester) async {
      await pumpCanvas(tester, apiOf([buttonMark('a', _home)]));
      expect(onTiles(find.byType(Pin)), findsOneWidget);

      await press(tester, LogicalKeyboardKey.keyC, shift: true);
      expect(onTiles(find.byType(Pin)), findsNothing);
      expect(listed(tester), ['a']);
      expect(toolOn(tester, 'move'), isTrue, reason: 'Shift+C is not C');

      await tester.tap(find.byTooltip('Show comments (Shift+C)'));
      await tester.pump();
      expect(onTiles(find.byType(Pin)), findsOneWidget);
    });

    testWidgets('of closed comments are not drawn until asked for, and are listed', (tester) async {
      await pumpCanvas(
        tester,
        apiOf([buttonMark('open', _home), buttonMark('done', _home, history: resolved)]),
      );
      List<String> drawn() => [
        for (final p in tester.widgetList<Pin>(onTiles(find.byType(Pin)))) p.mark.id,
      ];
      expect(drawn(), ['open']);

      await tester.tap(find.byKey(const ValueKey('show resolved')));
      await tester.pump();
      expect(drawn(), unorderedEquals(['open', 'done']));

      await tester.tap(find.byKey(const ValueKey('filter resolved')));
      await tester.pump();
      expect(listed(tester), ['done']);
    });

    testWidgets('are drawn whole, over every frame, at the overview zoom', (tester) async {
      // Fitted, a pin's 24 screen pixels are over a hundred of the frame's: the first adopter's
      // pin at a frame's top-left corner showed as a half circle, cut by the frame's screen.
      await pumpCanvas(tester, apiOf([buttonMark('a', _home)]));
      expect(boardOf(tester).scale, lessThan(BoardViewState.thumbnailBelow));
      final pin = onTiles(find.byType(PinDot));
      expect(pin, findsOneWidget);

      // Nothing between the pin and the board's zoom clips it.
      final clips = <String>[];
      for (RenderObject? r = tester.renderObject(pin); r is! RenderTransform; r = r.parent) {
        if (r == null) fail('the pin is not on the board');
        if (r is RenderClipRect ||
            r is RenderClipRRect ||
            r is RenderClipOval ||
            r is RenderClipPath ||
            (r is RenderStack && r.clipBehavior != Clip.none) ||
            (r is RenderFlex && r.clipBehavior != Clip.none)) {
          clips.add(r.runtimeType.toString());
        }
      }
      expect(clips, isEmpty);

      // And it is painted after every frame, so a neighbour drawn later cannot cover it.
      final order = tester.allElements.toList();
      final pinAt = order.indexOf(pin.evaluate().single);
      final framesAt = [for (final e in find.byType(FrameTile).evaluate()) order.indexOf(e)];
      expect(framesAt, hasLength(_keys.length));
      expect(framesAt.every((f) => f < pinAt), isTrue, reason: 'frames at $framesAt, pin $pinAt');
    });

    testWidgets('of a closed comment is drawn while its thread is open', (tester) async {
      final model = await pumpCanvas(tester, apiOf([buttonMark('done', _home, history: resolved)]));
      expect(onTiles(find.byType(Pin)), findsNothing);

      model.select('done');
      await tester.pump();
      expect(onTiles(find.byType(Pin)), findsOneWidget, reason: 'what is open is shown');
    });
  });

  group('the list', () {
    testWidgets('filters For you, Open, Resolved and All, each counted', (tester) async {
      await pumpCanvas(
        tester,
        apiOf([
          buttonMark('mine', _home, history: [answered]),
          buttonMark('theirs', _home, by: 'Sam', history: [answered]),
          buttonMark('open', _home, by: 'Sam'),
          buttonMark('done', _home, history: resolved),
        ]),
        reviewer: 'Tester',
        // Tall enough to build all four cards under the verdict bar: the list is lazy, and
        // what is asserted is which comments a filter lists, not how many fit.
        board: const Size(1600, 1200),
      );
      expect([
        for (final f in ['For you 1', 'Open 3', 'Resolved 1', 'All 4']) find.text(f).evaluate(),
      ], everyElement(hasLength(1)));
      expect(listed(tester), ['mine'], reason: 'For you, as something waits there');

      final expected = {
        'open': ['mine', 'theirs', 'open'],
        'resolved': ['done'],
        'all': ['mine', 'theirs', 'open', 'done'],
      };
      for (final MapEntry(key: f, value: ids) in expected.entries) {
        await tester.tap(find.byKey(ValueKey('filter $f')));
        await tester.pump();
        expect(listed(tester).toSet(), ids.toSet(), reason: f);
      }
    });

    testWidgets('opens on Open when nothing waits on the reviewer', (tester) async {
      await pumpCanvas(tester, apiOf([buttonMark('a', _home)]), reviewer: 'Tester');
      expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('filter open'))).selected, isTrue);
      expect(find.text('For you 0'), findsOneWidget);
      expect(listed(tester), ['a']);
    });

    testWidgets('names who said it, its status, and what it is on', (tester) async {
      await pumpCanvas(tester, apiOf([buttonMark('a', _home)]));
      final card = find.byKey(const ValueKey('a'));
      Finder inCard(Finder f) => find.descendant(of: card, matching: f);

      expect(inCard(find.textContaining('Tester  2026-11-26', findRichText: true)), findsOneWidget);
      expect(inCard(find.text('Open')), findsOneWidget, reason: 'its status chip');
      expect(inCard(find.text('home · base · pixel-7 · add · button')), findsOneWidget);
      expect(inCard(find.text('make it primary')), findsOneWidget);
      expect(inCard(find.byType(Avatar)), findsOneWidget);
    });
  });

  group('a thread', () {
    Future<FakeGalley> openThread(WidgetTester tester, Mark mark, {String as = 'Owner'}) async {
      final api = apiOf([mark]);
      await pumpCanvas(tester, api, reviewer: as);
      await tester.tap(find.byKey(const ValueKey('filter all')));
      await tester.pump();
      await tester.tap(find.byKey(ValueKey(mark.id)));
      await tester.pump();
      return api;
    }

    List<String> buttons(WidgetTester tester) => [
      for (final label in ['Resolve', 'Reopen', 'Withdraw'])
        // An ancestor of any button type: `find.byType` matches the exact type only.
        if (find
            .ancestor(
              of: find.text(label),
              matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
            )
            .evaluate()
            .isNotEmpty)
          label,
    ];

    group('pin again (DESIGN D24)', () {
      Future<(FakeGalley, CanvasModel)> openUnplaced(WidgetTester tester) async {
        final api = apiOf()..seed(buttonMark('off', _home), round: null);
        final model = await pumpCanvas(tester, api);
        await tester.tap(find.byKey(const ValueKey('filter all')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('off')));
        await tester.pump();
        return (api, model);
      }

      final pinAgain = find.widgetWithText(OutlinedButton, 'Pin again');
      final pinning = find.byKey(const ValueKey('pinning'));

      testWidgets('is offered on a comment that is not on the board, and not on one that is', (
        tester,
      ) async {
        await openUnplaced(tester);
        expect(find.textContaining('Not on the board: not placed in any round yet'), findsOne);
        expect(pinAgain, findsOneWidget);
      });

      testWidgets('is not offered on a comment drawn on the board', (tester) async {
        await openThread(tester, buttonMark('a', _home));
        expect(find.textContaining('Not on the board'), findsNothing, reason: 'the control');
        expect(pinAgain, findsNothing);
      });

      testWidgets('pins it on the widget clicked, on Enter, and draws it there', (tester) async {
        final (api, model) = await openUnplaced(tester);
        await tester.tap(pinAgain);
        await tester.pump();
        expect(pinning, findsOneWidget);
        expect(toolOn(tester, 'comment'), isTrue, reason: 'a pin is placed as a comment is');

        await showFrame(tester, _home);
        await clickButton(tester);
        expect(find.byKey(const ValueKey('composer pins')), findsOneWidget);
        expect(composerOn(tester), 'On add · button');
        expect(find.widgetWithText(TextField, 'Add a comment'), findsNothing, reason: 'no note');

        await press(tester, LogicalKeyboardKey.enter);
        await tester.pump();

        expect(api.recorded.map((r) => (r.$1, r.$2['event'], r.$2['frame'])), [
          ('off', 'repinned', '$_home'),
        ]);
        expect(api.marksById, hasLength(1), reason: 'no comment raised');
        expect(find.byType(Composer), findsNothing);
        expect(pinning, findsNothing);
        expect(pinAgain, findsNothing, reason: 'it is on the board now');
        expect(find.text('Owner pinned it again in round 1'), findsOneWidget);
        expect((model.state as Shown).pinnedOn(_home).map((m) => m.mark.id), ['off']);
        expect(model.selected, 'off', reason: 'its thread stays open');
      });

      testWidgets('stops on Esc, sending nothing, and the thread stays open', (tester) async {
        final (api, model) = await openUnplaced(tester);
        await tester.tap(pinAgain);
        await tester.pump();
        await showFrame(tester, _home);
        await clickButton(tester);

        await press(tester, LogicalKeyboardKey.escape);
        expect(find.byType(Composer), findsNothing, reason: 'the first Esc drops the pin');
        expect(pinning, findsOneWidget, reason: 'and the pinning goes on');
        await press(tester, LogicalKeyboardKey.escape);
        expect(pinning, findsNothing);
        expect(pinAgain, findsOneWidget);
        expect(model.selected, 'off');
        expect(api.recorded, isEmpty);
      });
    });

    testWidgets('of an answer offers its resolving or reopening', (tester) async {
      await openThread(tester, buttonMark('a', _home, history: [answered]));
      expect(buttons(tester), ['Resolve', 'Reopen']);
    });

    testWidgets("of one's own open comment offers only its withdrawal", (tester) async {
      await openThread(tester, buttonMark('a', _home, by: 'Owner'));
      expect(buttons(tester), ['Withdraw']);
    });

    testWidgets("asks why only once one's own comment is being withdrawn, and can keep it", (
      tester,
    ) async {
      final api = await openThread(tester, buttonMark('a', _home, by: 'Owner'));
      expect(find.byType(TextField), findsNothing, reason: 'no field under a comment just left');

      await tester.tap(find.text('Withdraw'));
      await tester.pump();
      expect(find.widgetWithText(TextField, 'Why withdraw it?'), findsOneWidget);
      expect(api.recorded, isEmpty, reason: 'choosing it records nothing');

      await tester.tap(find.text('Keep it'));
      await tester.pump();
      expect(find.byType(TextField), findsNothing);
      expect(api.recorded, isEmpty);

      await tester.tap(find.text('Withdraw'));
      await tester.pump();
      await tester.enterText(find.widgetWithText(TextField, 'Why withdraw it?'), 'a duplicate');
      await tester.tap(find.text('Withdraw'));
      await tester.pump();
      await tester.pump();
      expect(api.recorded.map((r) => r.$2['note']), ['a duplicate']);
      expect(api.marksById['a']!.$1.status, MarkStatus.withdrawn);
      expect(find.text('Keep it'), findsNothing);
    });

    testWidgets('of a comment waiting on the app offers nothing, and says so', (tester) async {
      await openThread(tester, buttonMark('a', _home));
      expect(buttons(tester), isEmpty);
      expect(find.textContaining('galley answer a'), findsOneWidget);
    });

    testWidgets('refuses a reopen with no reply, sending nothing, and records one with', (
      tester,
    ) async {
      final api = await openThread(tester, buttonMark('a', _home, history: [answered]));

      await tester.tap(find.text('Reopen'));
      await tester.pump();
      expect(find.text('a reopen must say what is still wrong'), findsOneWidget);
      expect(api.recorded, isEmpty);

      await tester.enterText(find.widgetWithText(TextField, 'Reply'), 'still small');
      await tester.tap(find.text('Reopen'));
      await tester.pump();
      await tester.pump();

      expect(api.recorded.map((r) => r.$2['note']), ['still small']);
      expect(api.marksById['a']!.$1.status, MarkStatus.reopened);
      expect(find.text('Owner reopened it'), findsOneWidget);
      expect(find.text('Reopened'), findsWidgets, reason: 'its status chip');
    });

    testWidgets('closes on Esc, back to the list', (tester) async {
      await openThread(tester, buttonMark('a', _home));
      expect(find.byTooltip('All comments'), findsOneWidget);

      await press(tester, LogicalKeyboardKey.escape);
      expect(find.byTooltip('All comments'), findsNothing);
      expect(listed(tester), ['a']);
    });
  });

  group('what waits on the reviewer', () {
    List<String> images(WidgetTester tester) => [
      for (final i in tester.widgetList<Image>(
        find.descendant(of: find.byType(Compare), matching: find.byType(Image)),
      ))
        '${(i.image as FrameImage).file.url}',
    ];

    Future<CanvasModel> openQueued(
      WidgetTester tester,
      FakeGalley api, {
      void Function()? before,
    }) async {
      final model = await pumpCanvas(tester, api, reviewer: 'Tester');
      before?.call();
      await tester.tap(find.byKey(const ValueKey('a')));
      await tester.pump();
      await tester.pump();
      return model;
    }

    testWidgets('is their answered comments, For you, each one tap from its thread', (
      tester,
    ) async {
      final api = apiOf([
        buttonMark('a', _home, history: [answered]),
        buttonMark('b', _home),
        buttonMark('c', _home, by: 'Sam', history: [answered]),
      ]);
      final model = await openQueued(
        tester,
        api,
        before: () {
          expect(find.text('For you 1'), findsOneWidget);
          expect(listed(tester), ['a'], reason: "not b, which is open, nor c, which is Sam's");
          expect(find.text('Claude: fixed in abc1234'), findsOneWidget);
        },
      );
      expect(model.selected, 'a');
      expect(find.byType(Compare), findsOneWidget);
    });

    testWidgets('names a commit short in the list, so the note shows, and whole in the thread', (
      tester,
    ) async {
      // Seen in a browser: a whole commit took the list's two lines and cut the note off.
      const commit = 'e01c053f7fe6896982f6792f6f54f4425fbe77df';
      final api = apiOf([
        buttonMark(
          'a',
          _home,
          history: [
            Answered(
              Answer.fixed(commit: commit, note: 'Padding raised to 16'),
              by: 'Claude',
              at: t,
            ),
          ],
        ),
      ]);
      await openQueued(
        tester,
        api,
        before: () =>
            expect(find.text('Claude: fixed in e01c053 · Padding raised to 16'), findsOneWidget),
      );
      expect(find.text('Claude answered: fixed in $commit'), findsOneWidget);
      expect(find.textContaining('fixed in e01c053 '), findsNothing, reason: 'the thread');
    });

    testWidgets('compares the widget in the round it was raised on with the round shown', (
      tester,
    ) async {
      final api = FakeGalley(
        roundsList: [1, 2],
        files: roundFiles(_keys, images: true),
        byRound: {1: roundFiles(_keys.reversed.toList(), images: true)},
      )..seed(buttonMark('a', _home, history: [answered]), round: 2, raisedOn: 1);
      await openQueued(tester, api);
      expect(find.text('As you marked it, round 1'), findsOneWidget);
      expect(find.text('Now, round 2'), findsOneWidget);
      // Home is the last frame of round 1 and the first of round 2: each side reads its own.
      expect(images(tester), [
        'http://galley.test/api/rounds/1/frames/3.png',
        'http://galley.test/api/rounds/2/frames/0.png',
      ]);
    });

    testWidgets('compares the frame a mark was raised on with the frame it is in now, when the '
        'tap it follows moved (DESIGN D23)', (tester) async {
      // The canvas reads the frame a mark is in from its placement, whatever moved it there.
      final raisedOn = keyOf('sheet', pixel7);
      final api = FakeGalley(
        roundsList: [1, 2],
        files: roundFiles(_keys, images: true),
        byRound: {
          1: roundFiles([raisedOn], images: true),
        },
      )..seed(buttonMark('a', raisedOn, history: [answered]), round: 2, raisedOn: 1, frame: _home);
      await openQueued(tester, api);
      expect(find.text('As you marked it, round 1'), findsOneWidget);
      expect(find.text('Now, round 2'), findsOneWidget);
      expect(find.textContaining('does not place it'), findsNothing);
      expect(
        find.textContaining(RegExp(r'^home\b.* · on ')),
        findsOneWidget,
        reason: 'named by where it is now',
      );
      expect(find.textContaining(RegExp(r'^sheet\b.* · on ')), findsNothing);
      expect(images(tester), [
        'http://galley.test/api/rounds/1/frames/0.png',
        'http://galley.test/api/rounds/2/frames/0.png',
      ], reason: 'the raised frame in round 1, and home, where it is now, in round 2');
    });

    testWidgets('says what it cannot show: no image, or no record of the round raised on', (
      tester,
    ) async {
      final api = apiOf([
        buttonMark('a', _home, history: [answered]),
      ]);
      api.raisedIn['a'] = null;
      await openQueued(tester, api);
      expect(find.text('As you marked it'), findsOneWidget);
      expect(find.textContaining('is not recorded'), findsOneWidget);
      expect(find.text('Now, round 1'), findsOneWidget);
      expect(find.text('no image was captured of this frame'), findsOneWidget);
      expect(images(tester), isEmpty);
    });
  });

  group('since your last visit', () {
    String digest(String c) => c * 64;
    final items = _keys[1];
    final away = keyOf('away', pixel7);

    /// Round 1 has home, items and away; round 2 has every [_keys] frame, items changed.
    FakeGalley visited() => FakeGalley(
      roundsList: [1, 2],
      byRound: {
        1: roundFiles(
          [_home, items, away],
          pixels: {_home: digest('a'), items: digest('b'), away: digest('c')},
        ),
        2: roundFiles(_keys, pixels: {for (final k in _keys) k: digest(k == items ? 'e' : 'a')}),
      },
    )..visits['Tester'] = Visit(1);

    testWidgets('lists the frames to look at again, counts the rest, and says so on the board', (
      tester,
    ) async {
      final api = visited();
      await pumpCanvas(tester, api, reviewer: 'Tester');
      await tester.pump();
      expect(api.opens, [(2, 'Tester')]);
      expect(find.text('Changes (3)'), findsOneWidget, reason: 'the tab counts what to look at');
      await tester.tap(find.byKey(const ValueKey('tab changes')));
      await tester.pump();
      expect(find.text('Since your last visit, round 1'), findsOneWidget);
      expect(
        find.text(
          '1 changed · 2 new · 1 gone · 0 not compared · 1 the same (1 by their pixels alone)',
        ),
        findsOneWidget,
      );
      final listed = [
        for (final t in tester.widgetList<ListTile>(
          find.descendant(of: find.byKey(const ValueKey('since')), matching: find.byType(ListTile)),
        ))
          ((t.title! as Text).data, (t.subtitle! as Text).data, t.onTap != null),
      ];
      expect(listed, [
        ('items · base · pixel-7', 'changed', true),
        ('cart · base · pixel-7', 'new', true),
        ('me · base · pixel-7', 'new', true),
        ('away · base · pixel-7', 'gone: not in this round', false),
      ]);
      expect(onTiles(find.text('changed')), findsOneWidget);
      expect(onTiles(find.text('new')), findsNWidgets(2));
      expect(find.byKey(ValueKey('since $_home')), findsNothing, reason: 'the same says nothing');

      // The list's entry: the thumbnail is named the same.
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('since')),
          matching: find.text('items · base · pixel-7'),
        ),
      );
      await tester.pump();
      expect(boardOf(tester).scale, closeTo(1, 0.01), reason: 'shown at full size');
    });

    testWidgets('says a change no pixel shows, and the frames the same by their pixels alone '
        '(DESIGN D37)', (tester) async {
      final api = FakeGalley(
        roundsList: [1, 2],
        byRound: {
          for (final n in [1, 2])
            n: roundFiles(
              [_home, items],
              pixels: {_home: digest('a'), items: digest('b')},
              // The home frame says something else to a screen reader in round 2; the items
              // frame of round 1 was packed before its semantics were kept.
              semantics: {_home: digest('$n'), if (n == 2) items: digest('3')},
            ),
        },
      )..visits['Tester'] = Visit(1);
      await pumpCanvas(tester, api, reviewer: 'Tester');
      await tester.pump();
      expect(find.text('Changes (1)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tab changes')));
      await tester.pump();
      expect(
        find.text(
          '1 changed (1 where no pixel shows) · 0 new · 0 gone · 0 not compared · '
          '1 the same (1 by their pixels alone)',
        ),
        findsOneWidget,
      );
      final listed = [
        for (final t in tester.widgetList<ListTile>(
          find.descendant(of: find.byKey(const ValueKey('since')), matching: find.byType(ListTile)),
        ))
          ((t.title! as Text).data, (t.subtitle! as Text).data),
      ];
      expect(listed, [
        (
          'home · base · pixel-7',
          'changed where no pixel shows: what a screen reader says or a tap finds on it differs '
              'from round 1',
        ),
      ]);
      expect(onTiles(find.text('changed unseen')), findsOneWidget);
      expect(onTiles(find.text('changed')), findsNothing);
    });

    testWidgets('a first visit says so, and a typed name is recorded on Enter, not as typed', (
      tester,
    ) async {
      final api = visited()..visits.clear();
      await pumpCanvas(tester, api, reviewer: '');
      await tester.tap(find.byKey(const ValueKey('tab changes')));
      await tester.pump();
      expect(find.textContaining('press Enter'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Your name'), 'Tes');
      await tester.enterText(find.widgetWithText(TextField, 'Your name'), 'Tester');
      await tester.pump();
      expect(api.opens, isEmpty, reason: 'no visit for a name half typed');

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(api.opens, [(2, 'Tester')]);
      expect(find.text('Your first visit: every frame is new to you.'), findsOneWidget);
      expect(find.byKey(const ValueKey('reviewer')), findsOneWidget, reason: 'named, not a field');
      expect(
        onTiles(find.text('new')),
        findsNothing,
        reason: 'no frame is badged on a first visit',
      );
    });

    testWidgets('that is not known says why, and shows no frame as changed or the same', (
      tester,
    ) async {
      final api = visited()..refuseOpened = const Refused.environment('connection refused');
      await pumpCanvas(tester, api, reviewer: 'Tester');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('tab changes')));
      await tester.pump();
      expect(
        find.text('Not known: connection refused. No frame is shown as changed or the same.'),
        findsOneWidget,
      );
      expect(onTiles(find.text('changed')), findsNothing);
    });
  });

  group('a comment that does not read', () {
    const why = 'u7, who wrote to mark m9, is not a member';

    testWidgets('is listed with why, above every filter\'s comments, and counted', (tester) async {
      double top(Finder f) => tester.getTopLeft(f).dy;
      final api = apiOf([
        buttonMark('a', _home, history: [answered]),
        buttonMark('b', _home),
      ])..damaged.addAll([const DamagedMark('m9', why), const DamagedMark('m10', 'no frame')]);
      // Tall enough to build every card: the list is lazy, as in the filters' test.
      await pumpCanvas(tester, api, reviewer: 'Tester', board: const Size(1600, 1200));
      expect(find.text('Round 1 · 4 frames · 2 comments · 2 that do not read'), findsOneWidget);
      for (final f in ['forYou', 'open', 'resolved', 'all']) {
        await tester.tap(find.byKey(ValueKey('filter $f')));
        await tester.pump();
        expect(find.text('2 comments do not read'), findsOneWidget, reason: f);
        for (final d in ['m9', 'm10']) {
          final damaged = find.byKey(ValueKey('damaged $d'));
          expect(top(damaged), greaterThan(top(find.byKey(const ValueKey('filter all')))));
          for (final id in listed(tester)) {
            expect(top(damaged), lessThan(top(find.byKey(ValueKey(id)))), reason: '$f $id');
          }
        }
      }
      expect(find.text(why), findsOneWidget);
      expect(find.text('no frame'), findsOneWidget);
      expect(listed(tester), unorderedEquals(['a', 'b']), reason: 'the comments still listed');
    });

    testWidgets('alone, is not "no comments yet"', (tester) async {
      final api = apiOf()..damaged.add(const DamagedMark('m9', why));
      await pumpCanvas(tester, api, reviewer: 'Tester');
      expect(find.textContaining('No comments yet'), findsNothing, reason: 'one is, unread');
      expect(find.textContaining('do not read: they are listed above'), findsOneWidget);
      expect(find.text('1 comment does not read'), findsOneWidget);
      expect(find.text(why), findsOneWidget);
      expect(find.text('Round 1 · 4 frames · 0 comments · 1 that does not read'), findsOneWidget);
    });

    testWidgets('none: no heading, and the count says nothing of them', (tester) async {
      await pumpCanvas(tester, apiOf([buttonMark('b', _home)]), reviewer: 'Tester');
      expect(find.textContaining('not read'), findsNothing);
      expect(listed(tester), ['b']);
      expect(find.text('Round 1 · 4 frames · 1 comment'), findsOneWidget);
    });
  });

  group('the head of the panel (DESIGN D33)', () {
    String? textAt(WidgetTester tester, String key) => switch (find.byKey(ValueKey(key))) {
      final f when f.evaluate().isEmpty => null,
      final f => (tester.widget(f) as Text).data,
    };

    testWidgets('says the round, and a feature given only its name, with no links', (tester) async {
      final api = apiOf([buttonMark('b', _home)]);
      api.files['feature.json'] = RoundFeature('checkout-v2').toJson();
      await pumpCanvas(tester, api, reviewer: 'Tester');
      expect(textAt(tester, 'round summary'), 'Round 1 · 4 frames · 1 comment');
      expect(textAt(tester, 'feature'), 'checkout-v2');
      expect(find.byKey(const ValueKey('feature links')), findsNothing);
    });

    testWidgets('says no feature for a round pushed for none', (tester) async {
      await pumpCanvas(tester, apiOf([buttonMark('b', _home)]), reviewer: 'Tester');
      expect(textAt(tester, 'round summary'), 'Round 1 · 4 frames · 1 comment');
      expect(find.byKey(const ValueKey('feature')), findsNothing);
    });

    testWidgets('links a pull request given as an address, opening it apart, and says the '
        'rest as given', (tester) async {
      final address = MemoryPageAddress(Uri.parse('http://galley.test/'));
      final api = apiOf([buttonMark('b', _home)]);
      const pr = 'https://git.example.com/acme/shop/pull/123';
      api.files['feature.json'] = RoundFeature(
        'checkout-v2',
        pr: pr,
        ticket: 'SHOP-88',
        branch: 'feat/co',
      ).toJson();
      await pumpCanvas(tester, api, reviewer: 'Tester', address: address);
      final links = find.descendant(
        of: find.byKey(const ValueKey('feature links')),
        matching: find.byType(Text),
      );
      expect(
        [for (final e in links.evaluate()) (e.widget as Text).data],
        ['PR #123', 'ticket SHOP-88', 'branch feat/co'],
      );
      expect(find.ancestor(of: find.text('PR #123'), matching: find.byType(Tooltip)), findsWidgets);
      expect(
        tester
            .widgetList<Tooltip>(
              find.ancestor(of: find.text('PR #123'), matching: find.byType(Tooltip)),
            )
            .map((t) => t.message),
        contains(pr),
      );
      expect(address.openedApart, isEmpty);
      await tester.tap(find.byKey(const ValueKey('feature pr')));
      await tester.pump();
      expect(address.openedApart, [Uri.parse(pr)]);
      expect(address.replaced, isEmpty, reason: 'the canvas stays where it is');
    });

    testWidgets('does not link a pull request that is not a web address', (tester) async {
      final address = MemoryPageAddress(Uri.parse('http://galley.test/'));
      final api = apiOf([buttonMark('b', _home)]);
      api.files['feature.json'] = RoundFeature('checkout-v2', pr: '#12').toJson();
      await pumpCanvas(tester, api, reviewer: 'Tester', address: address);
      expect(find.text('PR #12'), findsOneWidget);
      expect(find.byKey(const ValueKey('feature pr')), findsNothing);
      await tester.tap(find.text('PR #12'));
      await tester.pump();
      expect(address.openedApart, isEmpty);
    });

    testWidgets('wraps a long name whole, and two named alike are told apart', (tester) async {
      final api = apiOf([buttonMark('b', _home)]);
      final name = '${'galley-0.5.24-upgrade-' * 6}hotfix';
      api.files['feature.json'] = RoundFeature(name).toJson();
      await pumpCanvas(tester, api, reviewer: 'Tester');
      final shown = tester.renderObject<RenderParagraph>(find.byKey(const ValueKey('feature')));
      expect(shown.text.toPlainText(), name);
      expect(shown.didExceedMaxLines, isFalse);
      expect(shown.size.height, greaterThan(30), reason: 'it wraps onto more than one line');
      expect(tester.takeException(), isNull);
    });

    testWidgets('stays over a comment opened', (tester) async {
      final api = apiOf([buttonMark('b', _home)]);
      api.files['feature.json'] = RoundFeature('checkout-v2').toJson();
      final model = await pumpCanvas(tester, api, reviewer: 'Tester');
      model.select('b');
      await tester.pump();
      expect(find.byType(Thread), findsOneWidget);
      expect(textAt(tester, 'round summary'), 'Round 1 · 4 frames · 1 comment');
      expect(textAt(tester, 'feature'), 'checkout-v2');
    });
  });

  group('what the feature touched, in the head of the panel (DESIGN D37)', () {
    final [home, items, cart, me] = _keys;

    /// Round 1, of no feature and approved: home and items. Round 2, for `checkout-v2`, with
    /// [marks] on home: home as it was, items repainted, and cart and me new; or, when [same],
    /// round 1 again; or, when [onlyItems], round 1 with items repainted; or, when [every],
    /// round 1 with both repainted.
    FakeGalley twoRounds({
      List<Mark> marks = const [],
      bool same = false,
      bool onlyItems = false,
      bool every = false,
    }) {
      String digest(String c) => c * 64;
      final api =
          FakeGalley(
              roundsList: [1, 2],
              files: {
                ...roundFiles(
                  same || onlyItems || every ? [home, items] : _keys,
                  pixels: {
                    home: digest(every ? 'f' : 'a'),
                    items: digest(same ? 'b' : 'c'),
                    cart: digest('d'),
                    me: digest('e'),
                  },
                ),
                'feature.json': RoundFeature('checkout-v2').toJson(),
              },
              byRound: {
                1: roundFiles([home, items], pixels: {home: digest('a'), items: digest('b')}),
              },
            )
            ..verdictsGiven.add(
              RoundVerdict(round: 1, kind: VerdictKind.approved, by: 'Rae', at: DateTime.utc(2026)),
            );
      for (final m in marks) {
        api.seed(m);
      }
      return api;
    }

    String? touched(WidgetTester tester) => switch (find.byKey(const ValueKey('feature touched'))) {
      final f when f.evaluate().isEmpty => null,
      final f => (tester.widget(f) as Text).data,
    };
    Set<FrameKey> drawn(WidgetTester tester) => {
      for (final t in tiles(tester)) t.tile.frame.record.key,
    };

    testWidgets('counts its frames against the round it is based on, and draws only the ones '
        'it touched when asked', (tester) async {
      final model = await pumpCanvas(tester, twoRounds(), reviewer: 'Tester');
      expect(
        touched(tester),
        'Compared with round 1, the newest approved round before it of another feature or of '
        'none: 1 changed · 2 new · 0 gone · 0 not compared · 1 the same (1 by their pixels alone).',
      );
      expect(drawn(tester), {home, items, cart, me}, reason: 'the whole round until asked');
      expect(find.text('Show only the 3 frames it touched'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('only feature')));
      await tester.pump();
      await tester.pump();
      expect(model.onlyFeature, isTrue);
      expect(drawn(tester), {items, cart, me});
      expect(boardOf(tester).scale, greaterThan(0.2), reason: 'fitted to the frames drawn');
      await tester.tap(find.byKey(const ValueKey('only feature')));
      await tester.pump();
      await tester.pump();
      expect(drawn(tester), {home, items, cart, me});
      expect(tester.takeException(), isNull);
    });

    testWidgets('brings the whole round back to show a frame it did not touch', (tester) async {
      final model = await pumpCanvas(
        tester,
        twoRounds(marks: [buttonMark('b', home)]),
        reviewer: 'Tester',
      );
      await tester.tap(find.byKey(const ValueKey('only feature')));
      await tester.pump();
      await tester.pump();
      model.select('b');
      await tester.pump();
      tester.widget<Thread>(find.byType(Thread)).onShow(home);
      await tester.pump();
      await tester.pump();
      expect(model.onlyFeature, isFalse);
      expect(drawn(tester), contains(home));
      expect(boardOf(tester).scale, 1.0, reason: 'shown, not only brought back');
      expect(tester.takeException(), isNull);
    });

    testWidgets('offers no switch when it touched no frame', (tester) async {
      await pumpCanvas(tester, twoRounds(same: true), reviewer: 'Tester');
      expect(
        touched(tester),
        endsWith(
          ': 0 changed · 0 new · 0 gone · 0 not compared · 2 the same (2 by their pixels alone).',
        ),
      );
      expect(find.byKey(const ValueKey('only feature')), findsNothing);
    });

    testWidgets('offers no switch when it touched every frame, as it would show the same', (
      tester,
    ) async {
      await pumpCanvas(tester, twoRounds(every: true), reviewer: 'Tester');
      expect(
        touched(tester),
        endsWith(': 2 changed · 0 new · 0 gone · 0 not compared · 0 the same.'),
      );
      expect(find.byKey(const ValueKey('only feature')), findsNothing);
    });

    testWidgets('says one frame touched as one', (tester) async {
      await pumpCanvas(tester, twoRounds(onlyItems: true), reviewer: 'Tester');
      expect(find.text('Show only the frame it touched'), findsOneWidget);
    });

    testWidgets('says why what it touched is not known, and offers no switch', (tester) async {
      final unknown = twoRounds()..refuseVerdicts = const Refused.environment('no route');
      await pumpCanvas(tester, unknown, reviewer: 'Tester');
      expect(
        touched(tester),
        'What it touched is not known: the verdicts were not read, so the approved round is '
        'not known: no route. No frame is shown as touched or not.',
      );
      expect(find.byKey(const ValueKey('only feature')), findsNothing);
      expect(
        find.byKey(const ValueKey('compare with')),
        findsNothing,
        reason: 'no round can be said approved or not',
      );
    });

    /// The text of each item of the round to compare with, in order.
    Future<List<String?>> choices(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('compare with')));
      await tester.pumpAndSettle();
      final menu = find.descendant(
        of: find.byType(Scrollable).last,
        matching: find.byType(DropdownMenuItem<int?>),
      );
      return [
        for (final item in tester.widgetList<DropdownMenuItem<int?>>(menu))
          (item.child as Text).data,
      ];
    }

    testWidgets('compares with an earlier round the reviewer chooses, and with its base again', (
      tester,
    ) async {
      final model = await pumpCanvas(tester, twoRounds(), reviewer: 'Tester');
      // The population: its base, then every earlier round, newest first, said approved or not.
      expect(await choices(tester), ['its base', 'Round 1, approved']);
      await tester.tap(find.byKey(const ValueKey('compare with 1')).last);
      await tester.pumpAndSettle();
      expect(model.comparedWith, 1);
      expect(
        touched(tester),
        'Compared with round 1, as chosen, approved: '
        '1 changed · 2 new · 0 gone · 0 not compared · 1 the same (1 by their pixels alone).',
      );
      await tester.tap(find.byKey(const ValueKey('compare with')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('compare with base')).last);
      await tester.pumpAndSettle();
      expect(model.comparedWith, isNull);
      expect(touched(tester), startsWith('Compared with round 1, the newest approved round'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('says a round to choose is not approved when it is not', (tester) async {
      await pumpCanvas(tester, twoRounds()..verdictsGiven.clear(), reviewer: 'Tester');
      expect(await choices(tester), ['its base', 'Round 1, not approved']);
    });

    testWidgets('offers the rounds to choose when its base does not read', (tester) async {
      final api = twoRounds()..refuseRound[1] = const Refused.damaged('round 1 is cut short');
      await pumpCanvas(tester, api, reviewer: 'Tester');
      expect(touched(tester), startsWith('What it touched is not known: round 1 is cut short.'));
      expect(await choices(tester), ['its base', 'Round 1, approved']);
    });

    testWidgets('offers no round to choose when there is none before it', (tester) async {
      final api = twoRounds()..roundsList.remove(1);
      await pumpCanvas(tester, api, reviewer: 'Tester');
      expect(touched(tester), startsWith('Compared with no round'));
      expect(find.byKey(const ValueKey('compare with')), findsNothing);
    });

    testWidgets('says nothing of it for a round pushed for none', (tester) async {
      await pumpCanvas(tester, apiOf(), reviewer: 'Tester');
      expect(touched(tester), isNull);
      expect(find.byKey(const ValueKey('only feature')), findsNothing);
    });
  });

  test('a pull request is linked only when it is a web address, and labelled by its number', () {
    expect(
      {
        for (final pr in [
          'https://git.example.com/acme/shop/pull/123',
          'http://git.example.com/acme/shop/merge_requests/7/',
          'https://git.example.com/acme/shop/compare/main...co',
          '#12',
          'javascript:alert(1)',
          'ftp://git.example.com/acme/shop/pull/3',
          'file:///etc/hosts',
          'https:///pull/4',
          'SHOP-88',
        ])
          pr: (FeatureLink.web(pr)?.toString(), FeatureLink.prSaid(pr)),
      },
      {
        'https://git.example.com/acme/shop/pull/123': (
          'https://git.example.com/acme/shop/pull/123',
          'PR #123',
        ),
        'http://git.example.com/acme/shop/merge_requests/7/': (
          'http://git.example.com/acme/shop/merge_requests/7/',
          'PR #7',
        ),
        'https://git.example.com/acme/shop/compare/main...co': (
          'https://git.example.com/acme/shop/compare/main...co',
          'PR',
        ),
        '#12': (null, 'PR #12'),
        'javascript:alert(1)': (null, 'PR javascript:alert(1)'),
        'ftp://git.example.com/acme/shop/pull/3': (
          null,
          'PR ftp://git.example.com/acme/shop/pull/3',
        ),
        'file:///etc/hosts': (null, 'PR file:///etc/hosts'),
        'https:///pull/4': (null, 'PR https:///pull/4'),
        'SHOP-88': (null, 'PR SHOP-88'),
      },
    );
  });

  test('the zoom is said as a percentage, and under half a percent as <1%, not 0%', () {
    expect(
      [
        for (final s in [0.0, 0.001, 0.0049, 0.005, 0.2, 1.0, 2.5]) zoomSaid(s),
      ],
      ['0%', '<1%', '<1%', '1%', '20%', '100%', '250%'],
    );
  });

  testWidgets('the zoom readout says <1% on a board fit that far out', (tester) async {
    await pumpCanvas(tester, apiOf(), reviewer: 'Tester');
    // A fit sets what a zoom by hand cannot (BoardView.minScale): a board of a thousand frames
    // fits at under half a percent.
    tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!
        .value = Matrix4.identity()
      ..scaleByDouble(0.003, 0.003, 0.003, 1);
    await tester.pump();
    await tester.pump();
    expect(
      find.descendant(of: find.byKey(const ValueKey('zoom')), matching: find.text('<1%')),
      findsOneWidget,
    );
  });

  group('on a phone', () {
    const phone = Size(390, 800);

    bool shownNow(Finder f) => f.evaluate().isNotEmpty;

    testWidgets('a tap on a pin opens its comment in the panel', (tester) async {
      final model = await pumpCanvas(
        tester,
        apiOf([buttonMark('b', _home)]),
        reviewer: 'Tester',
        board: phone,
      );
      final pin = find.byType(Pin);
      expect(pin, findsOneWidget);
      await tester.tapAt(tester.getCenter(pin));
      await tester.pumpAndSettle();
      expect(model.selected, 'b');
      expect(shownNow(find.byType(SidePanel)), isTrue);
      expect(shownNow(find.byType(Thread)), isTrue);
    });

    testWidgets("a tap on a frame's count of comments opens the first still waiting", (
      tester,
    ) async {
      final model = await pumpCanvas(
        tester,
        apiOf([
          buttonMark(
            'done',
            _home,
            history: [
              Answered(
                Answer.wontFix(note: 'by design'),
                by: 'Claude',
                at: DateTime.utc(2026),
              ),
              Verified(by: 'Tester', at: DateTime.utc(2026, 1, 2)),
            ],
          ),
          buttonMark('open', _home),
          buttonMark('later', _home),
        ]),
        reviewer: 'Tester',
        board: phone,
      );
      await tester.tap(find.byKey(ValueKey('comments $_home')));
      await tester.pumpAndSettle();
      expect(model.selected, 'open', reason: 'the first waiting, not the first');
      expect(shownNow(find.byType(SidePanel)), isTrue);
      expect(shownNow(find.byType(Thread)), isTrue);
    });

    testWidgets("a frame's count of comments, every one closed, opens the first", (tester) async {
      final model = await pumpCanvas(
        tester,
        apiOf([
          buttonMark(
            'done',
            _home,
            history: [
              Answered(
                Answer.wontFix(note: 'by design'),
                by: 'Claude',
                at: DateTime.utc(2026),
              ),
              Verified(by: 'Tester', at: DateTime.utc(2026, 1, 2)),
            ],
          ),
          buttonMark(
            'gone',
            _home,
            history: [Withdrawn('no longer', by: 'Tester', at: DateTime.utc(2026))],
          ),
        ]),
        reviewer: 'Tester',
        board: phone,
      );
      await tester.tap(find.byKey(ValueKey('comments $_home')));
      await tester.pumpAndSettle();
      expect(model.selected, 'done');
    });

    testWidgets('a tap on the pin of the comment open, after showing it on the board, opens it '
        'again', (tester) async {
      // Observed on the first adopter: from the inbox, a comment's "Show on board" left it
      // open and showed the board; a tap on its pin then did nothing, as the panel opened
      // only for a comment other than the one open.
      final model = await pumpCanvas(
        tester,
        apiOf([buttonMark('b', _home)]),
        reviewer: 'Tester',
        board: phone,
      );
      model.select('b');
      await tester.pumpAndSettle();
      expect(shownNow(find.byType(Thread)), isTrue);
      tester.widget<Thread>(find.byType(Thread)).onShow(_home);
      await tester.pumpAndSettle();
      expect(shownNow(find.byType(SidePanel)), isFalse, reason: 'the board, to show the frame');
      expect(model.selected, 'b', reason: 'still open');
      await tester.runAsync(model.load);
      await tester.pumpAndSettle();
      expect(
        shownNow(find.byType(SidePanel)),
        isFalse,
        reason: 'the round read again opens nothing: only a comment asked open does',
      );
      await tester.tapAt(tester.getCenter(find.byType(Pin)));
      await tester.pumpAndSettle();
      expect(shownNow(find.byType(SidePanel)), isTrue);
      expect(shownNow(find.byType(Thread)), isTrue);
    });

    testWidgets('the toolbar fits, and the board is shown, not covered', (tester) async {
      await pumpCanvas(tester, apiOf([buttonMark('b', _home)]), reviewer: 'Tester', board: phone);
      expect(tester.takeException(), isNull);
      for (final key in ['toolbar tools', 'panel', 'reviewer']) {
        final at = tester.getRect(find.byKey(ValueKey(key)));
        expect(at.left >= 0 && at.right <= phone.width, isTrue, reason: '$key is in view: $at');
      }
      // The tools left out on a phone, and the ones kept.
      expect(find.byTooltip('Zoom out (−)'), findsNothing);
      expect(find.byTooltip('Zoom in (+)'), findsNothing);
      expect(find.byKey(const ValueKey('zoom')), findsNothing, reason: 'a phone pinches');
      expect(find.byType(ToolbarGap), findsNothing);
      expect(find.text('Galley'), findsNothing);
      for (final key in ['tool move', 'tool comment', 'pins', 'fit', 'preview']) {
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
      }
      expect(find.text('Tester'), findsNothing, reason: 'the reviewer is their avatar');
      expect(shownNow(find.byType(BoardView)), isTrue);
      expect(shownNow(find.byType(SidePanel)), isFalse);
      expect(tester.getSize(find.byType(BoardView)).width, phone.width);
    });

    // Asserted on each tool, not on the strip that holds them: the strip was in view at 390 px
    // while Preview, its last tool, was half under the panel switch (observed on 0.5.29). A phone
    // of 360 px, the narrowest in common use, is the bar.
    for (final width in [360.0, 390.0]) {
      testWidgets('at $width px every tool is shown whole, none under the switch or the reviewer', (
        tester,
      ) async {
        await pumpCanvas(
          tester,
          apiOf([buttonMark('b', _home)]),
          reviewer: 'Tester',
          board: Size(width, 800),
        );
        expect(tester.takeException(), isNull);
        final panel = tester.getRect(find.byKey(const ValueKey('panel')));
        final reviewer = tester.getRect(find.byKey(const ValueKey('reviewer')));
        final tools = ['tool move', 'tool comment', 'pins', 'fit', 'preview'];
        final at = {for (final k in tools) k: tester.getRect(find.byKey(ValueKey(k)))};
        for (final MapEntry(key: k, value: r) in at.entries) {
          final whole = r.left >= 0 && r.right <= panel.left && r.right <= reviewer.left;
          expect(whole, isTrue, reason: '$k at $r; the switch at $panel, the reviewer $reviewer');
        }
        // Nothing is left to scroll to, so nothing is out of sight.
        final strip = tester.widget<SingleChildScrollView>(
          find.byKey(const ValueKey('toolbar tools')),
        );
        final scrolled = tester.state<ScrollableState>(
          find.descendant(of: find.byWidget(strip), matching: find.byType(Scrollable)),
        );
        expect(scrolled.position.maxScrollExtent, 0);
        // Each tool can be pressed where it is drawn: a hit there reaches it, not the switch.
        await tester.tap(find.byKey(const ValueKey('preview')));
        await tester.pump();
        expect(find.byType(PreviewView), findsOneWidget, reason: 'Preview opened');
      });
    }

    testWidgets('the toolbar switches to the panel and back, the board kept as it was', (
      tester,
    ) async {
      await pumpCanvas(tester, apiOf([buttonMark('b', _home)]), reviewer: 'Tester', board: phone);
      final board = boardOf(tester);
      board.zoomTo(0.5);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('panel')));
      await tester.pump();
      expect(shownNow(find.byType(SidePanel)), isTrue);
      expect(shownNow(find.byType(BoardView)), isFalse);
      expect(tester.getSize(find.byType(SidePanel)).width, phone.width);
      expect(find.byKey(const ValueKey('round summary')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('panel')));
      await tester.pump();
      expect(shownNow(find.byType(BoardView)), isTrue);
      expect(shownNow(find.byType(SidePanel)), isFalse);
      expect(boardOf(tester), same(board));
      final transform = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
      expect(transform.transformationController!.value.getMaxScaleOnAxis(), 0.5);
    });

    testWidgets('a comment opened shows the panel, and showing its frame shows the board', (
      tester,
    ) async {
      final model = await pumpCanvas(
        tester,
        apiOf([buttonMark('b', _home)]),
        reviewer: 'Tester',
        board: phone,
      );
      model.select('b');
      await tester.pump();
      expect(shownNow(find.byType(Thread)), isTrue);
      expect(shownNow(find.byType(BoardView)), isFalse);
      // Back to the list, and the panel stays.
      model.select(null);
      await tester.pump();
      expect(shownNow(find.byType(SidePanel)), isTrue);
      // The same comment opened again, from the list, keeps the panel.
      model.select('b');
      await tester.pump();
      expect(shownNow(find.byType(Thread)), isTrue);
      final thread = tester.widget<Thread>(find.byType(Thread));
      thread.onShow(_home);
      await tester.pump();
      expect(shownNow(find.byType(BoardView)), isTrue);
      expect(shownNow(find.byType(SidePanel)), isFalse);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('on a wide screen, the board and the panel are both shown, with nothing to '
      'switch', (tester) async {
    await pumpCanvas(tester, apiOf(), reviewer: 'Tester', board: const Size(1024, 700));
    expect(find.byKey(const ValueKey('panel')), findsNothing);
    expect(find.byType(BoardView), findsOneWidget);
    expect(find.byType(SidePanel), findsOneWidget);
    expect(find.text('Galley'), findsOneWidget);
    expect(find.byTooltip('Zoom in (+)'), findsOneWidget);
    expect(find.text('Tester'), findsOneWidget);
    expect(find.text('Preview'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('the verdict on the round shown (DESIGN D34)', () {
    String textOf(WidgetTester tester, String key) =>
        switch (tester.widget(find.byKey(ValueKey(key)))) {
          final Text t => t.data!,
          final SelectableText t => t.data!,
          final w => throw StateError('$key is a ${w.runtimeType}'),
        };

    testWidgets('says none yet, approves after a note, and says who approved and what was '
        'unresolved then', (tester) async {
      final api = apiOf([buttonMark('b', _home)]);
      await pumpCanvas(tester, api, reviewer: 'Rae');
      expect(textOf(tester, 'verdict headline'), 'No verdict on round 1 yet');
      await tester.tap(find.byKey(const ValueKey('verdict approved')));
      await tester.pump();
      // Asked knowingly: the open comment is counted beside the note.
      expect(textOf(tester, 'verdict unresolved'), '1 comment is unresolved.');
      expect(api.verdictsGiven, isEmpty, reason: 'nothing is sent on the choice');
      await tester.enterText(find.byKey(const ValueKey('verdict note')), 'minor, ship it');
      await tester.tap(find.byKey(const ValueKey('verdict send')));
      await tester.pump();
      expect([for (final v in api.verdictsGiven) '$v'], ['Rae approved round 1: minor, ship it']);
      expect(textOf(tester, 'verdict headline'), 'Round 1 is approved');
      expect(
        textOf(tester, 'verdict by Rae'),
        'Rae approved: minor, ship it · 1 comment unresolved then',
      );
      // Back to the two choices, the note cleared; the one given is shown as given, and cannot
      // be given again, while the other can.
      expect(find.byKey(const ValueKey('verdict note')), findsNothing);
      bool pressable(String key) =>
          tester.widget<ButtonStyleButton>(find.byKey(ValueKey(key))).onPressed != null;
      String label(String key) => tester
          .widgetList<Text>(
            find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Text)),
          )
          .map((t) => t.data)
          .join();
      expect(
        (label('verdict approved'), pressable('verdict approved')),
        ('You approved round 1', false),
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('verdict approved')),
          matching: find.byIcon(Icons.check),
        ),
        findsOneWidget,
      );
      expect(
        (label('verdict changes_asked'), pressable('verdict changes_asked')),
        ('Ask for changes', true),
      );

      // Changing their mind turns it round.
      await tester.tap(find.byKey(const ValueKey('verdict changes_asked')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('verdict send')));
      await tester.pump();
      expect(textOf(tester, 'verdict headline'), 'Changes asked on round 1');
      expect((label('verdict approved'), pressable('verdict approved')), ('Approve round 1', true));
      expect(
        (label('verdict changes_asked'), pressable('verdict changes_asked')),
        ('You asked for changes', false),
      );
    });

    testWidgets('the galley\'s owner is told they give no verdict, and offered none; a '
        'reviewer signed in is offered both', (tester) async {
      for (final owns in [true, false]) {
        await tester.pumpWidget(const SizedBox());
        await pumpCanvas(
          tester,
          apiOf(),
          signedIn: SignedIn(email: 'a@example.com', alias: 'Ana', signOut: () {}, owns: owns),
        );
        final offered = [
          for (final key in ['verdict approved', 'verdict changes_asked', 'verdict owner'])
            if (find.byKey(ValueKey(key)).evaluate().isNotEmpty) key,
        ];
        expect(
          offered,
          owns ? ['verdict owner'] : ['verdict approved', 'verdict changes_asked'],
          reason: owns ? 'the owner' : 'a reviewer',
        );
        // What was said of the round is shown to either.
        expect(textOf(tester, 'verdict headline'), 'No verdict on round 1 yet');
      }
    });

    testWidgets('names the reviewers still to speak, until each has (DESIGN D36)', (tester) async {
      final api = apiOf()..knownReviewers = const Known(['Cy', 'Lee', 'Rae']);
      Future<void> give(String by) async {
        await tester.pumpWidget(const SizedBox());
        await pumpCanvas(tester, api, reviewer: by);
        await tester.tap(find.byKey(const ValueKey('verdict approved')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('verdict send')));
        await tester.pump();
      }

      await pumpCanvas(tester, api, reviewer: 'Rae');
      expect(textOf(tester, 'verdict still to speak'), 'No verdict yet from Cy, Lee and Rae.');
      await give('Rae');
      // Approved by one of three, and the two who have not looked are named under it.
      expect(textOf(tester, 'verdict headline'), 'Round 1 is approved');
      expect(textOf(tester, 'verdict still to speak'), 'No verdict yet from Cy and Lee.');
      await give('Cy');
      expect(textOf(tester, 'verdict still to speak'), 'No verdict yet from Lee.');
      await give('Lee');
      // Each is listed by their verdict, so nothing more is said.
      expect(find.byKey(const ValueKey('verdict still to speak')), findsNothing);
      expect([
        for (final by in ['Cy', 'Lee', 'Rae']) textOf(tester, 'verdict by $by'),
      ], everyElement(contains('approved')));
    });

    testWidgets('names the agent that gave a verdict for its reviewer (DESIGN D50)', (
      tester,
    ) async {
      final api = apiOf()..knownReviewers = const Known(['Cy', 'Rae']);
      await api.giveVerdict(round: 1, kind: VerdictKind.approved, by: 'Cy', via: 'claude');
      await api.giveVerdict(round: 1, kind: VerdictKind.approved, by: 'Rae');
      await pumpCanvas(tester, api, reviewer: 'Rae');
      expect(textOf(tester, 'verdict by Cy'), startsWith('Cy (via claude) approved ·'));
      expect(textOf(tester, 'verdict by Rae'), startsWith('Rae approved ·'));
    });

    testWidgets('says when who reviews is not known, or that nobody does yet (DESIGN D36)', (
      tester,
    ) async {
      final api = apiOf()..knownReviewers = Unrecorded('typed names, on this machine');
      await pumpCanvas(tester, api, reviewer: 'Rae');
      expect(
        textOf(tester, 'verdict still to speak'),
        'Who else reviews round 1 is not known: typed names, on this machine',
      );
      // The verdicts still read beside it.
      expect(textOf(tester, 'verdict headline'), 'No verdict on round 1 yet');
      await tester.pumpWidget(const SizedBox());
      api.knownReviewers = const Known([]);
      await pumpCanvas(tester, api, reviewer: 'Rae');
      expect(
        textOf(tester, 'verdict still to speak'),
        'This galley has no reviewers yet: its owner invites them.',
      );
    });

    testWidgets('another reviewer\'s verdict is not shown as the reviewer\'s own', (tester) async {
      final api = apiOf();
      await pumpCanvas(tester, api, reviewer: 'Cy');
      await tester.tap(find.byKey(const ValueKey('verdict approved')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('verdict send')));
      await tester.pump();
      expect(textOf(tester, 'verdict headline'), 'Round 1 is approved');
      // Another reviewer opens the galley afresh: a new page, not Cy's page given a new model.
      await tester.pumpWidget(const SizedBox());
      await pumpCanvas(tester, api, reviewer: 'Rae');
      expect(textOf(tester, 'verdict by Cy'), startsWith('Cy approved'));
      expect(find.text('Approve round 1'), findsOneWidget);
      expect(
        tester.widget<ButtonStyleButton>(find.byKey(const ValueKey('verdict approved'))).onPressed,
        isNotNull,
      );
    });

    testWidgets('a verdict refused is said, and the note is kept to send again', (tester) async {
      final api = apiOf();
      await pumpCanvas(tester, api, reviewer: 'Rae');
      await tester.tap(find.byKey(const ValueKey('verdict changes_asked')));
      await tester.pump();
      expect(find.byKey(const ValueKey('verdict unresolved')), findsNothing);
      await tester.enterText(find.byKey(const ValueKey('verdict note')), 'the cart');
      api.refuseVerdict = const Refused.invalid('only a reviewer of the galley gives a verdict');
      await tester.tap(find.byKey(const ValueKey('verdict send')));
      await tester.pump();
      expect(textOf(tester, 'verdict error'), 'only a reviewer of the galley gives a verdict');
      expect(
        tester.widget<TextField>(find.byKey(const ValueKey('verdict note'))).controller!.text,
        'the cart',
      );
      api.refuseVerdict = null;
      await tester.tap(find.byKey(const ValueKey('verdict send')));
      await tester.pump();
      expect(
        [for (final v in api.verdictsGiven) '$v'],
        ['Rae asked for changes on round 1: the cart'],
      );
      expect(textOf(tester, 'verdict headline'), 'Changes asked on round 1');
      expect(find.byKey(const ValueKey('verdict error')), findsNothing);
    });

    testWidgets('cancel sends nothing and goes back to the choices', (tester) async {
      final api = apiOf();
      await pumpCanvas(tester, api, reviewer: 'Rae');
      await tester.tap(find.byKey(const ValueKey('verdict approved')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('verdict cancel')));
      await tester.pump();
      expect(find.byKey(const ValueKey('verdict note')), findsNothing);
      expect(api.verdictsGiven, isEmpty);
    });

    testWidgets('on a round not approved, names the newest that is', (tester) async {
      final api = FakeGalley(roundsList: [1, 2], files: roundFiles(_keys));
      final at = DateTime.utc(2026, 11, 26, 11);
      api.verdictsGiven.addAll([
        RoundVerdict(round: 1, kind: VerdictKind.approved, by: 'Cy', at: at),
        RoundVerdict(round: 2, kind: VerdictKind.changesAsked, by: 'Cy', at: at, note: 'cart'),
      ]);
      await pumpCanvas(tester, api, reviewer: 'Rae');
      expect(textOf(tester, 'verdict headline'), 'Changes asked on round 2');
      expect(
        textOf(tester, 'verdict by Cy'),
        'Cy asked for changes: cart · 0 comments unresolved then',
      );
      expect(textOf(tester, 'verdict newest approved'), 'The newest approved round is 1.');
    });

    testWidgets('that cannot be read says why, and offers nothing', (tester) async {
      final api = apiOf()..refuseVerdicts = const Refused.missing('no such route');
      await pumpCanvas(tester, api, reviewer: 'Rae');
      expect(
        textOf(tester, 'verdict unknown'),
        'Whether round 1 is approved is not known: no such route',
      );
      expect(find.byKey(const ValueKey('verdict approved')), findsNothing);
    });

    testWidgets('asks the name of a reviewer who has not said it, and offers nothing', (
      tester,
    ) async {
      await pumpCanvas(tester, apiOf(), reviewer: '');
      expect(
        find.text('Say who you are in the toolbar to approve round 1 or ask for changes.'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('verdict approved')), findsNothing);
    });
  });

  group('cropAround', () {
    const frame = (width: 400.0, height: 800.0);
    List<double> of(LogicalRect r) => [r.left, r.top, r.width, r.height];

    test('is the box and a margin on every side', () {
      expect(of(cropAround(const LogicalRect(100, 200, 50, 20), frame)), [76, 176, 98, 68]);
    });

    test('stops at the edges of the frame', () {
      expect(of(cropAround(const LogicalRect(10, 790, 380, 10), frame)), [0, 766, 400, 34]);
    });

    test('is the frame for a box larger than it', () {
      expect(of(cropAround(const LogicalRect(-10, -10, 500, 900), frame)), [0, 0, 400, 800]);
    });
  });
}
