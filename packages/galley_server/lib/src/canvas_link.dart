// Where a galley's canvas is on a server, said once for the CLI that prints the link and the
// canvas that reads it (docs/DESIGN.md D15).
//
// The server serves the canvas's build at its root (`galley host`), so the page and the API
// share an origin and a root: the API is `<root>api/`, and the link names the galley by a
// query parameter. Rejected: a path (`<root>g/<id>`). The server would have to answer it with
// the canvas's page, and the canvas would have to tell its own root from the path; a query
// leaves the page at the root, where its assets are.

/// The query parameter that names the galley on its canvas's link.
const galleyParameter = 'galley';

/// The canvas of galley [galleyId] on the server at [root].
Uri canvasLink(Uri root, String galleyId) => root.replace(
  path: root.path.endsWith('/') ? root.path : '${root.path}/',
  queryParameters: {galleyParameter: galleyId},
);

/// The galley [page] names, or null when it names none.
String? galleyOf(Uri page) => switch (page.queryParameters[galleyParameter]?.trim()) {
  final id? when id.isNotEmpty => id,
  _ => null,
};

/// The server's root, for the canvas at [page]: the directory the page is in, with no query
/// or fragment: the galley named in the page's query is not the API's, and a client that
/// kept its base's query would send it on every request.
Uri serverOf(Uri page) {
  final path = page.path;
  return Uri(
    scheme: page.scheme,
    host: page.host,
    port: page.port,
    path: path.substring(0, path.lastIndexOf('/') + 1),
  );
}

/// The name of the `<meta>` by which the canvas's page says a Galley server served it
/// (galley_front's `Canvas` puts it there), so the canvas at the server's bare address signs
/// in and finds the user's galleys, where the same canvas from `galley serve` reads the API
/// on this machine.
///
/// Said by the server, in the page, before the canvas runs: nothing is asked of the network
/// to find it out, so an outage of one server is never read as the other kind. A page with
/// no such `<meta>` is `galley serve`'s, or an older server's, which the canvas reads as it
/// always has. Rejected: probing `/api`, and a link parameter of its own, which the bare
/// address a reviewer types would not carry.
const serverPageName = 'galley-server';
