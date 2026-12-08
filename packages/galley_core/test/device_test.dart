import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

void main() {
  test('the Pixel 7 is 411.43 × 914.29 logical, not the rounded 412 × 915', () {
    final d = DeviceProfile.pixel7;
    expect(d.logicalWidth, closeTo(411.43, 0.005));
    expect(d.logicalHeight, closeTo(914.29, 0.005));
  });

  test('the small phone is 360 wide', () {
    expect(DeviceProfile.smallPhone.logicalWidth, 360);
  });

  test('every preset says its numbers are assumed until measured, and where they came from', () {
    for (final d in [DeviceProfile.pixel7, DeviceProfile.smallPhone]) {
      expect(d.provenance, Provenance.assumed, reason: d.id);
      expect(d.source, isNotEmpty, reason: d.id);
    }
  });

  test('round-trips through json, every field', () {
    final d = DeviceProfile.pixel7;
    final back = DeviceProfile.fromJson(d.toJson(), 'device');
    expect(back.toJson(), d.toJson());
    expect(back.gestureInsets.left, d.gestureInsets.left);
    expect(back.padding.top, 136);
  });

  test('refuses a broken device', () {
    final json = DeviceProfile.smallPhone.toJson();
    expect(() => DeviceProfile.fromJson({...json, 'ratio': 0}, 'd'), throwsFormatException);
    expect(
      () => DeviceProfile.fromJson({...json, 'provenance': 'guessed'}, 'd'),
      throwsFormatException,
    );
    expect(
      () => DeviceProfile.fromJson({
        ...json,
        'padding': {'left': -1, 'top': 0, 'right': 0, 'bottom': 0},
      }, 'd'),
      throwsFormatException,
    );
    expect(() => DeviceProfile.fromJson({...json, 'id': 'a b'}, 'd'), throwsFormatException);
  });

  group('as a surface (format 1)', () {
    test('a phone is a touch phone; a host\'s device 600 wide or more is a tablet', () {
      expect(DeviceProfile.pixel7.kind, SurfaceKind.phone);
      expect(DeviceProfile.smallPhone.kind, SurfaceKind.phone);
      expect(DeviceProfile.pixel7.input, SurfaceInput.touch);
      DeviceProfile sized(int w, int h) => DeviceProfile(
        id: 't',
        name: 't',
        physicalWidth: w,
        physicalHeight: h,
        pixelRatio: 2,
        provenance: Provenance.assumed,
        source: 's',
      );
      // The shorter side decides, either way up, and 600 is the first tablet.
      expect(sized(1200, 1920).kind, SurfaceKind.tablet);
      expect(sized(1920, 1200).kind, SurfaceKind.tablet);
      expect(sized(1198, 1920).kind, SurfaceKind.phone);
      // A phone on its side is still a phone: its long side is not the one that decides.
      expect(sized(1920, 1198).kind, SurfaceKind.phone);
    });

    test('a device from before format 1 reads as one now: its kind derived, tapped by touch', () {
      final json = DeviceProfile.pixel7.toJson()
        ..remove('kind')
        ..remove('input');
      final read = DeviceProfile.fromJson(json, 'device');
      expect(read.kind, SurfaceKind.phone);
      expect(read.input, SurfaceInput.touch);
      expect(read.platform, isNull);
      final tablet = {...json, 'width': 1600, 'height': 2560, 'ratio': 2.0};
      expect(DeviceProfile.fromJson(tablet, 'device').kind, SurfaceKind.tablet);
    });

    test('a browser is its logical viewport, with no insets, clicked with a pointer', () {
      final b = DeviceProfile.browser(
        id: 'desktop-1280',
        name: 'Desktop 1280',
        width: 1280,
        height: 800,
        pixelRatio: 2,
        provenance: Provenance.measured,
        source: 'the viewport the producer set',
        platform: 'web',
      );
      expect(b.kind, SurfaceKind.browser);
      expect(b.input, SurfaceInput.pointer);
      expect((b.logicalWidth, b.logicalHeight), (1280, 800));
      expect((b.physicalWidth, b.physicalHeight), (2560, 1600));
      expect(b.padding.top + b.padding.bottom + b.gestureInsets.bottom, 0);
      final back = DeviceProfile.fromJson(b.toJson(), 'surface');
      expect(back.toJson(), b.toJson());
      expect(
        (back.kind, back.input, back.platform),
        (SurfaceKind.browser, SurfaceInput.pointer, 'web'),
      );
      // A kind given is kept, even where the size would say otherwise.
      expect(back.logicalWidth >= 600, isTrue);
    });

    test('a viewport that is not whole physical pixels is refused, naming it', () {
      expect(
        () => DeviceProfile.browser(
          id: 'odd',
          name: 'odd',
          width: 375,
          height: 667,
          pixelRatio: 1.5,
          provenance: Provenance.measured,
          source: 's',
        ),
        throwsA(isArgumentError.having((e) => '${e.message}', 'message', contains('562.5'))),
      );
      // The positive control: the same viewport at a whole ratio is a surface.
      expect(
        DeviceProfile.browser(
          id: 'odd',
          name: 'odd',
          width: 375,
          height: 667,
          pixelRatio: 3,
          provenance: Provenance.measured,
          source: 's',
        ).physicalWidth,
        1125,
      );
    });

    test('an unknown kind or input, or a platform that is not an id, is refused', () {
      final json = DeviceProfile.pixel7.toJson();
      for (final (field, bad) in [('kind', 'watch'), ('input', 'pen'), ('platform', 'i os')]) {
        expect(
          () => DeviceProfile.fromJson({...json, field: bad}, 'd'),
          throwsFormatException,
          reason: field,
        );
      }
      expect(DeviceProfile.fromJson({...json, 'platform': 'ios'}, 'd').platform, 'ios');
    });
  });
}
