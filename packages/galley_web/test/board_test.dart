import 'package:flutter_test/flutter_test.dart';
import 'package:galley_core/galley_core.dart';
import 'package:galley_web/src/board.dart';

import 'support.dart';

void main() {
  // `me` first, as the app's plan lists it: rows follow the round's order, not the alphabet.
  final frames = [
    frameOf('me', pixel7),
    frameOf('coffees', pixel7),
    frameOf('coffees', small),
    frameOf('coffees.detail', pixel7),
  ];

  group('Board.of', () {
    final board = Board.of(frames);

    test('rows are flows and columns are states, in the round order', () {
      expect(board.rows.map((r) => r.flow), ['me', 'coffees']);
      expect(
        [
          for (final r in board.rows) [for (final c in r.columns) c.state],
        ],
        [
          ['me · base'],
          ['coffees · base', 'coffees.detail · base'],
        ],
      );
    });

    test('every frame has a tile, at its logical size, with the gaps between', () {
      // Worked by hand from the constants: row label 72, column label 40, tile label 28,
      // bezel 10, tile gap 24, column gap 96, row gap 160. A row is as tall as its tallest
      // tile, the 914-pixel Pixel 7: 72 + 40 + 28 + 2 × 10 + 914 = 1074.
      expect(
        [for (final t in board.tiles) (t.frame.record.key, t.screen)],
        [
          (frames[0].record.key, const LogicalRect(10, 150, 411, 914)),
          (frames[1].record.key, const LogicalRect(10, 1384, 411, 914)),
          (frames[2].record.key, const LogicalRect(465, 1384, 360, 640)),
          (frames[3].record.key, const LogicalRect(941, 1384, 411, 914)),
        ],
      );
      expect(board.rows.map((r) => r.rect), const [
        LogicalRect(0, 0, 431, 1074),
        LogicalRect(0, 1234, 1362, 1074),
      ]);
      expect((board.width, board.height), (1362.0, 2308.0));
    });

    test("a caption is the device's name, never its id beside it", () {
      expect(board.varying, ['device']);
      expect(board.tiles.map((t) => t.caption), ['Pixel 7', 'Pixel 7', 'Small phone', 'Pixel 7']);
    });

    test('tileOf finds each frame, and nothing for a frame the round lacks', () {
      for (final f in frames) {
        expect(board.tileOf(f.record.key)?.frame, same(f));
      }
      expect(board.tileOf(keyOf('gone', pixel7)), isNull);
    });
  });

  test(
    'the other axes that vary follow the device in a caption; one that does not is left out',
    () {
      final board = Board.of([
        frameOf('home', pixel7, more: {'text-scale': '1.0', 'locale': 'en'}),
        frameOf('home', pixel7, more: {'text-scale': '2.0', 'locale': 'en'}),
      ]);
      expect(board.varying, ['text-scale']);
      expect(board.tiles.map((t) => t.caption), ['Pixel 7 · 1.0', 'Pixel 7 · 2.0']);
    },
  );

  test('an empty round is an empty board', () {
    final board = Board.of(const []);
    expect(board.rows, isEmpty);
    expect((board.width, board.height), (0.0, 0.0));
  });

  group('names', () {
    final board = Board.of([
      frameOf('root', pixel7, uri: Uri.parse('/')),
      frameOf('bloom', pixel7, screenName: 'The Batch'),
      frameOf('bloom', pixel7, scenario: 'empty', screenName: 'The Batch'),
      frameOf('bloom.staff', pixel7),
      frameOf('bloom.tins', pixel7, screenName: 'The Batch'),
      frameOf('root', pixel7, scenario: 'routed'),
    ]);

    test('a row is named by its root screen, a column by its screen, and `/` is home', () {
      expect(board.rows.map((r) => (r.flow, r.name)), [('root', 'home'), ('bloom', 'The Batch')]);
      expect(
        [
          for (final r in board.rows) [for (final c in r.columns) c.state],
        ],
        [
          // The second is a route `/root`, not the app's root: it keeps its id.
          ['home · base', 'root · routed'],
          ['The Batch · base', 'The Batch · empty', 'bloom.staff · base', 'The Batch · base'],
        ],
      );
    });

    test('columns are grouped by id, so two screens with one name stay apart', () {
      expect(board.rows[1].columns, hasLength(4));
      expect(board.tiles, hasLength(6));
    });

    test("nameOf says a frame's name, and a frame the board lacks by its id", () {
      expect(board.nameOf(keyOf('bloom', pixel7)), 'The Batch · base · pixel-7');
      expect(board.nameOf(keyOf('root', pixel7)), 'home · base · pixel-7');
      expect(board.nameOf(keyOf('gone', pixel7)), 'gone · base · pixel-7');
    });
  });

  group('the screen after a tap (DESIGN D23)', () {
    final menu = Hotspot(
      id: 'lib/x.dart:2:2#0',
      rect: const LogicalRect(0, 0, 10, 10),
      label: 'Menu',
      leads: ChangesHere.captured('aaaa000011112222'),
    );
    final sheet = Hotspot(
      id: 'lib/x.dart:3:3#0',
      rect: const LogicalRect(0, 0, 10, 10),
      leads: ChangesHere.captured('bbbb000011112222'),
    );
    RoundFrame after(Hotspot tap, DeviceProfile on) => frameOf(
      'home',
      on,
      more: {FrameKey.afterAxis: (tap.leads as ChangesHere).after!},
      after: tap,
    );
    // As the packer writes them: each frame, then the screens after its taps.
    final board = Board.of([
      frameOf('home', pixel7),
      after(menu, pixel7),
      after(sheet, pixel7),
      frameOf('home', small),
      after(menu, small),
      frameOf('settings', pixel7),
    ]);

    test('is a column of its own beside its screen, headed with what was tapped', () {
      expect(
        [for (final c in board.rows.first.columns) c.state],
        [
          'home · base',
          'home · base · after tapping \u201cMenu\u201d',
          // Unnamed by the app: its id, so two such taps are still told apart.
          'home · base · after tapping lib/x.dart:3:3#0',
        ],
      );
      expect(board.rows[1].columns.single.state, 'settings · base');
      expect(
        [for (final t in board.rows.first.columns[1].tiles) t.frame.record.key],
        [after(menu, pixel7).record.key, after(menu, small).record.key],
      );
    });

    test('is never a caption: the column says it', () {
      expect(board.varying, ['device']);
      expect(board.rows.first.columns[1].tiles.map((t) => t.caption), ['Pixel 7', 'Small phone']);
    });

    test('is named with its tap, and by its value when the board lacks it', () {
      expect(
        board.nameOf(after(menu, pixel7).record.key),
        'home · base · after tapping \u201cMenu\u201d · pixel-7',
      );
      final gone = keyOf('home', pixel7, more: {FrameKey.afterAxis: 'cccc000011112222'});
      expect(board.nameOf(gone), 'home · base · after tapping cccc000011112222 · pixel-7');
    });

    test('two taps deep, is named with each tap in order, and by value where the board lacks '
        'one', () {
      final oat = Hotspot(
        id: 'lib/x.dart:6:6#0',
        rect: const LogicalRect(0, 0, 10, 10),
        label: 'Oat',
        leads: ChangesHere.captured('aaaa000011112222.eeee000011112222'),
      );
      final chained = after(oat, pixel7);
      final whole = Board.of([frameOf('home', pixel7), after(menu, pixel7), chained]);
      expect(
        whole.rows.single.columns.map((c) => c.state).last,
        'home · base · after tapping \u201cMenu\u201d, then \u201cOat\u201d',
      );
      expect(
        whole.nameOf(chained.record.key),
        'home · base · after tapping \u201cMenu\u201d, then \u201cOat\u201d · pixel-7',
      );
      // The frame between missing: its tap by its value, never left out.
      final gap = Board.of([frameOf('home', pixel7), chained]);
      expect(
        gap.nameOf(chained.record.key),
        'home · base · after tapping aaaa000011112222, then \u201cOat\u201d · pixel-7',
      );
      final gone = keyOf('home', pixel7, more: {FrameKey.afterAxis: 'aaaa000011112222.ffff'});
      expect(
        whole.nameOf(gone),
        'home · base · after tapping \u201cMenu\u201d, then ffff · pixel-7',
        reason: 'not on the board: its own tap by its value, the one before by its name',
      );
    });

    // Observed on the first adopting app: a card merges its children's semantics, so a tap on
    // it had every line in the card for a label, and the preview's title ran to several.
    test('is named on one line when its tap\'s label is many', () {
      final card = Hotspot(
        id: 'lib/x.dart:4:4#0',
        rect: const LogicalRect(0, 0, 10, 10),
        label: 'Espresso\nTwo shots, 36 g out\nPull',
        leads: ChangesHere.captured('dddd000011112222'),
      );
      final named = Board.of([frameOf('home', pixel7), after(card, pixel7)]);
      expect(
        named.nameOf(after(card, pixel7).record.key),
        'home · base · after tapping \u201cEspresso\u201d · pixel-7',
      );
      expect(tapName(card, unnamed: 'this'), '\u201cEspresso\u201d');
      final blank = Hotspot(id: 'b', rect: card.rect, label: ' \n', leads: const StaysHere());
      expect(
        tapName(blank, unnamed: 'this'),
        'this',
        reason: 'a label with no words names nothing',
      );
    });
  });

  group('a page below the fold (DESIGN D25)', () {
    final open = Hotspot(
      id: 'lib/x.dart:7:7#0',
      rect: const LogicalRect(0, 0, 10, 10),
      label: 'Open',
      leads: ChangesHere.captured('aaaa000011112222'),
    );
    RoundFrame page(int n, DeviceProfile on, {Hotspot? tapped}) => frameOf(
      'home',
      on,
      more: {
        if (n > 0) FrameKey.scrollAxis: '$n',
        if (tapped != null) FrameKey.afterAxis: (tapped.leads as ChangesHere).after!,
      },
      after: tapped,
    );
    // As the packer writes them: each page, then the screens after its taps.
    final board = Board.of([
      page(0, pixel7),
      page(1, pixel7),
      page(1, pixel7, tapped: open),
      page(2, pixel7),
      page(0, small),
      page(1, small),
    ]);

    test('is a column of its own after its screen, headed with how far down, by pages', () {
      expect(
        [for (final c in board.rows.single.columns) c.state],
        [
          'home · base',
          'home · base · scrolled down 1 page',
          'home · base · scrolled down 1 page · after tapping \u201cOpen\u201d',
          'home · base · scrolled down 2 pages',
        ],
      );
      expect(
        [for (final t in board.rows.single.columns[1].tiles) t.frame.record.key],
        [page(1, pixel7).record.key, page(1, small).record.key],
      );
    });

    test('is never a caption, and is named with its page before its tap', () {
      expect(board.varying, ['device']);
      expect(board.rows.single.columns[1].tiles.map((t) => t.caption), ['Pixel 7', 'Small phone']);
      expect(
        board.nameOf(page(1, pixel7, tapped: open).record.key),
        'home · base · scrolled down 1 page · after tapping \u201cOpen\u201d · pixel-7',
      );
      expect(board.nameOf(page(0, pixel7).record.key), 'home · base · pixel-7');
    });

    test('names a page by pages, one or many', () {
      expect(pageName(1), 'scrolled down 1 page');
      expect(pageName(3), 'scrolled down 3 pages');
    });
  });

  group('start', () {
    final menu = Hotspot(
      id: 'm',
      rect: const LogicalRect(0, 0, 10, 10),
      leads: ChangesHere.captured('aaaa000011112222'),
    );
    RoundFrame root({DeviceProfile? on, Hotspot? after}) => frameOf(
      'root',
      on ?? pixel7,
      uri: Uri.parse('/'),
      more: {FrameKey.afterAxis: ?(after?.leads as ChangesHere?)?.after},
      after: after,
    );

    test("is the app's root as it opens, wherever the round lists it", () {
      final b = Board.of([frameOf('settings', pixel7), root(after: menu), root(on: small), root()]);
      expect(b.start, root(on: small).record.key, reason: 'the first column with it, first');
      expect(b.start, isNot(root(after: menu).record.key));
    });
    test('is the first frame when the round has no root', () {
      final b = Board.of([frameOf('settings', pixel7), frameOf('menu', pixel7)]);
      expect(b.start, keyOf('settings', pixel7));
    });
    test('is not a root with a query, or a route named root', () {
      final b = Board.of([
        frameOf('a', pixel7),
        frameOf('b', pixel7, uri: Uri.parse('/?tab=2')),
        frameOf('root', pixel7),
      ]);
      expect(b.start, keyOf('a', pixel7));
    });
    test('is none for no frames', () => expect(Board.of(const []).start, isNull));
  });

  test('a flow is the first segment of the screen, or says there is no screen', () {
    expect(Board.flowOf(FrameKey({'screen': 'bloom.staff.packing'})), 'bloom');
    expect(Board.flowOf(FrameKey({'screen': 'bloom'})), 'bloom');
    expect(Board.flowOf(FrameKey({'device': 'pixel-7'})), '(no screen)');
  });
}
