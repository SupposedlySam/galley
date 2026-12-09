import 'package:galley_core/galley_core.dart';
import 'package:material_ui/material_ui.dart';

import 'canvas_model.dart';

/// Above the panel's tabs, where a reviewer lands: whether the round shown is approved, what
/// each reviewer last said of it, and their own Approve and Ask for changes (DESIGN D34).
///
/// Above the tabs, not in one, so "is this round done?" is answered before a comment is opened.
/// Rejected: a third tab, which a reviewer who came to check answers would never open.
///
/// A verdict is asked for in two steps: the choice, then a note and the send, with how many
/// comments are still unresolved said beside it. An approval with three comments still open is
/// allowed, as the reviewer may judge them minor, but it is made knowing that.
class VerdictBar extends StatefulWidget {
  /// The bar for [shown], acting through [model].
  const VerdictBar({super.key, required this.model, required this.shown});

  /// What a reviewer does.
  final CanvasModel model;

  /// The round shown, the one a verdict is given on.
  final Shown shown;

  @override
  State<VerdictBar> createState() => _VerdictBarState();
}

class _VerdictBarState extends State<VerdictBar> {
  /// The verdict being written, or null while none is.
  VerdictKind? _giving;
  final _note = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _choose(VerdictKind? kind) => setState(() {
    _giving = kind;
    _error = null;
  });

  Future<void> _send(VerdictKind kind) async {
    setState(() => _sending = true);
    final why = await widget.model.giveVerdict(kind, note: _note.text);
    if (!mounted) return;
    setState(() {
      _sending = false;
      _error = why;
      if (why == null) {
        _giving = null;
        _note.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.model,
    builder: (context, _) {
      final theme = Theme.of(context);
      final quiet = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
      final n = widget.shown.n;
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: switch (widget.model.review) {
            ReviewUnread() ||
            ReviewReading() => [Text('Reading what reviewers said of round $n…', style: quiet)],
            ReviewUnknown(:final why) => [
              SelectableText(
                key: const ValueKey('verdict unknown'),
                'Whether round $n is approved is not known: $why',
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
              ),
            ],
            ReviewRead(:final approvals, :final reviewers) => [
              ..._said(approvals, theme, quiet),
              ..._toSpeak(approvals, reviewers, theme, quiet),
              const SizedBox(height: 8),
              ..._actions(approvals, theme, quiet),
            ],
          },
        ),
      );
    },
  );

  /// What was said of the round shown, and the newest approved round when it is another.
  List<Widget> _said(Approvals approvals, ThemeData theme, TextStyle? quiet) {
    final n = widget.shown.n;
    final on = approvals.on(n);
    final marks = [for (final m in widget.shown.marks) m.mark];
    final headline = approvals.approved(n)
        ? 'Round $n is approved'
        : on.isEmpty
        ? 'No verdict on round $n yet'
        : 'Changes asked on round $n';
    return [
      Text(headline, key: const ValueKey('verdict headline'), style: theme.textTheme.titleSmall),
      for (final v in on)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            key: ValueKey('verdict by ${v.by}'),
            '${v.by}${v.via == null ? '' : ' (via ${v.via})'} '
            '${v.kind == VerdictKind.approved ? 'approved' : 'asked for changes'}'
            '${v.note == null ? '' : ': ${v.note}'} · '
            '${_comments(unresolvedWhen(v, marks))} unresolved then',
            style: quiet,
          ),
        ),
      if (!approvals.approved(n))
        if (approvals.newestApproved case final m?)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              key: const ValueKey('verdict newest approved'),
              'The newest approved round is $m.',
              style: quiet,
            ),
          ),
    ];
  }

  /// Who has not yet said anything of the round shown (DESIGN D36), or that who may is not
  /// known. Said, not left out: "Round 2 is approved" over one reviewer of three reads as all
  /// three approving. Nothing is said when every reviewer has spoken, as each is then listed.
  List<Widget> _toSpeak(
    Approvals approvals,
    Recorded<List<String>> reviewers,
    ThemeData theme,
    TextStyle? quiet,
  ) {
    final n = widget.shown.n;
    final line = switch (reviewers) {
      Known(value: final names) when names.isEmpty =>
        'This galley has no reviewers yet: its owner invites them.',
      Known(value: final names) => switch (approvals.stillToSpeak(n, names)) {
        [] => null,
        final silent => 'No verdict yet from ${_and(silent)}.',
      },
      Unrecorded(:final reason) => 'Who else reviews round $n is not known: $reason',
    };
    if (line == null) return const [];
    return [
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(line, key: const ValueKey('verdict still to speak'), style: quiet),
      ),
    ];
  }

  /// `a`, `a and b`, `a, b and c`.
  static String _and(List<String> names) => names.length == 1
      ? names.single
      : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';

  /// The reviewer's own verdict: the two choices, or the one being written.
  ///
  /// The choice the reviewer's newest verdict on the round made is shown as given, with a tick,
  /// and cannot be pressed: pressable, it read as not yet given (observed on 0.5.25). The other
  /// stays, as a reviewer may change their mind, and nothing is replaced (D34).
  ///
  /// The galley's owner is offered neither, and told why: the server refuses an owner's verdict,
  /// so the two buttons offered them only a refusal (observed on the first adopter, signed in
  /// as its owner). Rejected: hiding the bar's actions without a word, which reads as the
  /// verdicts not having loaded.
  List<Widget> _actions(Approvals approvals, ThemeData theme, TextStyle? quiet) {
    final n = widget.shown.n;
    if (widget.model.signedIn?.owns ?? false) {
      return [
        Text(
          key: const ValueKey('verdict owner'),
          'You own this galley, so you give no verdict: its reviewers approve round $n or ask '
          'for changes.',
          style: quiet,
        ),
      ];
    }
    if (widget.model.reviewer.isEmpty) {
      return [
        Text(
          'Say who you are in the toolbar to approve round $n or ask for changes.',
          style: quiet,
        ),
      ];
    }
    final error = [
      if (_error case final e?)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: SelectableText(
            key: const ValueKey('verdict error'),
            e,
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
          ),
        ),
    ];
    final giving = _giving;
    if (giving == null) {
      final mine = approvals
          .on(n)
          .where((v) => v.by == widget.model.reviewer)
          .map((v) => v.kind)
          .firstOrNull;
      Widget given(String label) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.check, size: 16),
          const SizedBox(width: 6),
          // Flexible: on a narrow panel the label wraps, where it ran past the button.
          Flexible(child: Text(label)),
        ],
      );
      return [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonal(
              key: const ValueKey('verdict approved'),
              onPressed: mine == VerdictKind.approved ? null : () => _choose(VerdictKind.approved),
              child: mine == VerdictKind.approved
                  ? given('You approved round $n')
                  : Text('Approve round $n'),
            ),
            OutlinedButton(
              key: const ValueKey('verdict changes_asked'),
              onPressed: mine == VerdictKind.changesAsked
                  ? null
                  : () => _choose(VerdictKind.changesAsked),
              child: mine == VerdictKind.changesAsked
                  ? given('You asked for changes')
                  : const Text('Ask for changes'),
            ),
          ],
        ),
        ...error,
      ];
    }
    final unresolved = widget.shown.marks.where((m) => !m.mark.status.isFinal).length;
    return [
      if (unresolved > 0)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            key: const ValueKey('verdict unresolved'),
            '${_comments(unresolved)} ${unresolved == 1 ? 'is' : 'are'} unresolved.',
            style: quiet,
          ),
        ),
      TextField(
        key: const ValueKey('verdict note'),
        controller: _note,
        enabled: !_sending,
        autofocus: true,
        maxLines: null,
        decoration: InputDecoration(
          isDense: true,
          border: const OutlineInputBorder(),
          hintText: giving == VerdictKind.approved
              ? 'A note (optional)'
              : 'What is still to change (optional: the comments say what)',
        ),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton(
            key: const ValueKey('verdict send'),
            onPressed: _sending ? null : () => _send(giving),
            child: Text(
              giving == VerdictKind.approved ? 'Approve round $n' : 'Ask for changes on round $n',
            ),
          ),
          TextButton(
            key: const ValueKey('verdict cancel'),
            onPressed: _sending ? null : () => _choose(null),
            child: const Text('Cancel'),
          ),
        ],
      ),
      ...error,
    ];
  }

  static String _comments(int count) => '$count ${count == 1 ? 'comment' : 'comments'}';
}
