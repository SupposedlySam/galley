import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// The SHA-256, in lower-case hex, of what a screen reader and a tap find on the screen
/// [tester] shows: [FrameRecord.semantics] in galley_core (DESIGN D37). Null when semantics are
/// off, so nothing was read.
///
/// What a feature changes that no pixel shows: a label a screen reader says, an action a
/// widget offers, a hit area larger than what is drawn. A frame whose pixels are the same in
/// two rounds and whose digest differs is one the feature touched.
///
/// Of every node a screen reader reaches, in its tree's order, at its depth: what it says (its
/// label, value, hint and tooltip), what it is (its flags, role and heading level), what it
/// offers (its actions, and a link's address), and where (its rect in the frame's logical
/// pixels, to a hundredth). A node merged into another is read in both, the merged words being
/// its parent's too: a change to it is a change either way. A hidden node, such as a list's row
/// in its cache extent, is not read at all.
///
/// Rejected, each kept out because it moves when nothing a person meets has:
/// - node ids, which count up across a test's renders;
/// - custom action ids, which count up across a process;
/// - the identifier, which is for an app's tools, not its people;
/// - the tree's widgets and their source lines ([FrameTree]), which any edit above them moves,
///   and which a refactor that changes nothing on screen changes.
String? semanticsDigest(WidgetTester tester) {
  final view = tester.binding.renderViews.single;
  final root = view.owner?.semanticsOwner?.rootSemanticsNode;
  if (root == null) return null;
  final dpr = view.configuration.devicePixelRatio;
  final lines = <String>[];

  void visit(SemanticsNode node, Matrix4 parent, int depth) {
    final transform = node.transform == null ? parent : (parent.clone()..multiply(node.transform!));
    final data = node.getSemanticsData();
    if (data.flagsCollection.isHidden) return;
    final r = MatrixUtils.transformRect(transform, node.rect);
    String at(double v) => v.toStringAsFixed(2);
    lines.add(
      jsonEncode([
        depth,
        data.label,
        data.value,
        data.increasedValue,
        data.decreasedValue,
        data.hint,
        data.tooltip,
        data.flagsCollection.toStrings(),
        data.role.name,
        data.headingLevel,
        data.actions,
        data.linkUrl?.toString(),
        [at(r.left), at(r.top), at(r.width), at(r.height)],
      ]),
    );
    node.visitChildren((child) {
      visit(child, transform, depth + 1);
      return true;
    });
  }

  // Semantics rects are in the device's pixels through the chain of transforms below the
  // root; undone by the pixel ratio, as [HotspotFinder] does, to give logical pixels.
  visit(root, Matrix4.diagonal3Values(1 / dpr, 1 / dpr, 1), 0);
  return '${sha256.convert(utf8.encode(lines.join('\n')))}';
}
