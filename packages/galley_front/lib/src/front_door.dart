import 'package:galley_core/galley_core.dart' show ReleaseSaid, galleyVersion;
import 'package:galley_server/mail_sink.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'access_gate.dart';
import 'access_sign_in.dart';
import 'blob_store.dart';
import 'canvas.dart';
import 'exchange.dart';
import 'file_access.dart';
import 'front_files.dart';
import 'front_settings.dart';
import 'front_status.dart';
import 'relay_check.dart';
import 'zonai_door.dart';
import 'zonai_passage.dart';

/// Galley's front door (docs/DESIGN.md D19): the one address a reviewer's browser and the CLI
/// reach. Every request is one of these:
///
/// - zonai's: under `/auth` or `/db`, passed to zonai ([ZonaiDoor]) if [ZonaiPassage] admits it,
///   and 404 if not;
/// - a file's: `/files/<sha256>` ([FrontFiles]);
/// - the status of what a sign-in needs: `GET /status` ([FrontStatus]);
/// - which release of Galley this is: `GET /version`, `{"galley": "<version>"}`;
/// - signing in as Cloudflare Access proved the request is from: `POST /access`
///   ([AccessSignIn]), when the server sits behind Access, and 404 when not;
/// - `galley serve`'s API, `/api` and under it, which is not this server's: 404, saying how a
///   galley here is opened ([notServe]);
/// - the canvas's: any other `GET` or `HEAD` ([Canvas]).
///
/// Anything else is 404. The routing is here, once, and not in the framework's routes, so
/// what reaches what is decided and tested in one place; the server (`routes/`) hands every
/// request here. The door's health is the framework's (`/healthz`, `/readyz`), answered before
/// any request reaches this.
///
/// Behind Cloudflare Access ([access]), every request is first checked to have come through
/// it ([AccessGate]), and refused 403 if not, whatever it asks for; and a code is not asked
/// for, nor given, from outside (`/auth` and `/auth/confirm` are refused): `POST /access` is
/// the one way to sign in (docs/DESIGN.md D51).
final class FrontDoor {
  /// The door to [zonai], [files], [status] and [canvas], behind [access] when it is given.
  const FrontDoor({
    required this.zonai,
    required this.files,
    required this.status,
    required this.canvas,
    this.access,
  });

  /// The door [settings] state, asking zonai through [client] by [zonai]: the one place its
  /// parts are put together. The bytes are kept under `files` on the volume, apart from
  /// anything else an operator keeps there. Behind Cloudflare Access, [mail] is the catcher
  /// zonai mails its codes to, which the door must have bound before zonai sends one
  /// ([openMail]).
  factory FrontDoor.serving(
    FrontSettings settings,
    http.Client client, {
    required ZonaiDoor zonai,
    MailSink? mail,
  }) {
    final cloudflare = settings.operator.access;
    if ((cloudflare == null) != (mail == null)) {
      throw ArgumentError('a catcher is given exactly when the server is behind Access');
    }
    final gate = cloudflare == null ? null : AccessGate(cloudflare, client);
    return FrontDoor(
      zonai: zonai,
      files: FrontFiles(
        BlobStore(p.join(settings.data, 'files')),
        ZonaiFileAccess(settings.zonai, client),
      ),
      status: FrontStatus({
        'zonai': zonai.problem,
        'mail': RelayCheck(settings.operator.relay).problem,
        'access': ?gate?.problem,
      }),
      canvas: Canvas(settings.canvas),
      access: gate == null
          ? null
          : (gate: gate, signIn: AccessSignIn(client, settings.zonai, mail!)),
    );
  }

  /// The catcher [settings] make the relay, bound on loopback; null when the server is not
  /// behind Access, and mail goes to the operator's relay.
  static Future<MailSink?> openMail(FrontSettings settings) async =>
      switch (settings.operator.access) {
        null => null,
        final a => MailSink.start(port: a.mailPort, keep: false),
      };

  /// Cloudflare Access, which every request must have come through, and the sign-in it gives;
  /// null when the server signs in by mailed codes.
  final ({AccessGate gate, AccessSignIn signIn})? access;

  /// The door to zonai.
  final ZonaiDoor zonai;

  /// The bytes.
  final FrontFiles files;

  /// The status.
  final FrontStatus status;

  /// The canvas.
  final Canvas canvas;

  static const _files = '/files/';

  /// Which release this door is, so an operator who redeployed can see that it took (see
  /// [galleyVersion]). Its own path, not a part of `/status`: every value there is a problem
  /// or null, and a version would read as one. Unauthenticated, as `/status` is: anyone can
  /// read the same from the canvas a reviewer is sent, and the code is public.
  static final _version = Answer.json(
    200,
    ReleaseSaid.json,
    headers: {'cache-control': 'no-store'},
  );

  /// What a request for `galley serve`'s API is answered here.
  ///
  /// The canvas reads `galley serve`'s API at `/api` whenever its address has no
  /// `?galley=<id>` (galley_web's `main.dart`), so a reviewer who types this server's bare
  /// address asks for `/api/galley`. Observed on the first adopting app's server (0.5.4): the
  /// door answered it with `index.html`, and the reviewer read "answered 200, not JSON", a
  /// dead end. A refusal in JSON is shown in its own words instead, and these say what to do.
  /// Rejected: the canvas probing which kind of server it is on (see `main.dart`). Since
  /// 0.5.7 the page says it ([Canvas.marked]), and the canvas at the bare address signs in and
  /// finds the reviewer's galleys itself, so this answers a canvas older than that, or a
  /// request typed by hand.
  static final notServe = Answer.refusal(
    404,
    'not_found',
    'This is a Galley server: a galley here opens from the link you were sent, which ends in '
        '?galley=<id>. Ask the galley\'s owner for it.',
  );

  static const _api = '/api';

  static const _access = '/access';

  /// What a code asked for, or given, from outside is answered behind Access.
  static final _byAccessOnly = Answer.refusal(
    403,
    'access_sign_in',
    'This server signs in through Cloudflare Access, not by a mailed code: sign in with '
        '`galley login <url>` and no --email, or open it in a browser.',
  );

  /// What [request] is answered.
  Future<Answer> answer(FrontRequest request) async {
    final path = request.path;
    if (access case (:final gate, :final signIn)) {
      final AccessIdentity who;
      try {
        who = await gate.check(request.headers);
      } on AccessRefused catch (e) {
        return e.answer;
      }
      if (path == _access) {
        return request.method == 'POST' ? signIn.answer(who, request.client) : Answer.notFound;
      }
      if (path == '/auth' || path == '/auth/confirm') return _byAccessOnly;
    }
    if (path == _access) return Answer.notFound;
    if (ZonaiPassage.isZonais(path)) return zonai.pass(request);
    // Whatever follows is the name, which [FrontFiles] alone judges: one with a `/` in it is
    // no SHA-256, and is refused there as every other name that is not.
    if (path.startsWith(_files)) return files.answer(request, path.substring(_files.length));
    if (path == '/files') return Answer.notFound;
    if (path == '/status') return request.method == 'GET' ? status.answer() : Answer.notFound;
    if (path == ReleaseSaid.path) return request.method == 'GET' ? _version : Answer.notFound;
    if (path == _api || path.startsWith('$_api/')) return notServe;
    if (request.method == 'GET' || request.method == 'HEAD') return canvas.answer(request);
    return Answer.notFound;
  }
}
