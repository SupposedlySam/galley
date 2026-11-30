import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley_core/galley_core.dart';

import 'capture.dart';

/// A place a tap acts on, found in a rendered frame and not yet followed.
final class TapTarget {
  /// A target with identity [id] at [rect], labelled [label].
  const TapTarget({required this.id, required this.rect, this.label});

  /// Its identity across the frames of one screen ([Hotspot.id]).
  final String id;

  /// Where it is, in logical pixels, cut to the view.
  final LogicalRect rect;

  /// What a screen reader says for it, or null.
  final String? label;

  /// Where a tap lands: its middle.
  Offset get middle => Offset(rect.left + rect.width / 2, rect.top + rect.height / 2);

  /// The hotspot this target is, once a tap found where it [leads].
  Hotspot leading(Lead leads) => Hotspot(id: id, rect: rect, label: label, leads: leads);
}

/// Finds the tap targets of the frame on screen (DESIGN D21).
///
/// **Where:** the semantics tree, the one screen readers use. Every node offering
/// [SemanticsAction.tap] is a target: Flutter gives a tap action to buttons, `InkWell`,
/// `GestureDetector` with `onTap`, `ListTile`, chips and switches, and to the app's own widgets
/// built on them. A disabled button offers none, so it is not a target, which is what a user
/// finds. A node merged into its parent is not a target of its own: its parent carries its
/// action. A hidden node (scrolled out of view, in a list's cache extent) is not one either.
///
/// Rejected: matching widget types (`ElevatedButton`, `InkWell`). It misses an app's own
/// tappable widgets, and lists a button that is disabled.
///
/// **What it is:** the app widget it is in ([TreeRecorder.locationOf]), with that widget's key,
/// then which target in that widget, in the order the semantics tree lists them. A tap is
/// explored once per screen ([HotspotExplorer]), so the identity must be the same on each of the
/// screen's frames: a label differs by locale, and a rect by device and text scale.
final class HotspotFinder {
  /// A finder that names targets by [recorder]'s app widgets.
  const HotspotFinder(this.recorder);

  /// Which widgets are the app's.
  final TreeRecorder recorder;

  /// The tap targets in [tester]'s view, in semantics order.
  ///
  /// Throws a [StateError] when semantics are off: then nothing offers a tap, and an empty list
  /// would read as a screen with nothing to tap.
  List<TapTarget> find(WidgetTester tester) {
    final view = tester.binding.renderViews.single;
    final root = view.owner?.semanticsOwner?.rootSemanticsNode;
    if (root == null) {
      throw StateError(
        'semantics are off, so Galley cannot tell what can be tapped. testWidgets turns them on '
        'unless semanticsEnabled is false.',
      );
    }
    final dpr = view.configuration.devicePixelRatio;
    final size = view.size;
    final bounds = Rect.fromLTWH(0, 0, size.width, size.height);
    final owners = _ownersOf(view);
    final targets = <TapTarget>[];
    final counts = <String, int>{};

    void visit(SemanticsNode node, Matrix4 parent) {
      final transform = node.transform == null
          ? parent
          : (parent.clone()..multiply(node.transform!));
      final data = node.getSemanticsData();
      // A row in a list's cache extent is hidden, and its rect also falls outside the view, so
      // the clip below would drop it too: either alone passes the list test, and both together
      // removed fail it. The check stays for what it saves, the walk of the hidden subtree.
      if (data.flagsCollection.isHidden || node.isInvisible) return;
      if (data.hasAction(SemanticsAction.tap)) {
        final rect = MatrixUtils.transformRect(transform, node.rect).intersect(bounds);
        if (!rect.isEmpty) {
          final base = _baseOf(owners[node.id]);
          final n = counts[base] ?? 0;
          counts[base] = n + 1;
          targets.add(
            TapTarget(
              id: '$base#$n',
              rect: LogicalRect(rect.left, rect.top, rect.width, rect.height),
              label: data.label.isEmpty ? null : data.label,
            ),
          );
        }
      }
      // A node that merges its descendants carries their actions; they are not targets apart.
      if (node.mergeAllDescendantsIntoThisNode) return;
      node.visitChildren((child) {
        visit(child, transform);
        return true;
      });
    }

    // Semantics rects come out in the device's pixels: the scale to them is on a node below
    // the root, not on the root itself (observed: every rect 2.625× the widget's on a Pixel 7
    // when the root's transform alone was left out). So the whole chain is applied, and then
    // undone by the view's pixel ratio, to give logical pixels like the frame's tree.
    final toLogical = Matrix4.diagonal3Values(1 / dpr, 1 / dpr, 1);
    visit(root, toLogical);
    return targets;
  }

  /// The first render object, in paint order, that each semantics node belongs to: where the
  /// node's widget is found.
  static Map<int, RenderObject> _ownersOf(RenderObject root) {
    final owners = <int, RenderObject>{};
    void visit(RenderObject r) {
      if (r.debugSemantics case final node?) owners.putIfAbsent(node.id, () => r);
      r.visitChildren(visit);
    }

    visit(root);
    return owners;
  }

  /// The app widget [owner] was built under, as `file:line:column` and its key.
  String _baseOf(RenderObject? owner) {
    final creator = owner?.debugCreator;
    if (creator is! DebugCreator) return 'outside the app';
    String? found;
    void check(Element e) {
      final location = recorder.locationOf(e.widget);
      if (location == null) return;
      final key = TreeRecorder.stableKey(e.widget.key);
      found = '${location.file}:${location.line}:${location.column}${key ?? ''}';
    }

    check(creator.element);
    if (found == null) {
      creator.element.visitAncestorElements((e) {
        check(e);
        return found == null;
      });
    }
    return found ?? 'outside the app';
  }
}
