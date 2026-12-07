import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley_core/galley_core.dart';

/// Records a mounted frame's widgets as a [FrameTree] (DESIGN D4).
///
/// **Which widgets.** Only those constructed in the app's own source: widgets whose creation
/// location is under one of [roots]. That is the widget inspector's "summary tree", the widgets a
/// developer wrote, and it is what a designer means by "this button".
///
/// Rejected: every element that owns a box. Then the deepest node under a pin is a framework
/// `RichText` or `_InkFeatures`. Its creation location is inside Flutter, shared by every `Text`
/// on the screen, so it anchors no better than an index path.
///
/// **The root** is synthetic: a `Frame` node covering the whole view, with path `[]`. The app's
/// outermost recorded widgets are its children. A pin on bare background anchors to it.
final class TreeRecorder {
  /// A recorder that keeps widgets constructed under [sourceRoots], directories relative to
  /// [packageRoot], the absolute path of the package `flutter test` runs in. Packages in the pub
  /// cache and the Flutter SDK are never kept, even when a root contains them.
  TreeRecorder({required String packageRoot, required List<String> sourceRoots})
    : this._(packageRoot.endsWith('/') ? packageRoot : '$packageRoot/', sourceRoots);

  TreeRecorder._(this.packageRoot, List<String> sourceRoots)
    : roots = List.unmodifiable([for (final r in sourceRoots) '$packageRoot$r']);

  /// The package's absolute path, ending in `/`.
  final String packageRoot;

  /// The source directories whose widgets count as the app's, as absolute paths.
  final List<String> roots;

  /// The type name of the synthetic root.
  static const rootType = 'Frame';

  /// The tree of [tester]'s current frame.
  ///
  /// Throws a [StateError] when no widget's location can be read, as when widget-creation
  /// tracking is off. The tree would be the root alone, and an empty tree must never read as a
  /// screen with nothing on it.
  ///
  /// The check reads a location the way [locationOf] does, from a widget constructed here, rather
  /// than asking `isWidgetCreationTracked`. Observed on Flutter 3.47: tracking reported on while
  /// `CreationLocation.of` answered null for every widget, and every tree came back as the root
  /// alone, 0 of 32 frames with a widget in them. A check about tracking passed while the route
  /// actually used to read locations failed; this one tests the route itself.
  FrameTree record(WidgetTester tester) {
    if (_creationLocation(const _Probe()) == null) {
      throw StateError(
        'no widget has a creation location, so Galley cannot tell which widgets are the app\'s. '
        'Run under `flutter test` without --no-track-widget-creation.',
      );
    }
    final view = tester.view;
    final bounds = LogicalRect(
      0,
      0,
      view.physicalSize.width / view.devicePixelRatio,
      view.physicalSize.height / view.devicePixelRatio,
    );
    final nodes = <WidgetNode>[WidgetNode(indexPath: const [], type: rootType, rect: bounds)];
    final childCounts = <String, int>{};
    final clips = _Clips();

    void visit(Element element, List<int> parentPath) {
      var path = parentPath;
      final node = _nodeFor(element, parentPath, childCounts, clips);
      if (node != null) {
        nodes.add(node);
        path = node.indexPath;
      }
      element.visitChildElements((child) => visit(child, path));
    }

    final root = tester.binding.rootElement;
    if (root != null) visit(root, const []);
    return FrameTree(bounds: bounds, nodes: nodes);
  }

  /// Where [widget] is constructed in the app's own source, or null when it is not one of the
  /// app's widgets (a framework widget, or one from a package outside [roots]).
  SourceLocation? locationOf(Widget widget) {
    final location = _creationLocation(widget);
    if (location == null || !_isAppSource(location.file)) return null;
    return SourceLocation(_relative(location.file), location.line, location.column);
  }

  /// Where [widget] was constructed, from any source, or null when nothing recorded it.
  ///
  /// Read through the widget inspector's serialization, the location DevTools shows, because it
  /// is public and the same on every Flutter Galley supports (3.47.4 and later). Rejected:
  /// `dart:developer`'s `CreationLocation.of`. It compiles on Dart 3.13 but answers null for
  /// every widget on Flutter 3.47, which keeps the location in a private field of its own;
  /// Flutter 3.50 moved it to `dart:developer`. Rejected too: both routes, one per version. The
  /// second would run only on the Flutter the suite was not run on.
  ///
  /// A delegate per call, since each one remembers every node of the app's that it served.
  static SourceLocation? _creationLocation(Widget widget) {
    final delegate = InspectorSerializationDelegate(service: WidgetInspectorService.instance);
    final json = delegate.additionalNodeProperties(widget.toDiagnosticsNode())['creationLocation'];
    if (json is! Map<String, Object?>) return null;
    final (file, line, column) = (json['file'], json['line'], json['column']);
    if (file is! String || line is! int || column is! int) return null;
    return SourceLocation(file, line, column);
  }

  WidgetNode? _nodeFor(
    Element element,
    List<int> parentPath,
    Map<String, int> childCounts,
    _Clips clips,
  ) {
    final location = locationOf(element.widget);
    if (location == null) return null;
    final box = element.renderObject;
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;

    final parentKey = parentPath.join('.');
    final index = childCounts[parentKey] ?? 0;
    childCounts[parentKey] = index + 1;
    final rect = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
    return WidgetNode(
      indexPath: [...parentPath, index],
      type: element.widget.runtimeType.toString(),
      rect: LogicalRect(rect.left, rect.top, rect.width, rect.height),
      key: stableKey(element.widget.key),
      semanticsLabel: _semanticsLabel(box),
      location: location,
      visible: clips.visible(box, rect),
    );
  }

  /// [file] as a path inside the package, `lib/…`, since a kept widget's file is always under
  /// [packageRoot].
  ///
  /// The compiler records an absolute `file://` URI. Kept as it is, it would put the owner's
  /// home directory in every round a reviewer reads (ROADMAP step 6), and it would differ between
  /// two checkouts of one app, so a round rendered on another machine could never match a mark by
  /// its location. Rejected: making it relative when the round is pushed. The local galley would
  /// keep the machine's paths, and the server's rounds would disagree with the local ones.
  String _relative(String file) => _path(file).substring(packageRoot.length).replaceAll(r'\', '/');

  static String _path(String file) =>
      file.startsWith('file://') ? Uri.parse(file).toFilePath() : file;

  bool _isAppSource(String file) {
    final path = _path(file);
    if (path.contains('/.pub-cache/') || path.contains('/packages/flutter/lib/')) return false;
    return roots.any((r) => path.startsWith(r.endsWith('/') ? r : '$r/'));
  }

  /// The key as a string that is the same in every run, or null.
  ///
  /// Only a [ValueKey] qualifies. A [GlobalKey], [ObjectKey] or [UniqueKey] prints an identity
  /// hash, which differs between the two renders of one frame. Recording it would fail every
  /// such frame as non-deterministic and anchor no mark across rounds.
  static String? stableKey(Key? key) => key is ValueKey ? key.toString() : null;

  /// The label of the semantics node [box] contributes to: its own, or its nearest ancestor's.
  static String? _semanticsLabel(RenderObject box) {
    RenderObject? r = box;
    while (r != null) {
      final node = r.debugSemantics;
      if (node != null) {
        final label = node.label;
        return label.isEmpty ? null : label;
      }
      r = r.parent;
    }
    return null;
  }
}

/// The pixels of a frame: PNG for the record, raw RGBA for comparing two renders.
final class FramePixels {
  /// Pixels of a [width] × [height] image.
  const FramePixels({
    required this.width,
    required this.height,
    required this.png,
    required this.rgba,
  });

  /// Width, in physical pixels.
  final int width;

  /// Height, in physical pixels.
  final int height;

  /// The image, PNG encoded.
  final Uint8List png;

  /// The image, four bytes a pixel, row by row.
  final Uint8List rgba;

  /// The SHA-256, in lower-case hex, of the width and the height (each four bytes, big-endian),
  /// then [rgba]: what [FrameRecord.pixels] keeps, so two rounds' frames are compared by their
  /// pixels and not their PNGs (docs/DESIGN.md D17). The size is in it because the same bytes
  /// are another image at another width.
  String get digest {
    final size = ByteData(8)
      ..setUint32(0, width)
      ..setUint32(4, height);
    // In chunks: a list of both would copy a phone screen's ten megabytes into boxed ints.
    late Digest digest;
    sha256.startChunkedConversion(ChunkedConversionSink.withCallback((d) => digest = d.single))
      ..add(size.buffer.asUint8List())
      ..add(rgba)
      ..close();
    return '$digest';
  }

  /// The smallest rectangle, in logical pixels at [pixelRatio], holding every pixel that
  /// differs from [other]. Null when none does. Throws an [ArgumentError] when the sizes differ.
  LogicalRect? diffBounds(FramePixels other, double pixelRatio) {
    if (other.width != width || other.height != height) {
      throw ArgumentError('cannot diff $width×$height against ${other.width}×${other.height}');
    }
    var minX = width, minY = height, maxX = -1, maxY = -1;
    for (var y = 0; y < height; y++) {
      final row = y * width * 4;
      for (var x = 0; x < width; x++) {
        final i = row + x * 4;
        if (rgba[i] != other.rgba[i] ||
            rgba[i + 1] != other.rgba[i + 1] ||
            rgba[i + 2] != other.rgba[i + 2] ||
            rgba[i + 3] != other.rgba[i + 3]) {
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
      }
    }
    if (maxX < 0) return null;
    return LogicalRect(
      minX / pixelRatio,
      minY / pixelRatio,
      (maxX - minX + 1) / pixelRatio,
      (maxY - minY + 1) / pixelRatio,
    );
  }

  /// How many pixels are not fully opaque.
  ///
  /// An app paints every pixel of a real screen or the window background shows through, black
  /// or white depending on the device's theme. A frame with unpainted pixels would show whatever
  /// the viewer puts behind it. So Galley says so instead of picking a color.
  int get unpainted {
    var count = 0;
    for (var i = 3; i < rgba.length; i += 4) {
      if (rgba[i] != 255) count++;
    }
    return count;
  }

  /// Captures the whole view of [tester], as the screen shows it.
  static Future<FramePixels> capture(WidgetTester tester) => _drawn(tester, (image) async {
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final rgba = await image.toByteData();
    return FramePixels(
      width: image.width,
      height: image.height,
      png: png!.buffer.asUint8List(),
      rgba: rgba!.buffer.asUint8List(),
    );
  });
}

/// A screen's pixels, raw: what a follow compares to tell whether a tap changed the screen,
/// and nothing kept (DESIGN D29).
///
/// Measured on a 1080 × 2400 screen: a look took 112 ms when it was a [FramePixels], 44 of
/// them encoding a PNG nobody kept and 64 hashing its ten megabytes ([FramePixels.digest]). On
/// the first adopting app, looks were 85% of the time following taps took, two taps deep.
/// Rejected: a faster hash. It still reads every byte, and a look is compared a few times at
/// most, so a digest buys nothing a comparison of the bytes does not; and the bytes cannot
/// collide.
final class ScreenPixels {
  /// Pixels of a [width] × [height] screen.
  const ScreenPixels({required this.width, required this.height, required this.rgba});

  /// Width, in physical pixels.
  final int width;

  /// Height, in physical pixels.
  final int height;

  /// Four bytes a pixel, row by row.
  final Uint8List rgba;

  /// Whether [other] is the same size and every pixel the same.
  bool sameAs(ScreenPixels other) {
    if (width != other.width || height != other.height) return false;
    final a = rgba, b = other.rgba;
    if (a.length != b.length) return false;
    // Four bytes at a time where both are aligned to it, as an image's bytes are.
    if (a.offsetInBytes % 4 == 0 && b.offsetInBytes % 4 == 0 && a.length % 4 == 0) {
      final x = a.buffer.asUint32List(a.offsetInBytes, a.length ~/ 4);
      final y = b.buffer.asUint32List(b.offsetInBytes, b.length ~/ 4);
      for (var i = 0; i < x.length; i++) {
        if (x[i] != y[i]) return false;
      }
      return true;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Captures the whole view of [tester], as the screen shows it.
  static Future<ScreenPixels> capture(WidgetTester tester) => _drawn(tester, (image) async {
    final rgba = await image.toByteData();
    return ScreenPixels(width: image.width, height: image.height, rgba: rgba!.buffer.asUint8List());
  });
}

/// What [read] makes of the whole view of [tester], drawn at its physical size.
///
/// Reading an image needs real async work, so it runs in [WidgetTester.runAsync]: inside fake
/// async the image futures never complete.
Future<T> _drawn<T extends Object>(
  WidgetTester tester,
  Future<T> Function(ui.Image image) read,
) async {
  final renderView = tester.binding.renderViews.single;
  final layer = renderView.debugLayer! as OffsetLayer;
  final made = await tester.runAsync(() async {
    final image = await layer.toImage(renderView.paintBounds);
    try {
      return await read(image);
    } finally {
      image.dispose();
    }
  });
  if (made == null) throw StateError('capturing the frame did not complete');
  return made;
}

/// The clips each render object's ancestors paint it under, as one rectangle in the frame's
/// logical pixels, found once per object for one recording.
///
/// From each parent's [RenderObject.describeApproximatePaintClip], which a render object that
/// clips must answer as it paints: null for [Clip.none], so a child that overflows a stack that
/// does not clip is seen where it overflows. Approximate as the framework's own semantics are:
/// a rounded or a path clip is its bounding box.
/// Rejected: an ancestor's box as the clip. A child may paint outside a parent that does not
/// clip, and DESIGN D6 keeps such a child clickable where it is drawn.
class _Clips {
  final _clipOf = <RenderObject, Rect?>{};

  /// The part of [rect], the box of [box], that its ancestors' clips leave: empty when they
  /// leave none, and null when they leave all of it.
  LogicalRect? visible(RenderObject box, Rect rect) {
    final clip = _of(box);
    if (clip == null) return null;
    final seen = rect.intersect(clip);
    if (seen == rect) return null;
    if (seen.width <= 0 || seen.height <= 0) {
      return LogicalRect(rect.left, rect.top, 0, 0);
    }
    return LogicalRect(seen.left, seen.top, seen.width, seen.height);
  }

  /// Every clip above [object], intersected, or null when none is.
  Rect? _of(RenderObject object) {
    if (_clipOf.containsKey(object)) return _clipOf[object];
    final parent = object.parent;
    Rect? clip;
    if (parent != null) {
      final above = _of(parent);
      final own = switch (parent.describeApproximatePaintClip(object)) {
        final r? => MatrixUtils.transformRect(parent.getTransformTo(null), r),
        null => null,
      };
      clip = switch ((above, own)) {
        (final a?, final o?) => a.intersect(o),
        (final a?, null) => a,
        (null, final o) => o,
      };
    }
    return _clipOf[object] = clip;
  }
}

/// A widget constructed in Galley's own source, so it has a creation location whenever tracking
/// is on: what [TreeRecorder.record] reads to check that locations can be read at all.
final class _Probe extends StatelessWidget {
  const _Probe();

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
