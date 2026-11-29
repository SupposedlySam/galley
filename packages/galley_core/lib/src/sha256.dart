/// A SHA-256 as Galley names bytes by it: 64 lower-case hex digits, nothing else.
///
/// One form, so a name the CLI writes is the name the server's judge takes, the front door
/// stores under and the canvas fetches. Rejected: each reader its own pattern, which is what
/// three of them had (a frame record, the judge, the client of `/files`), free to drift one
/// to upper case or to a prefix the others refuse.
abstract final class Sha256 {
  static final _hex = RegExp(r'^[0-9a-f]{64}$');

  /// Whether [value] is a SHA-256 in Galley's form.
  static bool isName(String value) => _hex.hasMatch(value);
}
