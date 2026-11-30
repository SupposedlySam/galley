import 'package:flutter_test/flutter_test.dart';
import 'package:galley_core/galley_core.dart';
import 'package:galley_web/src/page_address.dart';

// A link to the preview (DESIGN D21): read from the page's address, and written into it with
// everything else the address says kept.

final _home = FrameKey({'screen': 'home', 'scenario': 'base', 'device': 'pixel-7'});

void main() {
  group('reads', () {
    test('a frame and the round it was linked in', () {
      final link = PreviewLink.of(
        Uri.parse('http://g.test/?by=Rae&preview=${Uri.encodeQueryComponent('$_home')}&round=3'),
      );
      expect(link, isA<LinkedFrame>());
      link as LinkedFrame;
      expect(link.frame, _home);
      expect(link.round, 3);
    });

    test('no preview, whatever else the address says', () {
      for (final page in ['http://g.test/', 'http://g.test/?by=Rae&round=3', 'http://g.test/#/']) {
        expect(PreviewLink.of(Uri.parse(page)), isA<NoPreviewLink>(), reason: page);
      }
    });

    test('a link it cannot read as unreadable, with why: never as no link', () {
      final cases = {
        'preview=screen%3Dhome': 'names no round',
        'preview=screen%3Dhome&round=two': 'names no round',
        'preview=home&round=3': 'is not axis=value',
        'preview=&round=3': 'empty frame key',
        // Not canonical: axes out of order.
        'preview=screen%3Dhome%3Bdevice%3Dpixel-7&round=3': 'not canonical',
      };
      for (final MapEntry(key: query, value: why) in cases.entries) {
        final link = PreviewLink.of(Uri.parse('http://g.test/?$query'));
        expect(link, isA<UnreadableLink>(), reason: query);
        expect((link as UnreadableLink).reason, contains(why), reason: query);
      }
    });
  });

  group('writes', () {
    test('the frame and round, keeping every other parameter and the fragment', () {
      final page = Uri.parse('http://g.test:8080/c/?galley=g1&by=Rae+Lee&tag=a&tag=b#/');
      final linked = PreviewLink.to(page, n: 4, frame: _home);
      expect(linked.queryParametersAll, {
        'galley': ['g1'],
        'by': ['Rae Lee'],
        'tag': ['a', 'b'],
        'preview': ['$_home'],
        'round': ['4'],
      });
      expect(
        (linked.host, linked.port, linked.path, linked.fragment),
        ('g.test', 8080, '/c/', '/'),
      );

      final read = PreviewLink.of(linked) as LinkedFrame;
      expect((read.frame, read.round), (_home, 4), reason: 'what is written reads back');
    });

    test('one preview at a time: moving replaces the last', () {
      final settings = FrameKey({'screen': 'settings', 'scenario': 'base', 'device': 'pixel-7'});
      final page = PreviewLink.to(Uri.parse('http://g.test/?by=Rae'), n: 1, frame: _home);
      final moved = PreviewLink.to(page, n: 2, frame: settings);
      expect(moved.queryParametersAll['preview'], ['$settings']);
      expect(moved.queryParametersAll['round'], ['2']);
    });

    test('no preview, keeping the rest; and no stray `?` when nothing is left', () {
      final page = PreviewLink.to(Uri.parse('http://g.test/?by=Rae#/'), n: 1, frame: _home);
      expect(PreviewLink.without(page), Uri.parse('http://g.test/?by=Rae#/'));

      final bare = PreviewLink.to(Uri.parse('http://g.test/c/#/'), n: 1, frame: _home);
      expect(PreviewLink.without(bare).toString(), 'http://g.test/c/#/');
      expect(PreviewLink.without(Uri.parse('http://g.test/')).toString(), 'http://g.test/');
    });
  });
}
