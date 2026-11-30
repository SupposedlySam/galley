import 'dart:async';

import 'package:galley_core/galley_core.dart';
import 'package:material_ui/material_ui.dart';

/// Over a frame in the preview: the places a tap acts on, each to be clicked (DESIGN D21).
///
/// As a prototype in a design tool shows them: hidden until wanted, outlined under the cursor,
/// and all outlined for a moment after a click that hit none of them, so a reviewer who clicks
/// where nothing happens is shown where something does. [outlined] keeps them all outlined.
///
/// It takes every click on the frame, hotspot or not: under it, a click would start a comment
/// or open a frame, and in the preview a click is a tap. Comments are the Comment tool's, and
/// the page leaves this layer out while that tool is in hand.
class HotspotLayer extends StatefulWidget {
  /// The [hotspots] of a frame drawn at [scale], each calling [onTap].
  const HotspotLayer({
    super.key,
    required this.hotspots,
    required this.scale,
    required this.outlined,
    required this.onTap,
  });

  /// What can be tapped, in the frame's logical pixels, in the semantics' order: a hotspot
  /// inside another (a button on a card) comes after it, and so is drawn over it and clicked.
  final List<Hotspot> hotspots;

  /// The zoom the frame is drawn at: outlines keep one width on screen.
  final double scale;

  /// Whether every hotspot is outlined, not only the one under the cursor.
  final bool outlined;

  /// What a click on a hotspot does.
  final void Function(Hotspot hotspot) onTap;

  /// How long a click that hit nothing shows every hotspot.
  static const flash = Duration(milliseconds: 700);

  /// What a hotspot is and does, in words: its tooltip.
  static String describe(Hotspot h) {
    final does = switch (h.leads) {
      LeadsTo(:final uri) => 'goes to $uri',
      ChangesHere() => 'changes this screen (Galley did not capture how)',
      StaysHere() => 'changes nothing Galley could see',
      LeadUnknown(:final reason) => 'not known: $reason',
    };
    return h.label == null ? does : '${h.label}: $does';
  }

  @override
  State<HotspotLayer> createState() => _HotspotLayerState();
}

class _HotspotLayerState extends State<HotspotLayer> {
  Timer? _flashing;
  int? _hovered;

  @override
  void didUpdateWidget(HotspotLayer old) {
    super.didUpdateWidget(old);
    // Another frame's hotspots: the index hovered meant one of the old ones.
    if (!identical(old.hotspots, widget.hotspots)) _hovered = null;
  }

  @override
  void dispose() {
    _flashing?.cancel();
    super.dispose();
  }

  void _missed() {
    _flashing?.cancel();
    setState(() => _flashing = Timer(HotspotLayer.flash, () => setState(() => _flashing = null)));
  }

  void _hover(int? i) {
    if (i != _hovered) setState(() => _hovered = i);
  }

  @override
  Widget build(BuildContext context) {
    const blue = Color(0xFF0D99FF);
    final all = widget.outlined || _flashing != null;
    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          key: const ValueKey('hotspot miss'),
          behavior: HitTestBehavior.opaque,
          onTap: _missed,
        ),
        for (final (i, h) in widget.hotspots.indexed)
          Positioned(
            key: ValueKey('hotspot ${h.id}'),
            left: h.rect.left,
            top: h.rect.top,
            width: h.rect.width,
            height: h.rect.height,
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => _hover(i),
              onExit: (_) => _hover(null),
              child: Tooltip(
                message: HotspotLayer.describe(h),
                waitDuration: const Duration(milliseconds: 500),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => widget.onTap(h),
                  child: all || _hovered == i
                      ? DecoratedBox(
                          decoration: BoxDecoration(
                            color: blue.withValues(alpha: 0.12),
                            border: Border.all(color: blue, width: 2 / widget.scale),
                            borderRadius: BorderRadius.circular(4 / widget.scale),
                          ),
                        )
                      : const SizedBox.expand(),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
