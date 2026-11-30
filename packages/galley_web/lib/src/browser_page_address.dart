import 'package:web/web.dart' as web;

import 'page_address.dart';

/// The browser's location as the canvas's [PageAddress].
///
/// [replace] is `history.replaceState`, with the entry's state kept as it was. Flutter's web
/// engine owns the page's history: it tags the entry it is on through `history.state`, and
/// when a back press lands on an entry it did not tag, it steps back again (the engine's
/// `SingleEntryBrowserHistory.onPopState`). So the state stays Flutter's. Rejected:
/// `pushState`, which would give each frame of the preview a history entry for the back button
/// to step through. The engine would find those entries untagged and step past them. The
/// engine also builds every address it writes from the page's live `location.search`, so the
/// query the canvas writes survives the engine's own writes.
final class BrowserPageAddress implements PageAddress {
  /// The page's address.
  const BrowserPageAddress();

  @override
  Uri get uri => Uri.parse(web.window.location.href);

  @override
  void replace(Uri uri) {
    final history = web.window.history;
    history.replaceState(history.state, '', uri.toString());
  }
}
