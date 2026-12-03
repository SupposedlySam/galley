import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley_core/galley_core.dart';
import 'package:galley_web/src/app.dart';
import 'package:galley_web/src/board.dart';
import 'package:galley_web/src/board_view.dart';
import 'package:galley_web/src/canvas_model.dart';
import 'package:galley_web/src/composer.dart';
import 'package:galley_web/src/frame_tile.dart';
import 'package:galley_web/src/hotspot_layer.dart';
import 'package:galley_web/src/marks.dart';
import 'package:galley_web/src/page_address.dart';
import 'package:galley_web/src/preview.dart';
import 'package:galley_web/src/side_panel.dart';
import 'package:galley_web/src/toolbar.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

// The preview (DESIGN D21): opened from the board and back, clicked through, varied, and
// commented on, over a round of two screens.

/// home on both phones and both platforms; settings on the Pixel 7 alone, on both platforms.
/// The page the canvas is at in these tests, before any preview.
final page = Uri.parse('http://galley.test/?by=Owner');

FrameKey home({DeviceProfile? on, String platform = 'android'}) =>
    keyOf('home', on ?? pixel7, more: {'platform': platform});
FrameKey settings({String platform = 'android'}) =>
    keyOf('settings', pixel7, more: {'platform': platform});

final _keys = [
  for (final platform in ['android', 'ios']) ...[
    home(platform: platform),
    home(on: small, platform: platform),
    settings(platform: platform),
  ],
];

Hotspot spot(String id, LogicalRect rect, Lead leads, {String? label}) =>
    Hotspot(id: id, rect: rect, leads: leads, label: label);

/// On home: the button goes to settings, a row opens a sheet, a link leaves the round, and
/// a box does nothing. Settings has nothing to tap.
final _homeSpots = [
  spot('go#0', buttonRect, LeadsTo(Uri.parse('/settings')), label: 'Settings'),
  spot('sheet#0', const LogicalRect(20, 400, 200, 40), const ChangesHere()),
  spot('away#0', const LogicalRect(20, 460, 200, 40), LeadsTo(Uri.parse('/checkout'))),
  spot('idle#0', const LogicalRect(20, 520, 200, 40), const StaysHere()),
];

FakeGalley apiOf({bool withHotspots = true, List<Mark> marks = const []}) {
  final api = FakeGalley(
    files: roundFiles(
      _keys,
      hotspots: withHotspots
          ? {
              for (final k in _keys)
                k: k.values['screen'] == 'home' ? _homeSpots : const <Hotspot>[],
            }
          : const {},
    ),
  );
  for (final m in marks) {
    api.seed(m);
  }
  return api;
}

/// The canvas over [api], at [address] (a page with `?by=Owner` and nothing else unless said).
Future<CanvasModel> pumpCanvas(
  WidgetTester tester,
  FakeGalley api, {
  PageAddress? address,
  Size size = const Size(1600, 1000),
}) async {
  tester.view
    ..physicalSize = Size(size.width, size.height + CanvasToolbar.height)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final model = CanvasModel(api, reviewer: 'Owner', now: () => DateTime.utc(2026, 11, 30));
  await tester.pumpWidget(
    GalleyCanvasApp(model: model, address: address ?? MemoryPageAddress(page)),
  );
  await tester.pump();
  await tester.pump();
  expect(model.state, isA<Shown>(), reason: 'the canvas loaded');
  return model;
}

/// Opens the preview on [key], from its caption on the board.
Future<void> preview(WidgetTester tester, FrameKey key) async {
  tester.state<BoardViewState>(find.byType(BoardView)).showFrame(key);
  await tester.pump();
  await tester.tap(find.byKey(ValueKey('preview $key')));
  await tester.pump();
}

/// The frame the preview shows.
FrameKey shownKey(WidgetTester tester) =>
    tester.widget<FrameTile>(find.byType(FrameTile)).tile.frame.record.key;

Future<void> tapHotspot(WidgetTester tester, String id) async {
  await tester.tap(find.byKey(ValueKey('hotspot $id')));
  await tester.pump();
}

Future<void> choose(WidgetTester tester, String axis, String value) async {
  await tester.tap(find.byKey(ValueKey('choose $axis $value')));
  await tester.pump();
}

/// Where the point ([x], [y]) of the shown frame is on screen.
Offset onFrame(WidgetTester tester, double x, double y) {
  final tile = tester.getRect(find.byType(FrameTile));
  final scale = tile.width / (pixel7.logicalWidth + 2 * Board.bezel);
  return tile.topLeft + Offset(Board.bezel + x, Board.tileLabel + Board.bezel + y) * scale;
}

/// The hotspots outlined.
int outlined(WidgetTester tester) => find
    .descendant(of: find.byType(HotspotLayer), matching: find.byType(DecoratedBox))
    .evaluate()
    .length;

String? snack(WidgetTester tester) => switch (find.byType(SnackBar).evaluate().toList()) {
  [final e] => ((e.widget as SnackBar).content as Text).data,
  _ => null,
};

/// What the preview says about the last tap that left it where it was, or null when it says
/// nothing.
String? said(WidgetTester tester) => switch (find
    .descendant(of: find.byKey(const ValueKey('preview said')), matching: find.byType(Text))
    .evaluate()
    .toList()) {
  [final e] => (e.widget as Text).data,
  _ => null,
};

void main() {
  testWidgets('opens from a frame on the board, and goes back to the board at that frame', (
    tester,
  ) async {
    await pumpCanvas(tester, apiOf());
    expect(find.byType(PreviewView), findsNothing);

    await preview(tester, home(on: small));
    expect(find.byType(PreviewView), findsOneWidget);
    expect(find.byType(BoardView), findsNothing);
    expect(shownKey(tester), home(on: small));

    await tapHotspot(tester, 'go#0');
    expect(shownKey(tester), settings());

    await tester.tap(find.byKey(const ValueKey('preview close')));
    await tester.pump();
    await tester.pump();
    expect(find.byType(PreviewView), findsNothing);
    final board = tester.state<BoardViewState>(find.byType(BoardView));
    // Back where the preview was, not where it opened, and large enough to comment on.
    expect(board.frameLookedAt(), settings());
    expect(board.scale, greaterThan(BoardViewState.thumbnailBelow));
  });

  testWidgets("opens from the toolbar and P on the frame in view, or the open comment's", (
    tester,
  ) async {
    final model = await pumpCanvas(tester, apiOf(marks: [buttonMark('m', settings())]));
    tester.state<BoardViewState>(find.byType(BoardView)).showFrame(home(platform: 'ios'));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('preview')));
    await tester.pump();
    expect(shownKey(tester), home(platform: 'ios'));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump();
    expect(find.byType(PreviewView), findsNothing, reason: 'Esc with nothing else to drop');

    model.select('m');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.pump();
    expect(shownKey(tester), settings());
  });

  // Asked for by the first adopting app: from the fitted board, the frame nearest the middle
  // was a screen deep in a flow, not where a user starts.
  testWidgets("opens on the app's start when no frame is drawn large enough to be looked at", (
    tester,
  ) async {
    final root = keyOf('root', pixel7);
    final rest = [
      for (final s in ['a', 'b', 'c', 'd']) keyOf(s, pixel7),
    ];
    await pumpCanvas(
      tester,
      FakeGalley(files: roundFiles([root, ...rest], uris: {root: Uri.parse('/')})),
    );
    final board = tester.state<BoardViewState>(find.byType(BoardView));
    board.fit();
    await tester.pump();
    expect(board.scale, lessThan(BoardViewState.thumbnailBelow), reason: 'fitted: thumbnails');
    expect(board.frameLookedAt(), isNull);

    await tester.tap(find.byKey(const ValueKey('preview')));
    await tester.pump();
    expect(shownKey(tester), root);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump();
    // Positive control: a frame drawn large enough is the one looked at, and P opens it.
    board.showFrame(rest[2]);
    await tester.pump();
    expect(board.frameLookedAt(), rest[2]);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.pump();
    expect(shownKey(tester), rest[2]);
  });

  testWidgets('opens from a thread on the board', (tester) async {
    final model = await pumpCanvas(tester, apiOf(marks: [buttonMark('m', settings())]));
    model.select('m');
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('thread preview')));
    await tester.pump();
    expect(shownKey(tester), settings());
  });

  testWidgets('a variation chosen everywhere stays on through a tap, and back', (tester) async {
    await pumpCanvas(tester, apiOf());
    await preview(tester, home());

    await choose(tester, 'platform', 'ios');
    expect(shownKey(tester), home(platform: 'ios'));
    expect(
      find.descendant(of: find.byKey(const ValueKey('axis platform')), matching: find.text('ios')),
      findsOneWidget,
    );

    await tapHotspot(tester, 'go#0');
    expect(shownKey(tester), settings(platform: 'ios'));
    expect(
      tester.widget<ChoiceChip>(find.byKey(const ValueKey('choose platform ios'))).selected,
      isTrue,
    );

    await tester.tap(find.byKey(const ValueKey('preview back')));
    await tester.pump();
    expect(shownKey(tester), home(platform: 'ios'));
    expect(
      tester.widget<IconButton>(find.byKey(const ValueKey('preview back'))).onPressed,
      isNull,
      reason: 'nothing before the first screen',
    );
  });

  testWidgets('says when a screen is not as chosen, and holds the choice for the next', (
    tester,
  ) async {
    await pumpCanvas(tester, apiOf());
    await preview(tester, home());
    await choose(tester, 'device', 'small-phone');
    expect(shownKey(tester), home(on: small));
    expect(find.byKey(const ValueKey('preview note 0')), findsNothing);

    await tapHotspot(tester, 'go#0');
    // Settings was rendered on the Pixel 7 alone.
    expect(shownKey(tester), settings());
    expect(
      find.textContaining('not rendered with device Small phone: shown with Pixel 7'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('preview back')));
    await tester.pump();
    expect(shownKey(tester), home(on: small));
    expect(find.byKey(const ValueKey('preview note 0')), findsNothing);
  });

  testWidgets('says when a tap leaves the state the reviewer was in, until they step back', (
    tester,
  ) async {
    // home in a state settings was not rendered in.
    final empty = keyOf('home', pixel7, scenario: 'empty');
    final api = FakeGalley(
      files: roundFiles(
        [empty, keyOf('settings', pixel7)],
        hotspots: {empty: _homeSpots, keyOf('settings', pixel7): const <Hotspot>[]},
      ),
    );
    await pumpCanvas(tester, api);
    await preview(tester, empty);
    expect(find.byKey(const ValueKey('preview note 0')), findsNothing);
    Rect phone() => tester.getRect(
      find.descendant(of: find.byType(PreviewView), matching: find.byType(FrameTile)),
    );
    final before = phone();

    await tapHotspot(tester, 'go#0');
    expect(shownKey(tester), keyOf('settings', pixel7));
    // Moved, so no snackbar: the note says what the move did.
    expect(said(tester), isNull);
    // Observed on the first adopting app: the note pushed the stage down and the phone shrank
    // and jumped as it came and went, so the next click landed somewhere else.
    expect(phone(), before, reason: 'a note does not move the phone, on the same device');
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const ValueKey('preview note 0')),
              matching: find.byType(Text),
            ),
          )
          .data,
      'This screen has no state empty: shown in state base.',
    );

    await tester.tap(find.byKey(const ValueKey('preview back')));
    await tester.pump();
    expect(shownKey(tester), empty);
    expect(find.byKey(const ValueKey('preview note 0')), findsNothing);
  });

  testWidgets('a tap that cannot move says what it does instead', (tester) async {
    await pumpCanvas(tester, apiOf());
    await preview(tester, home());

    final told = <String?>[];
    for (final id in ['sheet#0', 'away#0', 'idle#0']) {
      await tapHotspot(tester, id);
      told.add(said(tester));
      expect(shownKey(tester), home(), reason: id);
      expect(snack(tester), isNull, reason: 'said beside the phone, not over it');
    }
    expect(told, [
      'Tapping this changes the screen in place (a dialog, a sheet, a menu or its own state). '
          'Galley did not capture what it shows.',
      'This goes to /checkout, which this round did not render.',
      'Tapping this changed nothing Galley could see.',
    ]);
  });

  group('the screen after a tap that changes it in place (DESIGN D23)', () {
    final menu = spot(
      'menu#0',
      const LogicalRect(20, 400, 200, 40),
      ChangesHere.captured('cccc000011112222'),
      label: 'Menu',
    );
    final guide = spot(
      'guide#0',
      const LogicalRect(20, 520, 200, 40),
      const StaysHere(),
      label: 'Size guide',
    );
    final opened = home().withValue(FrameKey.afterAxis, 'cccc000011112222');
    final notFollowed = spot(
      'inside#0',
      const LogicalRect(20, 460, 200, 40),
      const LeadUnknown('the screen it is on did not open again: a timer'),
      label: 'Standard',
    );
    final close = spot('close#0', const LogicalRect(20, 580, 200, 40), const GoesBack());
    // On the screen as the app opens it a tap goes back to nothing: not one a round records,
    // and said all the same.
    final shut = spot(
      'shut#0',
      const LogicalRect(20, 640, 200, 40),
      const GoesBack(),
      label: 'Shut',
    );
    FakeGalley api({bool captured = true}) => FakeGalley(
      files: roundFiles(
        [home(), if (captured) opened],
        hotspots: {
          home(): [menu, guide, shut],
          opened: [notFollowed, close],
        },
        after: {opened: menu},
      ),
    );
    String? note(WidgetTester tester) => switch (find
        .descendant(of: find.byKey(const ValueKey('preview note 0')), matching: find.byType(Text))
        .evaluate()
        .toList()) {
      [final e] => (e.widget as Text).data,
      _ => null,
    };

    testWidgets('a tap shows it, says what was tapped, and back returns', (tester) async {
      await pumpCanvas(tester, api());
      await preview(tester, home());
      expect(note(tester), isNull);

      await tapHotspot(tester, 'menu#0');
      expect(shownKey(tester), opened);
      expect(said(tester), isNull);
      expect(
        note(tester),
        'This is the screen after tapping \u201cMenu\u201d, as Galley captured it once it settled.',
      );
      // One of its own taps Galley could not follow says why, naming what was tapped.
      await tapHotspot(tester, 'inside#0');
      expect(shownKey(tester), opened);
      expect(
        said(tester),
        'Galley does not know what \u201cStandard\u201d does (the screen it is on did not open '
        'again: a timer).',
      );

      // One that goes back shows the screen before the tap, and back returns to it again.
      await tapHotspot(tester, 'close#0');
      expect(shownKey(tester), home());
      expect(said(tester), isNull);
      expect(note(tester), isNull);
      await tester.tap(find.byKey(const ValueKey('preview back')));
      await tester.pump();
      expect(shownKey(tester), opened);

      await tester.tap(find.byKey(const ValueKey('preview back')));
      await tester.pump();
      expect(shownKey(tester), home());
      expect(note(tester), isNull);
      expect(said(tester), isNull, reason: 'said for as long as it is true, and no longer');
    });

    testWidgets('a chain of taps is named whole, and a tap that goes back from it goes one tap '
        'back', (tester) async {
      final oat = spot(
        'oat#0',
        const LogicalRect(20, 460, 200, 40),
        ChangesHere.captured('cccc000011112222.dddd000011112222'),
        label: 'Oat',
      );
      final chosen = opened.afterTap('dddd000011112222');
      await pumpCanvas(
        tester,
        FakeGalley(
          files: roundFiles(
            [home(), opened, chosen],
            hotspots: {
              home(): [menu],
              opened: [oat],
              chosen: [close],
            },
            after: {opened: menu, chosen: oat},
          ),
        ),
      );
      await preview(tester, home());
      await tapHotspot(tester, 'menu#0');
      await tapHotspot(tester, 'oat#0');
      expect(shownKey(tester), chosen);
      expect(
        note(tester),
        'This is the screen after tapping \u201cMenu\u201d, then \u201cOat\u201d, as Galley '
        'captured it once it settled.',
      );
      // Back to the sheet the choice was made in, not to the screen as the app opens it.
      await tapHotspot(tester, 'close#0');
      expect(shownKey(tester), opened);
      expect(
        note(tester),
        'This is the screen after tapping \u201cMenu\u201d, as Galley captured it once it settled.',
      );
    });

    testWidgets('a tap that goes back, on a screen no tap came before, says so', (tester) async {
      await pumpCanvas(tester, api());
      await preview(tester, home());
      await tapHotspot(tester, 'shut#0');
      expect(shownKey(tester), home());
      expect(
        said(tester),
        'Tapping \u201cShut\u201d goes back to the screen before a tap, and this frame shows none.',
      );
    });

    testWidgets('a tap that changed nothing says so, by name', (tester) async {
      await pumpCanvas(tester, api());
      await preview(tester, home());
      await tapHotspot(tester, 'guide#0');
      expect(shownKey(tester), home());
      expect(said(tester), 'Tapping \u201cSize guide\u201d changed nothing Galley could see.');
    });

    testWidgets('a capture the round lacks is said, and the preview stays', (tester) async {
      await pumpCanvas(tester, api(captured: false));
      await preview(tester, home());
      await tapHotspot(tester, 'menu#0');
      expect(shownKey(tester), home());
      expect(
        said(tester),
        'Tapping \u201cMenu\u201d changes the screen in place. Galley captured what it shows, but '
        'this round has no frame of it here.',
      );
    });
  });

  testWidgets('every tap the preview cannot follow is kept as a place tried, once each, and '
      'a tap it follows is not', (tester) async {
    final api = apiOf();
    await pumpCanvas(tester, api);
    await preview(tester, home());

    for (var i = 0; i < 3; i++) {
      for (final id in ['sheet#0', 'away#0', 'idle#0']) {
        await tapHotspot(tester, id);
      }
      await tester.tapAt(onFrame(tester, 300, 700));
      await tester.pump();
    }
    // Followed: Galley had somewhere to go.
    await tapHotspot(tester, 'go#0');
    expect(shownKey(tester), settings());

    final hotspot = {for (final h in _homeSpots) h.id: h};
    expect(
      [for (final t in api.triedSent) t.toJson()],
      [
        for (final place in [
          TriedHotspot(hotspot['sheet#0']!),
          TriedHotspot(hotspot['away#0']!),
          TriedHotspot(hotspot['idle#0']!),
          // A miss names the widget under it, at the frame's own pixels.
          TriedWidget.at(treeWithButton(pixel7), 300, 700),
        ])
          Tried(round: 1, frame: home(), place: place, by: 'Owner').toJson(),
      ],
    );
    expect(api.triedSent.last.place, isA<TriedWidget>());
    expect((api.triedSent.last.place as TriedWidget).type, 'App');
  });

  testWidgets('a miss is the widget under it, in the frame\'s own pixels, and none is kept '
      'with the Comment tool in hand', (tester) async {
    final api = apiOf();
    await pumpCanvas(tester, api);
    await preview(tester, settings());
    // With Comment in hand a click places a comment, and is no tap.
    await tester.tap(find.byKey(const ValueKey('tool comment')));
    await tester.pump();
    await tester.tapAt(onFrame(tester, buttonRect.left + 10, buttonRect.top + 10));
    await tester.pump();
    expect(api.triedSent, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.tap(find.byKey(const ValueKey('tool move')));
    await tester.pump();

    // Settings has nothing to tap: the button is only a widget there.
    await tester.tapAt(onFrame(tester, buttonRect.left + 10, buttonRect.top + 10));
    await tester.pump();
    await tester.tapAt(onFrame(tester, 300, 700));
    await tester.pump();
    // The button, so the click was read at the frame's pixels, not the page's. The second
    // click is on the app's root: the test's widgets have no source location, so both are
    // "outside the app", one place, kept once.
    expect([for (final t in api.triedSent) (t.place as TriedWidget).type], ['FilledButton']);
    expect(api.triedSent.single.frame, settings());
  });

  testWidgets('a click on nothing shows everything that can be tapped, for a moment', (
    tester,
  ) async {
    await pumpCanvas(tester, apiOf());
    await preview(tester, home());
    expect(outlined(tester), 0);

    await tester.tapAt(onFrame(tester, 300, 700));
    await tester.pump();
    expect(outlined(tester), _homeSpots.length);
    expect(shownKey(tester), home(), reason: 'a miss is not a tap on anything');

    await tester.pump(HotspotLayer.flash);
    expect(outlined(tester), 0);

    await tester.tap(find.byKey(const ValueKey('hotspots')));
    await tester.pump();
    expect(outlined(tester), _homeSpots.length, reason: 'kept outlined');
  });

  testWidgets('comments from the preview, on the frame shown, then clicks on', (tester) async {
    final api = apiOf();
    final model = await pumpCanvas(tester, api);
    await preview(tester, home(platform: 'ios'));

    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.pump();
    expect(find.byType(HotspotLayer), findsNothing, reason: 'a click is a comment now');

    await tester.tapAt(onFrame(tester, 205, 326));
    await tester.pump();
    expect(find.byType(Composer), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Add a comment'), 'too small');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();

    final raised = api.marksById.values.single.$1;
    expect(
      (raised.frame, raised.anchor.type, raised.note),
      (home(platform: 'ios'), 'FilledButton', 'too small'),
    );
    expect(model.selected, raised.id);
    expect(find.widgetWithText(TextButton, 'Show here'), findsOneWidget);

    // Esc: the thread, then the tool; the preview stays, to click on.
    for (var i = 0; i < 2; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
    }
    expect(find.byType(PreviewView), findsOneWidget);
    expect(find.byType(Variations), findsOneWidget);
    // Off the new pin, which sits on the button's middle and would take the click.
    await tester.tapAt(
      tester.getTopLeft(find.byKey(const ValueKey('hotspot go#0'))) + const Offset(8, 8),
    );
    await tester.pump();
    expect(shownKey(tester), settings(platform: 'ios'));
  });

  testWidgets('a comment half placed is dropped when the frame changes under it', (tester) async {
    await pumpCanvas(tester, apiOf());
    await preview(tester, home());
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.pump();
    await tester.tapAt(onFrame(tester, 205, 326));
    await tester.pump();
    expect(find.byType(Composer), findsOneWidget);

    await choose(tester, 'platform', 'ios');
    await choose(tester, 'platform', 'android');
    // Back on the frame it was placed on: had it been kept, it would be open again.
    expect(shownKey(tester), home());
    expect(find.byType(Composer), findsNothing);
  });

  testWidgets('a pin stays clickable over the hotspots, and opens its thread', (tester) async {
    final model = await pumpCanvas(tester, apiOf(marks: [buttonMark('m', home())]));
    await preview(tester, home());
    expect(find.descendant(of: find.byType(FrameTile), matching: find.byType(Pin)), findsOneWidget);

    await tester.tap(find.byType(Pin));
    await tester.pump();
    expect(model.selected, 'm');
    expect(shownKey(tester), home(), reason: 'the button under the pin was not tapped');
  });

  testWidgets('a round packed before hotspots says so, and still takes comments', (tester) async {
    await pumpCanvas(tester, apiOf(withHotspots: false));
    await preview(tester, home());

    expect(find.textContaining('packed before Galley 0.5.3'), findsOneWidget);
    expect(find.byType(HotspotLayer), findsNothing);
    await tester.tap(find.byKey(const ValueKey('tool comment')));
    await tester.pump();
    await tester.tapAt(onFrame(tester, 205, 326));
    await tester.pump();
    expect(find.byType(Composer), findsOneWidget);
  });

  testWidgets('groups this screen apart from everywhere, with what each can be', (tester) async {
    await pumpCanvas(tester, apiOf());
    await preview(tester, home());

    final everywhere = find.ancestor(of: find.text('Everywhere'), matching: find.byType(ListView));
    expect(everywhere, findsOneWidget);
    String labelOf(String axis, String value) => tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(ValueKey('choose $axis $value')),
            matching: find.byType(Text),
          ),
        )
        .data!;
    expect(labelOf('device', 'small-phone'), 'Small phone');
    expect(find.byKey(const ValueKey('axis scenario')), findsOneWidget);
    expect(find.byKey(const ValueKey('axis platform')), findsOneWidget);
    expect(find.byKey(const ValueKey('axis device')), findsOneWidget);
    // Absence: an axis with one value in the round (the scenario aside, which a screen always
    // shows) is not offered.
    expect(find.byKey(const ValueKey('axis text-scale')), findsNothing);
    // The order: this screen's, then everywhere's.
    final ys = [
      for (final a in ['scenario', 'device', 'platform'])
        tester.getTopLeft(find.byKey(ValueKey('axis $a'))).dy,
    ];
    expect(ys, orderedEquals([...ys]..sort()));
    expect(tester.getTopLeft(find.text('Everywhere')).dy, inExclusiveRange(ys[0], ys[1]));
  });

  testWidgets('a hotspot says what it does when hovered', (tester) async {
    await pumpCanvas(tester, apiOf());
    await preview(tester, home());
    // What it does is the core's words (Hotspot.does, tested there): here, that they are shown.
    final tips = tester.widgetList<Tooltip>(
      find.descendant(of: find.byType(HotspotLayer), matching: find.byType(Tooltip)),
    );
    expect(tips.map((t) => t.message), [for (final h in _homeSpots) HotspotLayer.tipOf(h)]);
    expect(tips.first.message, 'Settings\ngoes to /settings');
    // Observed on the first adopting app: a tooltip as wide as the canvas, one long line.
    expect(tips.map((t) => t.constraints?.maxWidth), everyElement(HotspotLayer.tipWidth));
  });

  test('a hotspot\'s tooltip names it in a line, and says what it does in the next', () {
    Hotspot spot(String? label, Lead leads) =>
        Hotspot(id: 'h', rect: const LogicalRect(0, 0, 10, 10), label: label, leads: leads);
    expect(HotspotLayer.tipOf(spot(null, const StaysHere())), 'changes nothing Galley could see');
    // A merged label, as a card's: its first line, cut (shortLabel).
    expect(
      HotspotLayer.tipOf(spot('Standard\nTwo days\nShip', const LeadUnknown('it threw'))),
      'Standard\nnot known (it threw)',
    );
    expect(
      HotspotLayer.tipOf(spot('${'x' * 70}\nmore', LeadsTo(Uri.parse('/a')))),
      '${'x' * 60}…\ngoes to /a',
    );
    expect(
      HotspotLayer.tipOf(spot('\n ', LeadsTo(Uri.parse('/a')))),
      'goes to /a',
      reason: 'a label with no words names nothing',
    );
  });

  testWidgets('a thread opened in the preview shows its frame there', (tester) async {
    final model = await pumpCanvas(tester, apiOf(marks: [buttonMark('m', settings())]));
    await preview(tester, home());
    model.select('m');
    await tester.pump();
    expect(find.byType(Thread), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Show here'));
    await tester.pump();
    expect(shownKey(tester), settings());
    expect(find.byType(PreviewView), findsOneWidget);
  });

  // Observed on 0.5.29: the panel stayed 360 px beside the frame on a phone, so the frame had no
  // room and the bar ran 75 px past the edge.
  group('on a phone', () {
    bool shownNow(Finder f) => f.evaluate().isNotEmpty;

    // 719 px is the widest screen shown this way (GalleyCanvasApp.narrow), where a name fits
    // with room to spare.
    for (final width in [360.0, 390.0, 719.0]) {
      testWidgets('at $width px the frame is shown alone, every control whole, the name read', (
        tester,
      ) async {
        await pumpCanvas(tester, apiOf(), size: Size(width, 800));
        await preview(tester, home());
        expect(tester.takeException(), isNull);
        expect(shownNow(find.byType(FrameTile)), isTrue);
        expect(shownNow(find.byType(Variations)), isFalse);
        final controls = [
          'preview close',
          'preview back',
          'preview name',
          'tool move',
          'tool comment',
          'panel',
        ];
        final at = [for (final k in controls) tester.getRect(find.byKey(ValueKey(k)))];
        for (final (i, r) in at.indexed) {
          expect(r.left >= 0 && r.right <= width, isTrue, reason: '${controls[i]} at $r');
          if (i > 0) {
            expect(
              at[i - 1].right <= r.left,
              isTrue,
              reason: '${controls[i]} clear of the one before',
            );
          }
        }
        // The two switches the bar keeps on a wide screen are in the panel here.
        expect(find.byKey(const ValueKey('hotspots')), findsNothing);
        expect(find.byKey(const ValueKey('pins')), findsNothing);
        expect(at[controls.indexOf('preview name')].width, greaterThanOrEqualTo(80));
        // The switch is at the bar's end, as the canvas's is, however long the name.
        expect(at.last.right, width - 8);
        final tile = tester.getRect(find.byType(FrameTile));
        expect(tile.left >= 0 && tile.right <= width, isTrue, reason: 'the frame at $tile');
      });
    }

    testWidgets('the switch shows the variations and what the frame shows, and back', (
      tester,
    ) async {
      await pumpCanvas(tester, apiOf(), size: const Size(390, 800));
      await preview(tester, home());
      expect(outlined(tester), 0, reason: 'outlined only under the cursor, at first');

      await tester.tap(find.byKey(const ValueKey('panel')));
      await tester.pump();
      expect(shownNow(find.byType(Variations)), isTrue);
      expect(shownNow(find.byType(FrameTile)), isFalse);
      SwitchListTile switchOf(String k) => tester.widget(find.byKey(ValueKey(k)));
      expect((switchOf('hotspots').value, switchOf('pins').value), (false, true));
      // Headed, above "This screen", so they do not read as part of it.
      expect(find.text('On the frame'), findsOneWidget);
      expect(
        tester.getRect(find.byKey(const ValueKey('shows heading'))).bottom,
        lessThanOrEqualTo(tester.getRect(find.byKey(const ValueKey('hotspots'))).top),
      );
      expect(
        tester.getRect(find.byKey(const ValueKey('pins'))).bottom,
        lessThanOrEqualTo(tester.getRect(find.text('This screen')).top),
      );
      await tester.tap(find.byKey(const ValueKey('hotspots')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('pins')));
      await tester.pump();
      expect((switchOf('hotspots').value, switchOf('pins').value), (true, false));

      await tester.tap(find.byKey(const ValueKey('panel')));
      await tester.pump();
      expect(shownNow(find.byType(Variations)), isFalse);
      expect(outlined(tester), _homeSpots.length, reason: 'every hotspot outlined now');
      expect(tester.takeException(), isNull);
    });

    String how(WidgetTester tester) =>
        tester.widget<Text>(find.byKey(const ValueKey('preview how'))).data!;

    // Observed on 0.5.31: a phone, which has no C key, was told to press it.
    testWidgets('the panel says tap, and names no C key', (tester) async {
      await pumpCanvas(tester, apiOf(), size: const Size(390, 800));
      await preview(tester, home());
      await tester.tap(find.byKey(const ValueKey('panel')));
      await tester.pump();
      expect(
        how(tester),
        'Tap the app to move through it. To comment, tap the comment button, then what the '
        'comment is about.',
      );
    });

    testWidgets('beside the frame, the panel says click and names the C key, and the bar holds '
        'the switches', (tester) async {
      await pumpCanvas(tester, apiOf(), size: const Size(1400, 900));
      await preview(tester, home());
      expect(find.text('On the frame'), findsNothing, reason: 'the switches are in the bar');
      expect(
        how(tester),
        'Click the app to move through it. To comment, press C, or the comment button, and '
        'click what the comment is about.',
      );
    });

    testWidgets('a thread opens in the panel, and its Show here shows the frame, not the panel', (
      tester,
    ) async {
      final model = await pumpCanvas(
        tester,
        apiOf(marks: [buttonMark('m', settings())]),
        size: const Size(390, 800),
      );
      await preview(tester, home());
      model.select('m');
      await tester.pump();
      expect(shownNow(find.byType(Thread)), isTrue);
      expect(shownNow(find.byType(FrameTile)), isFalse);

      await tester.tap(find.widgetWithText(TextButton, 'Show here'));
      await tester.pump();
      expect(shownNow(find.byType(Thread)), isFalse);
      expect(shownKey(tester), settings());
    });

    testWidgets('opened from a thread in the canvas panel, the frame is shown, not the panel', (
      tester,
    ) async {
      final model = await pumpCanvas(
        tester,
        apiOf(marks: [buttonMark('m', settings())]),
        size: const Size(390, 800),
      );
      model.select('m');
      await tester.pump();
      expect(shownNow(find.byType(SidePanel)), isTrue, reason: 'a comment opened shows the panel');
      await tester.tap(find.byKey(const ValueKey('thread preview')));
      await tester.pump();
      expect(shownNow(find.byType(FrameTile)), isTrue);
      expect(shownNow(find.byType(Thread)), isFalse);
      expect(shownKey(tester), settings());
    });

    testWidgets('closed from the panel, the board is shown, not the canvas panel', (tester) async {
      await pumpCanvas(tester, apiOf(), size: const Size(390, 800));
      await preview(tester, home());
      await tester.tap(find.byKey(const ValueKey('panel')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('preview close')));
      await tester.pump();
      await tester.pump();
      expect(shownNow(find.byType(PreviewView)), isFalse);
      expect(shownNow(find.byType(BoardView)), isTrue);
      expect(shownNow(find.byType(SidePanel)), isFalse);
    });
  });

  testWidgets('a preview of one round is not kept over the next', (tester) async {
    final rounds = [1];
    final files = apiOf().files;
    final api = FakeGalley(roundsList: rounds, files: files);
    final model = await pumpCanvas(tester, api);
    await preview(tester, home());

    // Positive control: the same round read again keeps the preview open.
    await model.load();
    await tester.pump();
    expect(find.byType(PreviewView), findsOneWidget);

    // A new round: the preview's frames are the old round's, so the board shows the new one.
    rounds.add(2);
    await model.load();
    await tester.pump();
    expect((model.state as Shown).n, 2);
    expect(find.byType(PreviewView), findsNothing);
    expect(find.byType(BoardView), findsOneWidget);
  });

  group('the address', () {
    /// The page linking to [key] in round [n], as the canvas writes it.
    Uri linkTo(FrameKey key, {int n = 1}) => PreviewLink.to(page, n: n, frame: key);

    testWidgets('follows the preview: opened, moved, varied, closed; keeping the rest', (
      tester,
    ) async {
      final address = MemoryPageAddress(page);
      await pumpCanvas(tester, apiOf(), address: address);
      expect(address.replaced, isEmpty, reason: 'the board, as linked: nothing to write');

      await preview(tester, home());
      await tapHotspot(tester, 'go#0');
      await choose(tester, 'platform', 'ios');
      await tester.tap(find.byKey(const ValueKey('preview close')));
      await tester.pump();

      expect(address.replaced, [
        linkTo(home()),
        linkTo(settings()),
        linkTo(settings(platform: 'ios')),
        page,
      ]);
    });

    testWidgets('a link opens the preview on its frame', (tester) async {
      final address = MemoryPageAddress(linkTo(home(on: small, platform: 'ios')));
      await pumpCanvas(tester, apiOf(), address: address);

      expect(find.byType(PreviewView), findsOneWidget);
      expect(shownKey(tester), home(on: small, platform: 'ios'));
      expect(snack(tester), isNull);
      expect(address.replaced, isEmpty, reason: 'it already says what is shown');

      // And clicks on from there, as one opened from the board does.
      await tapHotspot(tester, 'go#0');
      expect(address.uri, linkTo(settings(platform: 'ios')));
    });

    testWidgets('a link made in an earlier round opens the frame in this one, and says so', (
      tester,
    ) async {
      final api = FakeGalley(roundsList: [1, 2], files: apiOf().files);
      final address = MemoryPageAddress(linkTo(home(), n: 1));
      await pumpCanvas(tester, api, address: address);

      expect(shownKey(tester), home());
      expect(
        snack(tester),
        'This link was made in round 1. This is the same frame in round 2, '
        'the latest.',
      );
      expect(address.uri, linkTo(home(), n: 2), reason: 'the address says what is shown');
    });

    testWidgets('a link to a frame the round does not have stays on the board, and says so', (
      tester,
    ) async {
      final gone = keyOf('checkout', pixel7, more: {'platform': 'android'});
      final address = MemoryPageAddress(linkTo(gone));
      await pumpCanvas(tester, apiOf(), address: address);

      expect(find.byType(PreviewView), findsNothing);
      expect(find.byType(BoardView), findsOneWidget);
      expect(snack(tester), 'This link is to a frame round 1 does not have: $gone');
      expect(address.uri, page);
    });

    testWidgets('a link it cannot read stays on the board, and says why', (tester) async {
      final address = MemoryPageAddress(Uri.parse('$page&preview=home&round=1'));
      await pumpCanvas(tester, apiOf(), address: address);

      expect(find.byType(PreviewView), findsNothing);
      expect(snack(tester), startsWith("This link's preview could not be read: "));
      expect(snack(tester), contains('is not axis=value'));
      expect(address.uri, page);
    });

    testWidgets('is followed once: a round read again does not reopen a preview closed', (
      tester,
    ) async {
      final address = MemoryPageAddress(linkTo(home()));
      final model = await pumpCanvas(tester, apiOf(), address: address);
      await tester.tap(find.byKey(const ValueKey('preview close')));
      await tester.pump();
      expect(address.uri, page);

      await model.load();
      await tester.pump();
      expect(find.byType(PreviewView), findsNothing);
    });

    testWidgets('drops the preview when a new round drops it', (tester) async {
      final rounds = [1];
      final api = FakeGalley(roundsList: rounds, files: apiOf().files);
      final address = MemoryPageAddress(page);
      final model = await pumpCanvas(tester, api, address: address);
      await preview(tester, home());
      expect(address.uri, linkTo(home()));

      // Read again, while loading: the address keeps the preview until the round is shown.
      final loading = model.load();
      expect(model.state, isA<Loading>());
      expect(address.uri, linkTo(home()));
      await loading;
      await tester.pump();
      expect(address.uri, linkTo(home()), reason: 'the same round keeps the preview');

      rounds.add(2);
      await model.load();
      await tester.pump();
      expect(find.byType(PreviewView), findsNothing);
      expect(address.uri, page);
    });
  });

  group('a page below the fold (DESIGN D25)', () {
    // A long home on the Pixel 7, captured two pages down, the second with more below it not
    // captured; on the small phone, one page, and nothing measured below it (a round packed
    // before 0.5.17).
    FrameKey long({int page = 0, DeviceProfile? on}) =>
        keyOf('home', on ?? pixel7, more: {if (page > 0) FrameKey.scrollAxis: '$page'});
    FakeGalley api() => FakeGalley(
      files: roundFiles(
        [long(page: 1), long(), long(on: small), keyOf('settings', pixel7)],
        below: {
          long(): Below(1200, captured: true),
          long(page: 1): Below(504.4),
          keyOf('settings', pixel7): Below(0),
        },
      ),
    );
    Finder strip(String which) => find.byKey(ValueKey('preview $which'));
    String name(WidgetTester tester) =>
        tester.widget<Text>(find.byKey(const ValueKey('preview name'))).data!;

    testWidgets('a strip at the foot moves down, one at the head moves back up, and the last '
        'says what it did not capture', (tester) async {
      await pumpCanvas(tester, api());
      await preview(tester, long());
      expect(strip('more below'), findsOneWidget);
      expect(strip('back up'), findsNothing, reason: 'the first page: nothing above');
      expect(strip('not captured below'), findsNothing);
      // Beside the frame, not over it: nothing of the phone is hidden.
      final frame = tester.getRect(find.byType(FrameTile));
      expect(tester.getRect(strip('more below')).top, greaterThanOrEqualTo(frame.bottom));
      // And within the window: the room for it is kept, not taken from below the stage. The
      // window is short enough here that the frame's height sets its scale.
      expect(
        tester.getRect(strip('more below')).bottom,
        lessThanOrEqualTo(tester.view.physicalSize.height),
      );

      await tester.tap(strip('more below'));
      await tester.pump();
      expect(shownKey(tester), long(page: 1));
      expect(name(tester), startsWith('home · base · scrolled down 1 page'));
      expect(strip('more below'), findsNothing);
      expect(tester.getRect(strip('back up')).bottom, lessThanOrEqualTo(frame.top));
      expect(
        find.descendant(of: strip('not captured below'), matching: find.byType(Text)),
        findsOneWidget,
      );
      expect(
        find.text('About 504 pt more below, which this round did not capture.'),
        findsOneWidget,
      );
      // The phone stays where it was: the strips' room is kept on every page.
      expect(tester.getRect(find.byType(FrameTile)), frame);

      await tester.tap(strip('back up'));
      await tester.pump();
      expect(shownKey(tester), long());
      expect(
        tester.widget<IconButton>(find.byKey(const ValueKey('preview back'))).onPressed,
        isNull,
        reason: 'a page moved is not a step back',
      );
    });

    testWidgets('a frame that ends at the fold, or measured nothing below, has no strip', (
      tester,
    ) async {
      await pumpCanvas(tester, api());
      for (final key in [keyOf('settings', pixel7), long(on: small)]) {
        await preview(tester, key);
        expect(shownKey(tester), key);
        expect(strip('more below'), findsNothing, reason: '$key');
        expect(strip('not captured below'), findsNothing, reason: '$key');
        expect(strip('back up'), findsNothing, reason: '$key');
        await tester.tap(find.byKey(const ValueKey('preview close')));
        await tester.pump();
      }
    });

    testWidgets('the wheel moves a page at a time, and so do Page Down and Page Up', (
      tester,
    ) async {
      await pumpCanvas(tester, api());
      await preview(tester, long());
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      pointer.hover(tester.getCenter(find.byType(FrameTile)));
      Future<void> wheel(double dy, int ms) async {
        await tester.sendEventToBinding(
          pointer.scroll(Offset(0, dy), timeStamp: Duration(milliseconds: ms)),
        );
        await tester.pump();
      }

      await wheel(100, 0);
      expect(shownKey(tester), long(page: 1));
      await wheel(100, 1000);
      expect(shownKey(tester), long(page: 1), reason: 'the last page captured');
      await wheel(-100, 2000);
      expect(shownKey(tester), long());

      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pump();
      expect(shownKey(tester), long(page: 1));
      await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
      await tester.pump();
      expect(shownKey(tester), long());
    });
  });
}
