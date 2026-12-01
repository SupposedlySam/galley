import 'package:flutter_test/flutter_test.dart';
import 'package:galley_web/src/wheel_pager.dart';

// The wheel over the preview: a page per gesture, not per delta (DESIGN D25).

Duration ms(int n) => Duration(milliseconds: n);

void main() {
  test("a mouse's notch moves a page, down or up", () {
    expect(WheelPager().feed(100, ms(0)), 1);
    expect(WheelPager().feed(-100, ms(0)), -1);
  });

  test("a trackpad's small deltas add up to a page, and its momentum moves no more", () {
    final p = WheelPager();
    final moves = [for (var i = 0; i < 60; i++) p.feed(4, ms(i * 16))];
    expect(moves.where((m) => m != 0), [1], reason: 'one gesture, one page: $moves');
    expect(moves.indexOf(1), 12, reason: 'once 50 was reached, on the thirteenth delta');
  });

  test('after a move, the wheel moves again once it has been still', () {
    final p = WheelPager();
    expect(p.feed(100, ms(0)), 1);
    expect(p.feed(100, ms(100)), 0, reason: 'too soon: the same gesture');
    expect(p.feed(100, ms(349)), 0, reason: 'still within the quiet after the last delta');
    expect(p.feed(100, ms(600)), 1, reason: 'still for 251 ms: a new gesture');
  });

  test('a small turn that was let go does not add to the next', () {
    final p = WheelPager();
    expect(p.feed(40, ms(0)), 0);
    expect(p.feed(40, ms(1000)), 0, reason: 'a new gesture starts from nothing');
  });

  test('a turn the other way starts over', () {
    final p = WheelPager();
    expect(p.feed(40, ms(0)), 0);
    expect(p.feed(-40, ms(10)), 0);
    expect(p.feed(-20, ms(20)), -1, reason: 'the down 40 is not owed back');
  });
}
