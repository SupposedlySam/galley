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
final class ZonaiConnection {
  /// The server at [url], reached through [client] (package:http's default when null).
  factory ZonaiConnection(Uri url, {http.Client? client}) {
    final retrying = RetryingClient(client ?? http.Client());
    return ZonaiConnection._(
      url,
      retrying,
      Server(
        client: HttpPackageClient(client: retrying),
        storage: ZonaiStorage.memory(),
        baseUrl: url,
      ),
    );
  }

  ZonaiConnection._(this.url, this._http, this._server);

  /// Where the server is.
  final Uri url;

  final http.Client _http;
  final Server _server;

  /// Signing in to it.
  late final GalleyAuth auth = ZonaiAuth(_server.auth);

  /// Its rows and bytes, as [session]'s user.
  GalleyStore as(Session session) =>
      ZonaiStore(_server.db, FrontDoorFiles(_http, server: url, token: session.token), session);

  /// Its tables, as the user whose session [token] is: what the front door reads to ask
  /// zonai, as the caller, who may reach a file. A [Session] is not needed for that, and the
  /// front door has only the token the request carried.
  ZonaiTables tables(String token) => ZonaiTables(_server.db, token: token);

  /// Closes the connection; nothing is sent after.
  void close() => _http.close();
}
