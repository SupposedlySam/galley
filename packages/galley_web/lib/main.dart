import 'package:galley_server/galley_server.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import 'src/app.dart';
import 'src/browser_page_address.dart';
import 'src/browser_session_store.dart';
import 'src/canvas_model.dart';
import 'src/entry_page.dart';
import 'src/served_galley.dart';
import 'src/server_entry.dart';

/// The canvas, served from the same origin as its API, so the API is wherever the page is.
///
/// On a Galley server, which serves the canvas from its public directory (`galley host`) and
/// says so in the page ([serverPageName]), the user signs in, and the canvas reads a galley
/// as them: the one `?galley=<id>` names, or at the bare address, the one they are in, or the
/// one they choose. A link with `?galley=<id>` is a server's whatever the page says, as it was
/// before servers said so. Otherwise the page is `galley serve`'s, on this machine, and
/// `?by=<name>` names the reviewer.
///
/// Said by the page and the link, not guessed from what answers: `galley serve` and the
/// server both answer under `/api`, and a canvas that probed would read an outage of one as
/// the other.
void main() {
  final client = http.Client();
  final onServer =
      galleyOf(Uri.base) != null ||
      web.document.querySelector('meta[name="$serverPageName"]') != null;
  runApp(
    !onServer
        ? GalleyCanvasApp(
            model: CanvasModel(
              ServedGalley(client, Uri.base),
              reviewer: Uri.base.queryParameters['by'] ?? '',
            ),
            address: const BrowserPageAddress(),
          )
        : ServerCanvasApp(
            entry: ServerEntry(
              ServerDoor(ZonaiConnection(serverOf(Uri.base), client: client)),
              const BrowserSessionStore(),
              const BrowserPageAddress(),
            ),
          ),
  );
}
