import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/packer.dart';
import 'package:galley_core/galley_core.dart';

import 'toy_host.dart';

class _Configured extends ToyHost {
  _Configured({required this.captureAfterTaps, required this.scrollPages});

  @override
  final bool captureAfterTaps;

  @override
  final int scrollPages;
}

void main() {
  const always = {
    Capability.tree,
    Capability.sourceLocation,
    Capability.keys,
    Capability.a11y,
    Capability.hotspots,
    Capability.fakeTime,
  };

  test('a default host captures after-taps and no scroll pages, and says so', () {
    expect(flutterCapabilities(ToyHost()), {...always, Capability.afterTap});
  });

  test('after-taps and scroll pages are named only when the host asks for them', () {
    expect(flutterCapabilities(_Configured(captureAfterTaps: false, scrollPages: 0)), always);
    expect(flutterCapabilities(_Configured(captureAfterTaps: true, scrollPages: 2)), {
      ...always,
      Capability.afterTap,
      Capability.scrollPages,
    });
  });

  test('what it names is a round core accepts, with motion never among it', () {
    final named = flutterCapabilities(_Configured(captureAfterTaps: true, scrollPages: 2));
    expect(Capability.registry.containsAll(named), isTrue);
    expect(named, isNot(contains(Capability.motion)));
  });
}
