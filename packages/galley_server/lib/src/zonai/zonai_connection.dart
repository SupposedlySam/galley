import 'package:http/http.dart' as http;
import 'package:revali_client/revali_client.dart' show HttpPackageClient;
import 'package:zonai_client/server.dart';
import 'package:zonai_client/zonai_client.dart' show ZonaiStorage;

import '../sign_in.dart';
import '../store.dart';
import 'front_door_files.dart';
import 'retrying_client.dart';
import 'zonai_auth.dart';
import 'zonai_store.dart';
import 'zonai_tables.dart';

/// A connection to a Galley server built on zonai, at [url]: how to sign in to it, and its
/// rows and bytes as one signed-in user reads and writes them. What the CLI and the canvas
/// both connect to.
///
/// One HTTP client serves every request, sent again as [RetryingClient] says it safely can.
/// Each request is given the session it is made as: the session is Galley's, kept where only
/// its owner reads it (docs/DESIGN.md D15). zonai_client is given a storage in memory, which it
/// only ever writes (its base URL as `Server` is made, and a response's cookies) and never
/// reads back into a request (zonai_client 0.3.8, revali_client 3.1.0), so no session reaches
/// a request through it. Rejected: [ZonaiStorage.none], which asserts on the first of those
/// writes; and zonai_client's `ZonaiClient`, whose interceptor sends the token it stored last,
/// which would make every store share one user's session.
final class ZonaiConnection implements GalleyConnection {
  /// The server at [url], reached through [client] (package:http's default when null).
  ///
  /// [url] is the server's root, with a path when it is served under one, ending in `/` or
  /// not: zonai's API and the files are both under it.
  ///
  /// A rate limit is waited out for up to [longestWait] ([RetryingClient.longest]). Zero for a
  /// connection made on someone else's behalf, the front door's: it answers them busy at once
  /// and they wait, so one request is never held by two waits stacked.
  ///
  /// Every request carries [headers] as well: what a proxy in front of the server asks for,
  /// such as the `cf-access-token` Cloudflare Access takes from a client that is not a browser
  /// (docs/DESIGN.md D51). They are added beneath the retries, so a request sent again carries
  /// them again.
  factory ZonaiConnection(
    Uri url, {
    http.Client? client,
    Duration longestWait = RetryingClient.window,
    Map<String, String> headers = const {},
  }) {
    final base = client ?? http.Client();
    final retrying = RetryingClient(
      headers.isEmpty ? base : _Headed(base, headers),
      longest: longestWait,
    );
    final root = url.replace(path: url.path.replaceFirst(RegExp(r'/+$'), ''));
    return ZonaiConnection._(
      url,
      root,
      retrying,
      Server(
        client: HttpPackageClient(client: retrying),
        storage: ZonaiStorage.memory(),
        // With no `/` at its end: revali_client 3.1.0 joins its base and a path as text
        // (`'$base$path'`, revali_client.dart), so the root the CLI gives, which ends in one,
        // asked for `//auth`, and the door answered 404.
        baseUrl: root,
      ),
    );
  }

  ZonaiConnection._(this.url, this._root, this._http, this._server);

  /// Where the server is.
  final Uri url;

  /// [url] without a `/` at its end, which every path is put under.
  final Uri _root;

  final http.Client _http;
  final Server _server;

  @override
  late final GalleyAuth auth = ZonaiAuth(_server.auth, _http, _root);

  /// Its rows and bytes, as [session]'s user.
  @override
  GalleyStore as(Session session) =>
      ZonaiStore(_server.db, FrontDoorFiles(_http, server: _root, token: session.token), session);

  /// Its tables, as the user whose session [token] is: what the front door reads to ask
  /// zonai, as the caller, who may reach a file. A [Session] is not needed for that, and the
  /// front door has only the token the request carried.
  ZonaiTables tables(String token) => ZonaiTables(_server.db, token: token);

  @override
  void close() => _http.close();
}

/// [_inner], with [_headers] on every request, over any the request set itself.
final class _Headed extends http.BaseClient {
  _Headed(this._inner, this._headers);

  final http.Client _inner;
  final Map<String, String> _headers;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers.addAll(_headers);
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}
