import 'dart:async';
import 'dart:collection';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:galley_core/galley_core.dart';
import 'package:galley_server/galley_server.dart';
import 'package:http/http.dart' as http;

/// The frames' images, fetched for the whole canvas [atOnce] at a time, each through
/// [RetryingClient], which sends a fetch again when a busy server says it did not serve it.
///
/// Observed (2026-12-04), on the first adopting app's server: a board zoomed out to fit builds
/// all of a round's ~900 tiles, and each tile's `Image.network` asked for its image at once.
/// The server logged 897 reads refused as "busy reading", its rules worker timed out 281
/// times, and a read of the galley's members, sent meanwhile, failed with a 500. A browser
/// limits a page to six connections to a host only over HTTP/1.1; over HTTP/2 nothing did.
///
/// Rejected: `Image.network`, which neither waits its turn nor sends a fetch again, and fails
/// a tile for good on a moment's busyness; and a limit per tile or per round, as the flood is
/// the whole board's. The queue is first come, first served: a tile scrolled away still has
/// its turn, and the image it fetches is kept by the image cache for when it is back.
final class FrameImages {
  /// Fetches through [client], [RetryingClient] over the platform's when not given, [atOnce]
  /// at a time.
  FrameImages({http.Client? client, this.atOnce = defaultAtOnce})
    : _client = client ?? RetryingClient(http.Client()) {
    if (atOnce < 1) throw ArgumentError.value(atOnce, 'atOnce', 'is not at least 1');
  }

  /// Six: what a browser allows one host over HTTP/1.1, so a server that answered a canvas
  /// before HTTP/2 answers it as it did, and enough to hide one fetch's latency behind others.
  static const defaultAtOnce = 6;

  /// How many images are fetched at once, at most.
  final int atOnce;

  final http.Client _client;
  var _fetching = 0;
  final _waiting = Queue<Completer<void>>();

  /// The image [file] names, decoded [width] pixels across when given (a thumbnail), else at
  /// its own size.
  ImageProvider<Object> of(FileAt file, {int? width}) =>
      ResizeImage.resizeIfNeeded(width, null, FrameImage(this, file));

  /// The bytes of [file], fetched in their turn. A [FrameImageUnfetched] when the server
  /// answers anything but 200, once [RetryingClient] has sent it again as it may.
  Future<Uint8List> bytes(FileAt file) async {
    if (_fetching < atOnce) {
      _fetching++;
    } else {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    }
    try {
      final response = await _client.get(file.url, headers: file.headers);
      if (response.statusCode != 200) throw FrameImageUnfetched(file.url, response.statusCode);
      return response.bodyBytes;
    } finally {
      // The turn is handed on, not given back and taken again, so a fetch that ends cannot let
      // a new one in ahead of those waiting.
      if (_waiting.isNotEmpty) {
        _waiting.removeFirst().complete();
      } else {
        _fetching--;
      }
    }
  }
}

/// A frame's image, fetched by [images] in its turn.
///
/// The same as another for the same [images] and URL: the token in [FileAt.headers] is not
/// part of it, as a session renewed reads the same bytes.
@immutable
final class FrameImage extends ImageProvider<FrameImage> {
  /// [file], fetched by [images].
  const FrameImage(this.images, this.file);

  /// What fetches it.
  final FrameImages images;

  /// Where it is, and with what headers.
  final FileAt file;

  @override
  Future<FrameImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<FrameImage>(this);

  @override
  ImageStreamCompleter loadImage(FrameImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(
        codec: _decode(key, decode),
        scale: 1,
        debugLabel: '${key.file.url}',
      );

  static Future<ui.Codec> _decode(FrameImage key, ImageDecoderCallback decode) async =>
      decode(await ui.ImmutableBuffer.fromUint8List(await key.images.bytes(key.file)));

  @override
  bool operator ==(Object other) =>
      other is FrameImage && identical(other.images, images) && other.file.url == file.url;

  @override
  int get hashCode => Object.hash(identityHashCode(images), file.url);

  @override
  String toString() => 'FrameImage(${file.url})';
}

/// The server answered [status] for the image at [url].
final class FrameImageUnfetched implements Exception {
  /// [url] answered [status].
  const FrameImageUnfetched(this.url, this.status);

  /// Where the image was asked for.
  final Uri url;

  /// What the server answered.
  final int status;

  @override
  String toString() => 'the server answered $status for $url';
}
