import 'exchange.dart';

/// `GET /status`: whether everything a sign-in needs answers, each part named with what is
/// wrong with it (`null` when nothing is), and 503 when any part is wrong.
///
/// Apart from `/readyz`, which is the door's readiness and asks only zonai: a proxy takes a
/// door that is not ready out of rotation, and a dead mail relay must not take the canvas down
/// with it, as reviewers already signed in keep working. Rejected: the relay in `/readyz`
/// (docs/DESIGN.md D19 sketched it under `/healthz`). An operator watches this instead, and
/// sees a relay that stopped before a reviewer waits for a code that never arrives.
final class FrontStatus {
  /// The status of [parts], by name: each answers what is wrong with it, or null.
  FrontStatus(this.parts);

  /// Each part, by name.
  final Map<String, Future<String?> Function()> parts;

  /// What `GET /status` is answered.
  Future<Answer> answer() async {
    final names = parts.keys.toList();
    final problems = await Future.wait([for (final name in names) parts[name]!()]);
    final status = {for (final (i, name) in names.indexed) name: problems[i]};
    return Answer.json(
      problems.every((p) => p == null) ? 200 : 503,
      status,
      headers: {'cache-control': 'no-store'},
    );
  }
}
