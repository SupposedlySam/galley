import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:galley_core/galley_core.dart';

/// Loads the app's real fonts into the test engine, and says which text did not get one.
///
/// **Why.** Under `flutter test`, a family that was never loaded is drawn in the test font,
/// which draws every glyph as a box. A design review of boxes reviews nothing. So every
/// family in the app's `FontManifest.json` is loaded, and so is Roboto from the SDK. Roboto is
/// Material's Android default (`Typography`), and it is not in an app's manifest.
///
/// **What is still missing is said, not hidden.** [missingIn] lists each family that text on
/// the frame asked for and that was not loaded, as a finding on the card. Text that names no
/// family at all also gets one: on a device it is drawn in the platform's font, here in the
/// test font.
///
/// **Emoji (DESIGN D45).** A device falls back to its emoji font for text that names none. The
/// test engine falls back to nothing, so the machine's emoji font is loaded under its own name
/// ([emojiFamilies]), and a style draws from it only by naming it in `fontFamilyFallback`. That
/// is the app's to do, in its theme: naming it changes nothing on a device, which draws from
/// that font anyway, or does not have it. Emoji whose style names no font that has them is a
/// finding.
final class GalleyFonts {
  GalleyFonts._(this.loaded, this.notes, this._drawEmoji);

  /// The test engine's own font. Text drawn in it is boxes.
  static const testFont = 'FlutterTest';

  /// The emoji fonts looked for on the machine, by the family each is loaded under: its own
  /// name, so that a style naming it means the same font on a device that has it.
  static const emojiFamilies = ['Apple Color Emoji', 'Noto Color Emoji'];

  /// Where fonts are installed: macOS's, then the usual places on Linux.
  static List<String> get fontDirectories => [
    '/System/Library/Fonts',
    '/usr/share/fonts',
    '/usr/local/share/fonts',
    if (Platform.environment['HOME'] case final home?) ...[
      '$home/.local/share/fonts',
      '$home/.fonts',
    ],
  ];

  /// The machine's emoji fonts under [directories], by family: `Apple Color Emoji.ttc` and
  /// `NotoColorEmoji.ttf`, each the first found. A directory that is absent or cannot be read
  /// holds none.
  ///
  /// Read from the machine and never bundled: Apple's may not be redistributed, and a bundled
  /// Noto would add its 10 MB to every app that adopts Galley.
  static Map<String, File> emojiFontsIn(List<String> directories) {
    const files = {
      'Apple Color Emoji.ttc': 'Apple Color Emoji',
      'NotoColorEmoji.ttf': 'Noto Color Emoji',
    };
    final found = <String, File>{};
    for (final directory in directories) {
      try {
        for (final file in Directory(directory).listSync(recursive: true).whereType<File>()) {
          if (files[file.uri.pathSegments.last] case final family?) {
            found.putIfAbsent(family, () => file);
          }
        }
      } on FileSystemException {
        continue;
      }
    }
    return found;
  }

  /// Loads every family, and the emoji fonts under [emojiFrom] ([fontDirectories] unless
  /// given). Call once, from `setUpAll`.
  static Future<GalleyFonts> load({List<String>? emojiFrom}) async {
    final loaded = <String>{};
    final notes = <String>[];
    final manifest = await _manifest();
    for (final entry in manifest) {
      final family = entry.family;
      final loader = FontLoader(family);
      for (final asset in entry.assets) {
        loader.addFont(rootBundle.load(asset));
      }
      await loader.load();
      loaded.add(family);
    }

    final root = Platform.environment['FLUTTER_ROOT'];
    final roboto = root == null ? null : Directory('$root/bin/cache/artifacts/material_fonts');
    if (roboto != null && roboto.existsSync()) {
      final loader = FontLoader('Roboto');
      final files = roboto
          .listSync()
          .whereType<File>()
          .where((f) => f.path.split('/').last.startsWith('Roboto-'))
          .toList();
      for (final file in files) {
        loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
      }
      if (files.isNotEmpty) {
        await loader.load();
        loaded.add('Roboto');
      }
    } else {
      notes.add(
        'Roboto was not loaded: FLUTTER_ROOT is ${root == null ? 'unset' : 'without material_fonts'}',
      );
    }

    final emoji = emojiFontsIn(emojiFrom ?? fontDirectories);
    for (final MapEntry(key: family, value: file) in emoji.entries) {
      final loader = FontLoader(family)
        ..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
      await loader.load();
      loaded.add(family);
    }
    if (emoji.isEmpty) {
      notes.add('no emoji font is installed: looked for ${emojiFamilies.join(' and ')}');
    }
    return GalleyFonts._(Set.unmodifiable(loaded), List.unmodifiable(notes), {
      for (final family in loaded)
        if (await _drawsEmoji(family)) family,
    });
  }

  /// Whether [family] has emoji: it draws one otherwise than it draws U+10FFFF, which is no
  /// character, so no font has it. Asked of the pixels and not of the name, since an app may
  /// ship an emoji font under any.
  static Future<bool> _drawsEmoji(String family) async {
    Future<ByteData> draw(String text) async {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(fontFamily: family, fontSize: 20),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final recorder = ui.PictureRecorder();
      painter.paint(Canvas(recorder), Offset.zero);
      painter.dispose();
      final picture = recorder.endRecording();
      final image = await picture.toImage(40, 40);
      picture.dispose();
      final bytes = (await image.toByteData())!;
      image.dispose();
      return bytes;
    }

    return !listEquals(
      Uint8List.sublistView(await draw('\u{1F600}')),
      Uint8List.sublistView(await draw('\u{10FFFF}')),
    );
  }

  /// Text a device draws from its emoji font: a character shown as an emoji by default, or one
  /// asked to be by U+FE0F. A digit or `©` alone is text.
  // The lint does not know Emoji_Presentation; the engine does, and fonts_test matches by it.
  // ignore: valid_regexps
  static final _emoji = RegExp(r'\p{Emoji_Presentation}|\p{Emoji}\u{FE0F}', unicode: true);

  /// The families that were loaded.
  final Set<String> loaded;

  /// What could not be loaded, and why.
  final List<String> notes;

  /// Those of [loaded] that have emoji.
  final Set<String> _drawEmoji;

  /// One finding for each family the text under [root] asked for and did not get.
  List<Finding> missingIn(RenderObject root) {
    final missing = <String, int>{};
    var unnamed = 0;
    var boxedEmoji = 0;

    // [fonts] is what the engine draws a span from: its family, then its fallbacks. A span that
    // names a family replaces its parent's fallbacks too, even when it names none of its own
    // (measured 2026-12-23: emoji in such a child is a box under a parent that draws it).
    void span(InlineSpan s, String? inherited, List<String> fonts) {
      final style = s.style;
      final family = style?.fontFamily ?? inherited;
      final fallback = style?.fontFamilyFallback ?? const [];
      if (style?.fontFamily != null || fallback.isNotEmpty) {
        fonts = [?style?.fontFamily, ...fallback];
      }
      if (s is TextSpan && _emoji.hasMatch(s.text ?? '') && !fonts.any(_drawEmoji.contains)) {
        boxedEmoji++;
      }
      if (s is TextSpan && (s.text?.trim().isNotEmpty ?? false)) {
        if (family == null) {
          unnamed++;
        } else if (!loaded.contains(family) && family != testFont) {
          missing[family] = (missing[family] ?? 0) + 1;
        }
      }
      s.visitDirectChildren((child) {
        span(child, family, fonts);
        return true;
      });
    }

    void visit(RenderObject r) {
      if (r is RenderParagraph) span(r.text, null, const []);
      r.visitChildren(visit);
    }

    visit(root);
    return [
      for (final MapEntry(key: family, value: count) in missing.entries)
        Finding(
          kind: 'missing-font',
          message:
              '$count text span(s) ask for "$family", which is not in the font manifest; they '
              'are drawn in a fallback',
        ),
      if (unnamed > 0)
        Finding(
          kind: 'default-font',
          message:
              '$unnamed text span(s) name no font family. A device draws them in its own font; '
              'this frame draws them in the test font',
        ),
      if (boxedEmoji > 0)
        Finding(
          kind: 'emoji-font',
          message:
              '$boxedEmoji text span(s) have emoji and name no font that has them, so they are '
              'drawn as boxes; a device draws them. ${_emojiRemedy()}',
        ),
    ];
  }

  String _emojiRemedy() {
    final here = emojiFamilies.where(loaded.contains);
    return here.isEmpty
        ? 'No emoji font is installed on the machine that rendered this'
        : 'Name "${here.join('", "')}" in their fontFamilyFallback, as in ThemeData\'s';
  }

  static Future<List<({String family, List<String> assets})>> _manifest() async {
    final String text;
    try {
      text = await rootBundle.loadString('FontManifest.json');
    } on FlutterError {
      // An app with no fonts of its own and no Material icons has no manifest.
      return const [];
    }
    final json = jsonDecode(text);
    if (json is! List<Object?>) throw const FormatException('FontManifest.json: not a list');
    return [
      for (final (i, e) in json.indexed)
        () {
          final r = JsonReader(e, 'FontManifest.json[$i]');
          return (
            family: r.string('family'),
            assets: [
              for (final (j, f) in r.list('fonts').indexed)
                JsonReader(f, 'FontManifest.json[$i].fonts[$j]').string('asset'),
            ],
          );
        }(),
    ];
  }
}
