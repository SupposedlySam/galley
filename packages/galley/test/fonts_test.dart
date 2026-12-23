import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/fonts.dart';

const _black = TextStyle(color: Color(0xFF000000), fontSize: 14);

/// Emoji in a frame (DESIGN D45). Each claim of the finding is checked against the pixels: an
/// emoji font draws in colour, and every other thing on these frames is black on white, so a
/// frame with colour drew its emoji and one without drew boxes.
void main() {
  late GalleyFonts fonts;
  late Directory tmp;
  setUpAll(() async {
    fonts = await GalleyFonts.load();
    tmp = Directory.systemTemp.createTempSync('galley_fonts_');
  });
  tearDownAll(() => tmp.deleteSync(recursive: true));

  final installed = GalleyFonts.emojiFontsIn(GalleyFonts.fontDirectories).keys.toList();
  final noFont = installed.isEmpty ? 'this machine has no emoji font' : null;
  final boundary = GlobalKey();

  Future<({bool coloured, List<String> findings})> show(
    WidgetTester tester,
    Widget child, {
    List<String>? themeFallback,
    GalleyFonts? of,
  }) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RepaintBoundary(
          key: boundary,
          child: ColoredBox(
            color: const Color(0xFFFFFFFF),
            // What a theme gives its text.
            child: DefaultTextStyle(
              style: _black.copyWith(fontFamily: 'Roboto', fontFamilyFallback: themeFallback),
              child: child,
            ),
          ),
        ),
      ),
    );
    final coloured = await tester.runAsync(() async {
      final object = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await object.toImage();
      final d = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      image.dispose();
      for (var i = 0; i < d.lengthInBytes; i += 4) {
        if ((d.getUint8(i) - d.getUint8(i + 2)).abs() > 40) return true;
      }
      return false;
    });
    final found = (of ?? fonts).missingIn(tester.binding.renderViews.single);
    return (
      coloured: coloured!,
      findings: [
        for (final f in found)
          if (f.kind == 'emoji-font') f.message,
      ],
    );
  }

  const text = 'Nice 👍';

  testWidgets('emoji is drawn in colour when the theme names the machine\'s emoji font', (
    tester,
  ) async {
    final it = await show(tester, const Text(text), themeFallback: installed);
    expect(it.coloured, isTrue);
    expect(it.findings, isEmpty);
  }, skip: noFont != null);

  testWidgets('emoji whose style names no emoji font is a finding, saying what to name', (
    tester,
  ) async {
    final it = await show(tester, const Text(text));
    expect(it.coloured, isFalse, reason: 'boxes');
    expect(it.findings.single, startsWith('1 text span(s) have emoji'));
    expect(it.findings.single, contains('Name "${installed.join('", "')}"'));
  }, skip: noFont != null);

  testWidgets('a child span that names its own family loses its parent\'s fallback, and one that '
      'does not keeps it, as drawn', (tester) async {
    for (final (style, draws) in [
      (const TextStyle(fontWeight: FontWeight.bold), true),
      (const TextStyle(fontFamilyFallback: []), true),
      (const TextStyle(fontFamily: 'Roboto'), false),
      (TextStyle(fontFamily: 'Roboto', fontFamilyFallback: installed), true),
      (const TextStyle(fontFamilyFallback: ['Roboto']), false),
    ]) {
      final it = await show(
        tester,
        Text.rich(
          TextSpan(
            text: 'Nice ',
            children: [TextSpan(text: '👍', style: style)],
          ),
        ),
        themeFallback: installed,
      );
      expect(it.coloured, draws, reason: '$style');
      expect(it.findings, hasLength(draws ? 0 : 1), reason: '$style');
    }
  }, skip: noFont != null);

  testWidgets('a style that does not inherit the theme is a finding under it', (tester) async {
    final it = await show(
      tester,
      Text(
        text,
        style: _black.copyWith(
          inherit: false,
          fontFamily: 'Roboto',
          textBaseline: TextBaseline.alphabetic,
        ),
      ),
      themeFallback: installed,
    );
    expect(it.coloured, isFalse);
    expect(it.findings, hasLength(1));
  }, skip: noFont != null);

  testWidgets('what is an emoji: those shown so by default or by U+FE0F, and no other text', (
    tester,
  ) async {
    for (final (text, emoji) in [
      ('☕', true),
      ('❤\u{FE0F}', true),
      ('👩🏽‍🍳', true),
      ('🇳🇱', true),
      ('1\u{FE0F}\u{20E3}', true),
      ('❤', false),
      ('12 # * © ™', false),
      ('Café — “naïve”', false),
      ('', false),
    ]) {
      expect(
        (await show(tester, Text(text))).findings,
        hasLength(emoji ? 1 : 0),
        reason: '"$text"',
      );
    }
  });

  testWidgets('on a machine with no emoji font, the finding and the notes say so', (tester) async {
    final none = (await tester.runAsync(() => GalleyFonts.load(emojiFrom: const [])))!;
    expect(none.loaded, isNot(contains(anyOf(GalleyFonts.emojiFamilies))));
    expect(none.notes, contains(startsWith('no emoji font is installed')));
    final it = await show(tester, const Text(text), of: none);
    expect(it.findings.single, contains('No emoji font is installed'));
    expect(it.findings.single, isNot(contains('Name "')));
  });

  test('finds each emoji font by its file, at any depth, and passes over what it cannot read', () {
    File('${tmp.path}/a/noto/NotoColorEmoji.ttf').createSync(recursive: true);
    File('${tmp.path}/b/NotoColorEmoji.ttf').createSync(recursive: true);
    File('${tmp.path}/b/Apple Color Emoji.ttc').createSync();
    File('${tmp.path}/b/NotoSans.ttf').createSync();
    final found = GalleyFonts.emojiFontsIn([
      '${tmp.path}/absent',
      '${tmp.path}/a',
      '${tmp.path}/b',
    ]);
    expect(found.map((family, file) => MapEntry(family, file.path)), {
      'Noto Color Emoji': '${tmp.path}/a/noto/NotoColorEmoji.ttf',
      'Apple Color Emoji': '${tmp.path}/b/Apple Color Emoji.ttc',
    });
  });
}
