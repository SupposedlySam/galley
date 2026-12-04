import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley_core/galley_core.dart';
import 'package:galley_web/src/frame_images.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// FrameImages against a server that answers when the test says: what it fetches at once,
// and what it makes of an answer.

void main() {
  FileAt at(int i) =>
      FileAt(Uri.parse('https://galley.test/files/$i'), const {'Authorization': 't'});

  /// A server holding every request until [answer] is called for its URL.
  ({FrameImages images, List<Uri> asked, int Function() peak, void Function(Uri, int) answer})
  held({int atOnce = 3}) {
    final asked = <Uri>[];
    final pending = <Uri, Completer<int>>{};
    var open = 0, peak = 0;
    final images = FrameImages(
      atOnce: atOnce,
      client: MockClient((request) async {
        asked.add(request.url);
        expect(request.headers['Authorization'], 't', reason: 'the token goes in a header');
        open++;
        if (open > peak) peak = open;
        final status = await (pending[request.url] = Completer<int>()).future;
        open--;
        return http.Response.bytes(Uint8List.fromList([status % 256]), status);
      }),
    );
    return (
      images: images,
      asked: asked,
      peak: () => peak,
      answer: (url, status) => pending.remove(url)!.complete(status),
    );
  }

  test('fetches no more than its limit at once, in the order asked, and every one', () async {
    final s = held();
    final fetched = [for (var i = 0; i < 10; i++) s.images.bytes(at(i))];
    await pumpEventQueue();
    expect(s.asked, [for (var i = 0; i < 3; i++) at(i).url], reason: 'three asked, seven wait');
    // Answered out of order: each answer lets the first still waiting in.
    for (final i in [1, 0, 2, 4, 3, 5, 6, 8, 7, 9]) {
      s.answer(at(i).url, 200);
      await pumpEventQueue();
    }
    expect(s.asked, [for (var i = 0; i < 10; i++) at(i).url]);
    expect(s.peak(), 3);
    expect(await Future.wait(fetched), hasLength(10));
  });

  test('a failure names its status and URL, and hands its turn on', () async {
    final s = held(atOnce: 1);
    final first = s.images.bytes(at(0));
    final second = s.images.bytes(at(1));
    await pumpEventQueue();
    s.answer(at(0).url, 404);
    await expectLater(
      first,
      throwsA(
        isA<FrameImageUnfetched>()
            .having((e) => e.status, 'status', 404)
            .having((e) => '$e', 'says', 'the server answered 404 for ${at(0).url}'),
      ),
    );
    await pumpEventQueue();
    s.answer(at(1).url, 200);
    expect(await second, [200]);
  });

  test('an image is the same as another of the same fetcher and URL, whatever its token', () {
    final images = FrameImages(client: MockClient((_) async => http.Response('', 200)));
    final renewed = FileAt(at(1).url, const {'Authorization': 'renewed'});
    expect(FrameImage(images, at(1)), FrameImage(images, renewed));
    expect(FrameImage(images, at(1)).hashCode, FrameImage(images, renewed).hashCode);
    expect(FrameImage(images, at(1)), isNot(FrameImage(images, at(2))));
    final other = FrameImages(client: MockClient((_) async => http.Response('', 200)));
    expect(FrameImage(images, at(1)), isNot(FrameImage(other, at(1))));
  });

  test('a limit below one is refused as it is made', () {
    expect(() => FrameImages(atOnce: 0), throwsArgumentError);
  });
}
