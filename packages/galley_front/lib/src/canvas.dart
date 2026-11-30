import 'dart:convert';
import 'dart:io';

import 'package:galley_server/galley_server.dart' show serverPageName;

import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;

import 'exchange.dart';

/// The built canvas (galley_web's `build/web`), served from the one origin its API is on, so a
/// browser calls the API without a cross-origin request.
///
/// - A path names a file under [root], and never one outside it: a path with a `..`, or one
///   that resolves out of the root by any other means, is not served.
/// - A path with no extension that names no file is a route of the canvas's own (a deep link
///   to a galley), and is answered `index.html`, so a reload lands where it was. A missing
///   path with an extension is a file that is not there, and is 404: answering it the page
///   would hand a script the HTML of `index.html` for its source.
/// - The canvas's own page, `index.html` at the root, is answered marked as a Galley server's
///   ([marked]), so the canvas at the bare address signs in rather than reading `galley
///   serve`'s API. Every other file is answered as it is.
/// - Every answer is `no-cache`: the canvas is replaced whole on a deploy, and its file names
///   do not change with their content, so a cached file could pair an old script with a new
///   page. Not done: validators (an `ETag`), so each load fetches the canvas again.
final class Canvas {
  /// The canvas built at [root].
  Canvas(String root) : root = p.normalize(p.absolute(root));

  /// Where it is built.
  final String root;

  /// What the page says to mark it a Galley server's.
  static const mark = '<meta name="$serverPageName" content="sign-in">';

  /// [page], the canvas's built `index.html`, with [mark] last in its head; or first, when it
  /// has no head, where a browser reads a `<meta>` into the head it makes.
  ///
  /// Marked here, as it is served, rather than in the build: the same build is the canvas of
  /// `galley serve`, which must not be marked, and is pinned by its hash (galley_cli's
  /// `canvas.dart`), which a build changed for the server would no longer match.
  static String marked(String page) {
    final head = page.indexOf('</head>');
    return head < 0 ? '$mark$page' : '${page.substring(0, head)}$mark${page.substring(head)}';
  }

  /// What a `GET` or `HEAD` of [path] is answered.
  Future<Answer> answer(FrontRequest request) async {
    final file = await _file(request.path);
    if (file == null) return Answer.notFound;
    final type = lookupMimeType(file.path) ?? 'application/octet-stream';
    final headers = {
      'content-type': type.startsWith('text/') ? '$type; charset=utf-8' : type,
      'cache-control': 'no-cache',
      'x-content-type-options': 'nosniff',
    };
    if (await _isPage(file)) {
      final page = utf8.encode(marked(await file.readAsString()));
      return request.method == 'HEAD'
          ? Answer(200, headers: headers, length: page.length)
          : Answer.bytes(200, page, headers: headers);
    }
    return Answer(
      200,
      headers: headers,
      body: request.method == 'HEAD' ? null : file.openRead(),
      length: await file.length(),
    );
  }

  /// Whether [file], resolved as [_inside] resolves it, is the canvas's page.
  Future<bool> _isPage(File file) async {
    final page = File(p.join(root, 'index.html'));
    try {
      return file.path == await page.resolveSymbolicLinks();
    } on FileSystemException {
      return false;
    }
  }

  Future<File?> _file(String path) async {
    final String decoded;
    try {
      decoded = Uri.decodeComponent(path);
    } on ArgumentError {
      return null;
    }
    // Decoded first, so a `%2e%2e` or a `%2f` climbs here as it would on the volume; then
    // normalized, so every `..` is spent, and a path that climbed out of the root is refused
    // before anything outside it is looked at, so no answer tells what exists there. This is
    // also what keeps a climb to a path with no extension from being answered the page.
    // [_inside] is the check against links, which no reading of the path can see. Rejected:
    // refusing `..` and `\` segment by segment as well, which a mutation showed added nothing
    // this does not already refuse, on POSIX or on Windows, where `\` is a separator.
    final segments = p.url.split(decoded).where((s) => s != '/');
    final named = p.normalize(p.joinAll([root, ...segments]));
    if (named != root && !p.isWithin(root, named)) return null;
    for (final candidate in [named, p.join(named, 'index.html')]) {
      if (await FileSystemEntity.type(candidate) == FileSystemEntityType.file) {
        return _inside(candidate);
      }
    }
    return p.extension(named).isEmpty ? _inside(p.join(root, 'index.html')) : null;
  }

  /// [path] when, with every link resolved, it is still under the root: a link inside the
  /// canvas that points out of it is not followed.
  Future<File?> _inside(String path) async {
    try {
      final real = await File(path).resolveSymbolicLinks();
      final realRoot = await Directory(root).resolveSymbolicLinks();
      return p.isWithin(realRoot, real) ? File(real) : null;
    } on FileSystemException {
      return null;
    }
  }
}
