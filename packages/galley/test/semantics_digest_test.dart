import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/capture.dart';
import 'package:galley/src/semantics_digest.dart';

/// [child] on a white screen, laid out from its top left, as a frame is.
Widget _screen(Widget child) => Directionality(
  textDirection: TextDirection.ltr,
  child: ColoredBox(
    color: const Color(0xFFFFFFFF),
    child: Align(alignment: Alignment.topLeft, child: child),
  ),
);

/// A 20-pixel square drawn at the top left of a tap area [width] wide, labelled [label].
Widget _button({String label = 'Open cart', double width = 48, VoidCallback? onTap}) => Semantics(
  label: label,
  button: true,
  child: SizedBox(
    width: width,
    height: 48,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap ?? () {},
      child: const Align(
        alignment: Alignment.topLeft,
        child: SizedBox.square(dimension: 20, child: ColoredBox(color: Color(0xFF2050A0))),
      ),
    ),
  ),
);

/// The digests of the pixels and of the semantics of [widget], pumped.
Future<(String, String?)> _read(WidgetTester tester, Widget widget) async {
  await tester.pumpWidget(_screen(widget));
  final pixels = await FramePixels.capture(tester);
  return (pixels.digest, semanticsDigest(tester));
}

void main() {
  group('semanticsDigest (DESIGN D37)', () {
    testWidgets('differs where no pixel does: a label, a hit area, an action', (tester) async {
      final (pixels, semantics) = await _read(tester, _button());
      expect(semantics, matches(RegExp(r'^[0-9a-f]{64}$')));
      final unseen = {
        'a label a screen reader says': _button(label: 'Open basket'),
        'a hit area wider than what is drawn': _button(width: 96),
        'a long press offered': GestureDetector(onLongPress: () {}, child: _button()),
      };
      final digests = <String?>{semantics};
      for (final MapEntry(key: why, value: widget) in unseen.entries) {
        final (p, s) = await _read(tester, widget);
        // The population: each change is one no pixel shows, or this test proves nothing.
        expect(p, pixels, reason: '$why: the pixels must be the same');
        expect(s, isNot(semantics), reason: why);
        digests.add(s);
      }
      expect(digests, hasLength(4), reason: 'each change reads apart from the others too');
    });

    testWidgets('is the same for the same screen rendered again, whose nodes count up', (
      tester,
    ) async {
      final (_, first) = await _read(tester, _button());
      final firstId = tester.getSemantics(find.byType(GestureDetector)).id;
      await tester.pumpWidget(const SizedBox());
      final (_, again) = await _read(tester, _button());
      expect(tester.getSemantics(find.byType(GestureDetector)).id, isNot(firstId));
      expect(again, first);
    });

    testWidgets('is the same when only the widgets around it change, and nothing on screen', (
      tester,
    ) async {
      final (pixels, semantics) = await _read(tester, _button());
      final (p, s) = await _read(
        tester,
        Padding(
          padding: EdgeInsets.zero,
          child: KeyedSubtree(child: _button()),
        ),
      );
      expect(p, pixels);
      expect(s, semantics);
    });

    testWidgets("leaves out what is off screen, as a list's rows in its cache extent", (
      tester,
    ) async {
      // Rows of 100 pixels in a 600-pixel view: row 7 is built, in the cache extent, and not
      // shown. The frame below it (DESIGN D25) is where a change to it is seen.
      Widget list(String last) => SizedBox(
        height: 600,
        width: 200,
        child: ListView(
          children: [
            for (var i = 0; i < 7; i++) SizedBox(height: 100, child: Text('Row $i')),
            SizedBox(height: 100, child: Text(last)),
          ],
        ),
      );
      final (pixels, semantics) = await _read(tester, list('Row 7'));
      expect(find.text('Row 7', skipOffstage: false), findsOneWidget, reason: 'it is built');
      final (p, s) = await _read(tester, list('Row seven'));
      expect(p, pixels);
      expect(s, semantics);
    });

    testWidgets('is none when semantics are off, never a digest of nothing', (tester) async {
      await tester.pumpWidget(_screen(_button()));
      expect(semanticsDigest(tester), isNull);
    }, semanticsEnabled: false);
  });
}
