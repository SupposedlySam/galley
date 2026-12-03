import 'package:galley_core/galley_core.dart';

/// The page's address: what a link to the canvas said, and where the canvas keeps what it
/// shows, so that the address can be copied and shared as a link (DESIGN D21).
///
/// An interface so the canvas is tested without a browser: [MemoryPageAddress] in tests, the
/// browser's location in the built canvas (browser_page_address.dart, imported only by
/// main.dart).
abstract interface class PageAddress {
  /// The address as it is now.
  Uri get uri;

  /// Makes [uri] the page's address, without loading it and without a new history entry.
  void replace(Uri uri);

  /// Opens [uri] apart from the canvas, in a tab of its own, leaving the canvas where it is: a
  /// feature's pull request, read beside the round it was pushed for (DESIGN D33).
  void openApart(Uri uri);
}

/// A [PageAddress] that lasts as long as the page, and remembers each address it was given.
final class MemoryPageAddress implements PageAddress {
  /// An address that starts at [uri].
  MemoryPageAddress(Uri uri) : _uri = uri;

  Uri _uri;

  /// Every address [replace] was given, in order.
  final replaced = <Uri>[];

  /// Every address [openApart] was given, in order.
  final openedApart = <Uri>[];

  @override
  Uri get uri => _uri;

  @override
  void replace(Uri uri) {
    replaced.add(uri);
    _uri = uri;
  }

  @override
  void openApart(Uri uri) => openedApart.add(uri);
}

/// What an address says about the preview: nothing, a frame to open, or a link that could not
/// be read.
sealed class PreviewLink {
  const PreviewLink();

  /// The query parameter that names the frame: its key's canonical form.
  static const previewParameter = 'preview';

  /// The query parameter that names the round the frame was linked in.
  static const roundParameter = 'round';

  /// What [page] says about the preview.
  ///
  /// A link to a frame names its round too, so a link opened after a later round was pushed
  /// can say that the frame shown is not the one linked to. A link without a readable round,
  /// or whose frame key is not canonical, is [UnreadableLink]: said, not ignored, because a
  /// link that silently opened the board would read as the frame not existing.
  static PreviewLink of(Uri page) {
    final query = page.queryParameters;
    final frame = query[previewParameter];
    if (frame == null) return const NoPreviewLink();
    final round = int.tryParse(query[roundParameter] ?? '');
    if (round == null) {
      return const UnreadableLink('it names no round (`$roundParameter=<n>`)');
    }
    try {
      return LinkedFrame(round, FrameKey.parse(frame));
    } on FormatException catch (e) {
      return UnreadableLink(e.message);
    }
  }

  /// [page] with the preview of [frame] in round [n] in it, and every other parameter kept.
  static Uri to(Uri page, {required int n, required FrameKey frame}) => _with(page, {
    previewParameter: ['$frame'],
    roundParameter: ['$n'],
  });

  /// [page] with no preview in it, and every other parameter kept.
  static Uri without(Uri page) => _with(page, const {});

  static Uri _with(Uri page, Map<String, List<String>> preview) {
    final query = {
      for (final MapEntry(:key, :value) in page.queryParametersAll.entries)
        if (key != previewParameter && key != roundParameter) key: value,
      ...preview,
    };
    if (query.isNotEmpty) return page.replace(queryParameters: query);
    // No query left: written without a `?`, which `replace` with an empty map would keep.
    return Uri(
      scheme: page.scheme,
      userInfo: page.userInfo,
      host: page.host,
      port: page.hasPort ? page.port : null,
      path: page.path,
      fragment: page.hasFragment ? page.fragment : null,
    );
  }
}

/// No preview named: the board.
final class NoPreviewLink extends PreviewLink {
  /// The address names no preview.
  const NoPreviewLink();
}

/// A frame to open in the preview, as linked in round [round].
final class LinkedFrame extends PreviewLink {
  /// [frame], linked in [round].
  const LinkedFrame(this.round, this.frame);

  /// The round the link was made in.
  final int round;

  /// The frame.
  final FrameKey frame;
}

/// A preview named, and not readable, with why.
final class UnreadableLink extends PreviewLink {
  /// A link not read, because of [reason].
  const UnreadableLink(this.reason);

  /// Why it could not be read.
  final String reason;
}
