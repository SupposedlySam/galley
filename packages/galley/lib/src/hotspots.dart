import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley_core/galley_core.dart';

import 'capture.dart';

/// A place a tap acts on, found in a rendered frame and not yet followed.
final class TapTarget {
  /// A target with identity [id] at [rect], labelled [label], tapped at [at], or at the
  /// middle of [rect] when it is null.
  const TapTarget({required this.id, required this.rect, this.label, this.at, this.inScope = true});

  /// Its identity across the frames of one screen ([Hotspot.id]).
  final String id;

  /// Where it is, in logical pixels, cut to the view.
  final LogicalRect rect;

  /// What a screen reader says for it, or null.
  final String? label;

  /// Where it is tapped, in logical pixels, when not the middle of [rect]: a point of it
  /// that nothing on top of it takes the tap at ([HotspotFinder]).
  final Offset? at;

  /// Where a tap lands: [at], or the middle of [rect].
  Offset get tapPoint => at ?? Offset(rect.left + rect.width / 2, rect.top + rect.height / 2);

  /// Whether it is in the subtree whose taps are captured ([GalleyScenario.afterTapScope]):
  /// true when the scenario names none. Not part of its identity.
  final bool inScope;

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
  ///
  /// With [scope], a target is [TapTarget.inScope] when the app widget it is in is under a widget
  /// with that key.
  List<TapTarget> find(WidgetTester tester, {Key? scope}) {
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
    final contributors = _contributorsOf(view);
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
        final whole = MatrixUtils.transformRect(transform, node.rect).intersect(bounds);
        final (rect, carrier) = _whereTapped(contributors[node.id], whole);
        if (!rect.isEmpty) {
          final base = _baseOf(owners[node.id]);
          final n = counts[base] ?? 0;
          counts[base] = n + 1;
          targets.add(
            TapTarget(
              id: '$base#$n',
              rect: LogicalRect(rect.left, rect.top, rect.width, rect.height),
              label: data.label.isEmpty ? null : data.label,
              at: carrier == null ? null : _uncovered(tester, rect, carrier),
              inScope: scope == null || _under(owners[node.id], scope),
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

  /// The render objects whose semantics go into each node, in the order the node takes them
  /// in: each render object goes into the node of the nearest one, itself or above it, that
  /// forms a node. A node merged into its parent goes into the parent: a button inside a card
  /// that merges its descendants keeps a node of its own (observed), and the card's node is the
  /// one that offers the button's tap.
  static Map<int, List<RenderObject>> _contributorsOf(RenderObject root) {
    final contributors = <int, List<RenderObject>>{};
    void visit(RenderObject r, SemanticsNode? into) {
      final own = r.debugSemantics;
      final node = own == null || own.isMergedIntoParent ? into : own;
      if (node != null) (contributors[node.id] ??= []).add(r);
      r.visitChildren((child) => visit(child, node));
    }

    visit(root, null);
    return contributors;
  }

  /// Where a tap on a node lands, and where its hotspot is drawn: [whole], the node's own rect
  /// in the view, when its middle is on the render object that carries the node's tap, and
  /// otherwise that render object's rect, cut to [whole].
  ///
  /// A node's rect is not always where its tap is. A node that merges a subtree, such as a
  /// card holding a button, is the whole card, and its tap is the button's. Tapping the card's
  /// middle missed the button, and the tap read "stays here" (observed on an adopting app).
  /// The node's rect is kept when its middle is on the tap: a Material button's node is its
  /// 48-pixel tap target, padding the drawn button, and the padding takes taps too, so the
  /// node is where a user can tap it.
  /// Flutter merges a child's actions into the node with a map's `addAll`
  /// ([SemanticsConfiguration.absorb]), so the last render object, in tree order, to offer a tap
  /// is the one whose handler the node calls; it is the one looked for here.
  ///
  /// Rejected: calling the node's tap action instead of tapping. The hit test, and a widget on
  /// top that takes the tap, would go unchecked, and the hotspot shown to a reviewer would still
  /// be the card.
  ///
  /// [whole] when no render object is found to carry the tap, or its rect is not in the view:
  /// a tap there is what was done before, and the result says whether it led anywhere.
  ///
  /// Also returns that render object, the carrier, or null when none was found.
  static (Rect, RenderObject?) _whereTapped(List<RenderObject>? contributors, Rect whole) {
    for (final r in (contributors ?? const <RenderObject>[]).reversed) {
      final config = SemanticsConfiguration();
      // Protected, as only the framework builds the configurations; read here on a fresh one,
      // which nothing else sees. The framework's own copy of it is private.
      // ignore: invalid_use_of_protected_member
      r.describeSemanticsConfiguration(config);
      if (config.getActionHandler(SemanticsAction.tap) == null) continue;
      final rect = MatrixUtils.transformRect(
        r.getTransformTo(null),
        r.semanticBounds,
      ).intersect(whole);
      return (rect.isEmpty || rect.contains(whole.center) ? whole : rect, r);
    }
    return (whole, null);
  }

  /// A point of [rect] where a tap reaches [carrier], when its middle does not: null when the
  /// middle does, or when no point tried does, and then the middle is tapped as before.
  ///
  /// A widget on top can take a tap at a target's middle. Observed: a dialog's barrier is a
  /// target, "Dismiss", as large as the screen, and its middle is on the dialog, so tapping it
  /// read "changes nothing" where a user's tap outside the dialog closes it. The first adopting
  /// app's round has the barrier on 36 of its screens after a tap. The points tried are the
  /// middles of an 8 × 8 grid of the rect, row by row from the top.
  ///
  /// Rejected: calling the node's tap action, for the reason [_whereTapped] gives. Not done: the
  /// hotspot is still drawn as the whole rect, so in the preview a click on the dialog's own
  /// text, which a device ignores, is a tap on the barrier.
  static Offset? _uncovered(WidgetTester tester, Rect rect, RenderObject carrier) {
    bool reaches(Offset point) =>
        tester.hitTestOnBinding(point).path.any((entry) => entry.target == carrier);
    if (reaches(rect.center)) return null;
    const cells = 8;
    for (var row = 0; row < cells; row++) {
      for (var column = 0; column < cells; column++) {
        final point = Offset(
          rect.left + rect.width * (column + 0.5) / cells,
          rect.top + rect.height * (row + 0.5) / cells,
        );
        if (reaches(point)) return point;
      }
    }
    return null;
  }

  /// Whether [owner]'s widget, or one above it, has the key [scope].
  static bool _under(RenderObject? owner, Key scope) {
    final creator = owner?.debugCreator;
    if (creator is! DebugCreator) return false;
    var found = creator.element.widget.key == scope;
    if (!found) {
      creator.element.visitAncestorElements((e) {
        found = e.widget.key == scope;
        return !found;
      });
    }
    return found;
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
