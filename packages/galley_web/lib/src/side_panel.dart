import 'package:galley_core/galley_core.dart';
import 'package:material_ui/material_ui.dart';

import 'board.dart';
import 'canvas_model.dart';
import 'canvas_view.dart';
import 'compare.dart';
import 'marks.dart';
import 'verdict_bar.dart';
import 'widget_choice.dart';

/// Beside the board: the round shown ([RoundHead]), whether it is approved ([VerdictBar]), then
/// the comments,
/// filtered, and what changed since the reviewer's last visit, in two tabs; or the open
/// comment's thread.
///
/// Every comment is listed under some filter, including those the board cannot draw, each with
/// why it is not drawn (DESIGN: an unknown is never nothing). Rejected: listing only the comments
/// on the board, which would hide exactly the ones a reviewer most needs to see, the ones that
/// lost their widget.
class SidePanel extends StatelessWidget {
  /// The panel for [shown].
  const SidePanel({
    super.key,
    required this.model,
    required this.view,
    required this.shown,
    required this.onShow,
    required this.openApart,
    this.onPreview,
    this.onOnlyFeature,
  });

  /// What a reviewer does.
  final CanvasModel model;

  /// Shows only the frames the round's feature touched, or every frame again ([RoundHead]);
  /// by default, [CanvasModel.onlyFeature] is set and nothing else is done.
  final void Function(bool only)? onOnlyFeature;

  /// The tab and filter chosen.
  final CanvasView view;

  /// The round shown.
  final Shown shown;

  /// Moves the board to a frame.
  final void Function(FrameKey frame) onShow;

  /// Opens a link apart from the canvas ([PageAddress.openApart]).
  final void Function(Uri link) openApart;

  /// Opens a frame in the preview (DESIGN D21).
  final void Function(FrameKey frame)? onPreview;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      RoundHead(
        model: model,
        shown: shown,
        openApart: openApart,
        onOnlyFeature: onOnlyFeature ?? (only) => model.onlyFeature = only,
      ),
      const Divider(height: 1),
      Expanded(child: _below()),
    ],
  );

  Widget _below() => ListenableBuilder(
    listenable: view,
    builder: (context, _) => switch (model.selectedMark) {
      final m? => Thread(
        model: model,
        shown: shown,
        mark: m,
        onShow: onShow,
        onPreview: onPreview,
        view: view,
      ),
      null => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // At most half of what is below the head, scrolling past that: the bar grows with
          // every reviewer and note, and unbounded it overflowed a short window once it also
          // named the reviewers still to speak (observed in a 265 px panel). Half, as the
          // comments below are what most visits are for. Rejected: clipping it, which hides
          // verdicts without a word.
          Flexible(
            child: SingleChildScrollView(
              child: VerdictBar(model: model, shown: shown),
            ),
          ),
          const Divider(height: 1),
          _Tabs(model: model, view: view),
          const Divider(height: 1),
          Expanded(
            child: switch (view.tab) {
              PanelTab.comments => CommentList(
                model: model,
                view: view,
                shown: shown,
                onShow: onShow,
              ),
              PanelTab.changes => ListView(
                children: [SinceSection(model: model, board: shown.board, onShow: onShow)],
              ),
            },
          ),
        ],
      ),
    },
  );
}

class _Tabs extends StatelessWidget {
  const _Tabs({required this.model, required this.view});

  final CanvasModel model;
  final CanvasView view;

  @override
  Widget build(BuildContext context) {
    // The frames to look at again: changed, new, or not compared (an unknown is never
    // nothing). A gone frame is listed but not counted, as there is nothing of it to open;
    // rejected: counting every line of the list, which promises a frame the board lacks.
    final changed = switch (model.since) {
      ChangesSince(:final changes) =>
        changes.where((c) => c is! FrameSame && c is! FrameGone).length,
      _ => null,
    };
    Widget tab(PanelTab t, String label) {
      final on = view.tab == t;
      final theme = Theme.of(context);
      return InkWell(
        key: ValueKey('tab ${t.name}'),
        onTap: () => view.tab = t,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: on ? theme.colorScheme.onSurface : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(
              color: on ? theme.colorScheme.onSurface : theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        tab(PanelTab.comments, 'Comments'),
        tab(PanelTab.changes, changed == null ? 'Changes' : 'Changes ($changed)'),
      ],
    );
  }
}

/// The round shown, and the feature it was pushed for (DESIGN D33) with its links, over the
/// panel, above a comment's thread as well as the list, so it is in view whatever is open.
///
/// Here, not in the toolbar: there the feature's name was cut to ten characters at 1,024 px,
/// so two features named alike looked the same, and its links did not show at all (observed on
/// 0.5.24). The panel is as wide on every screen, and the name wraps.
///
/// A pull request that is a web address is a link, opened apart from the canvas and labelled
/// `PR #12` when the address ends in its number, the address in its tooltip. Any other link is
/// said as given ([RoundFeature]): Galley cannot tell where a ticket key leads.
///
/// Under the feature, what it touched (DESIGN D37): its frames counted against the round it is
/// based on ([FeatureTouched.said]), and a switch that shows only those frames on the board. Here,
/// with the feature it is about, rather than in the toolbar, which a phone has no room in.
class RoundHead extends StatelessWidget {
  /// The head for [shown].
  const RoundHead({
    super.key,
    required this.model,
    required this.shown,
    required this.openApart,
    required this.onOnlyFeature,
  });

  /// What the feature touched, and whether only that is shown.
  final CanvasModel model;

  /// The round shown.
  final Shown shown;

  /// Shows only the frames the feature touched, or every frame again.
  final void Function(bool only) onOnlyFeature;

  /// Opens a link apart from the canvas.
  final void Function(Uri link) openApart;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final feature = shown.round.feature;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            roundSummary(shown),
            key: const ValueKey('round summary'),
            style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          if (feature != null) ...[
            const SizedBox(height: 4),
            Text(feature.name, key: const ValueKey('feature'), style: theme.textTheme.titleSmall),
            if (feature.pr != null || feature.ticket != null || feature.branch != null)
              Wrap(
                key: const ValueKey('feature links'),
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (feature.pr case final pr?)
                    switch (FeatureLink.web(pr)) {
                      final url? => Tooltip(
                        message: '$url',
                        child: InkWell(
                          key: const ValueKey('feature pr'),
                          onTap: () => openApart(url),
                          child: Text(
                            FeatureLink.prSaid(pr),
                            style: quiet?.copyWith(
                              color: theme.colorScheme.primary,
                              decoration: TextDecoration.underline,
                            ),
                          ),
                        ),
                      ),
                      null => Text(FeatureLink.prSaid(pr), style: quiet),
                    },
                  if (feature.ticket case final t?) Text('ticket $t', style: quiet),
                  if (feature.branch case final b?) Text('branch $b', style: quiet),
                ],
              ),
            const SizedBox(height: 4),
            ...switch (model.feature) {
              FeatureNone() => const <Widget>[],
              FeatureReading() => [
                Text(
                  'Finding what it touched…',
                  key: const ValueKey('feature touched'),
                  style: quiet,
                ),
              ],
              FeatureUnknown(:final why) => [
                Text(
                  'What it touched is not known: $why. No frame is shown as touched or not.',
                  key: const ValueKey('feature touched'),
                  style: quiet,
                ),
                CompareWith(model: model),
              ],
              final FeatureCompared compared => [
                Text(compared.touched.said, key: const ValueKey('feature touched'), style: quiet),
                if (compared.narrows)
                  SwitchListTile(
                    key: const ValueKey('only feature'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(switch (compared.board.tiles.length) {
                      1 => 'Show only the frame it touched',
                      final k => 'Show only the $k frames it touched',
                    }, style: theme.textTheme.bodySmall),
                    value: model.onlyFeature,
                    onChanged: onOnlyFeature,
                  ),
                CompareWith(model: model),
              ],
            },
          ],
        ],
      ),
    );
  }
}

/// Which round the feature's round is compared with (DESIGN D37): its base, as the rule finds
/// it, or an earlier round a reviewer chooses ([CanvasModel.compareWith]). Nothing when there
/// is no earlier round to choose, or while the verdicts are not read: every comparison says
/// whether its round is approved, so none can be made then, and a choice that changed nothing
/// would read as one that was made.
///
/// Shown when what it touched is not known too: a base that does not read is a reason to
/// compare with another round, not to stop. Rejected: a field for the round's number, which
/// takes one that is not there; the list holds only the rounds there are.
class CompareWith extends StatelessWidget {
  /// The choice, for [model]'s round.
  const CompareWith({super.key, required this.model});

  /// The rounds, the choice, and whether each is approved.
  final CanvasModel model;

  @override
  Widget build(BuildContext context) {
    final earlier = model.earlier;
    final review = model.review;
    if (earlier.isEmpty || review is! ReviewRead) return const SizedBox.shrink();
    final small = Theme.of(context).textTheme.bodySmall;
    String said(int n) =>
        review.approvals.approved(n) ? 'Round $n, approved' : 'Round $n, not approved';
    return Row(
      children: [
        Text('Compare with ', style: small),
        Flexible(
          child: DropdownButton<int?>(
            key: const ValueKey('compare with'),
            value: model.comparedWith,
            isExpanded: true,
            isDense: true,
            style: small,
            items: [
              DropdownMenuItem(
                key: const ValueKey('compare with base'),
                value: null,
                child: Text('its base', style: small, overflow: TextOverflow.ellipsis),
              ),
              for (final n in earlier)
                DropdownMenuItem(
                  key: ValueKey('compare with $n'),
                  value: n,
                  child: Text(said(n), style: small, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (n) => model.compareWith(n),
          ),
        ),
      ],
    );
  }
}

/// How a feature's links are shown.
abstract final class FeatureLink {
  /// [link] as a web address to open, or null when it is not one: an `http` or `https`
  /// address with a host. Rejected: opening whatever parses as a URI, as a pusher's `#12` and
  /// a `javascript:` address both do.
  static Uri? web(String link) => switch (Uri.tryParse(link)) {
    final u? when (u.scheme == 'http' || u.scheme == 'https') && u.host.isNotEmpty => u,
    _ => null,
  };

  /// A pull request as it is shown: `PR #12` for an address that ends in its number, as
  /// GitHub's and GitLab's do, `PR` for any other address (it is in the tooltip), and what was
  /// given otherwise.
  static String prSaid(String pr) => switch (web(pr)) {
    null => 'PR $pr',
    final u => switch (u.pathSegments.where((s) => s.isNotEmpty).lastOrNull) {
      final last? when int.tryParse(last) != null => 'PR #$last',
      _ => 'PR',
    },
  };
}

/// The round shown and how many comments it lists: those that do not read counted apart, so
/// the count of comments is never read as all of them. The feature is under it ([RoundHead]).
String roundSummary(Shown shown) {
  String n(int count, String one, String many) => '$count ${count == 1 ? one : many}';
  return [
    'Round ${shown.n}',
    n(shown.round.frames.length, 'frame', 'frames'),
    n(shown.marks.length, 'comment', 'comments'),
    if (shown.damaged.isNotEmpty) n(shown.damaged.length, 'that does not read', 'that do not read'),
  ].join(' · ');
}

/// The comments of the filter in force, newest first, under the filters and their counts.
///
/// It opens on For you when an answer waits on the reviewer (the bet's "what's for me"
/// landing), each a tap from its answer and its widget then and now ([CanvasView.filterFor]).
/// Comments that do not read are shown above every filter: no filter can tell whether they
/// belong in it, and one that left them out would make an unknown look like nothing.
class CommentList extends StatelessWidget {
  /// The list of [shown]'s comments.
  const CommentList({
    super.key,
    required this.model,
    required this.view,
    required this.shown,
    required this.onShow,
  });

  /// Opens a thread.
  final CanvasModel model;

  /// The filter chosen.
  final CanvasView view;

  /// The round shown.
  final Shown shown;

  /// Moves the board to a frame.
  final void Function(FrameKey frame) onShow;

  /// The comments [filter] lists, newest first; For you's oldest answer first, as [model]'s
  /// queue is, so the one waiting longest is checked first.
  List<PlacedMark> _of(CommentFilter filter) => switch (filter) {
    CommentFilter.forYou => model.queue,
    CommentFilter.open => _newest((m) => !m.mark.status.isFinal),
    CommentFilter.resolved => _newest((m) => m.mark.status.isFinal),
    CommentFilter.all => _newest((_) => true),
  };

  List<PlacedMark> _newest(bool Function(PlacedMark) test) =>
      [...shown.marks.where(test)]..sort((a, b) => b.mark.at.compareTo(a.mark.at));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final filter = view.filterFor(somethingForYou: model.queue.isNotEmpty);
    final listed = _of(filter);
    final damaged = shown.damaged;
    return ListView(
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final f in CommentFilter.values)
                ChoiceChip(
                  key: ValueKey('filter ${f.name}'),
                  label: Text('${f.label} ${_of(f).length}'),
                  selected: f == filter,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => view.filter = f,
                ),
            ],
          ),
        ),
        SwitchListTile(
          key: const ValueKey('show resolved'),
          dense: true,
          title: const Text('Show resolved pins on the board'),
          value: view.showResolved,
          onChanged: (v) => view.showResolved = v,
        ),
        const Divider(height: 1),
        // A comment that does not read has no status, so no filter is its; it is said here so
        // its absence from the board is not read as no comment. Mending it is the server's
        // superuser's, so this only says why.
        if (damaged.isNotEmpty) ...[
          _Heading(
            '${damaged.length} ${damaged.length == 1 ? 'comment does' : 'comments do'} not read',
          ),
          for (final d in damaged)
            ListTile(
              key: ValueKey('damaged ${d.id}'),
              leading: Icon(Icons.error_outline, size: 18, color: theme.colorScheme.error),
              title: Text(d.id),
              subtitle: SelectableText(d.why),
            ),
          const Divider(height: 1),
        ],
        if (listed.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _empty(
                filter,
                reviewer: model.reviewer,
                none: shown.marks.isEmpty,
                unread: damaged.isNotEmpty,
              ),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        for (final m in listed)
          CommentCard(
            key: ValueKey(m.mark.id),
            mark: m,
            shown: shown,
            onTap: () {
              model.select(m.mark.id);
              onShow(m.carried.frame);
            },
          ),
      ],
    );
  }

  /// What an empty list says: never a blank, and how to fill it when it can be. Never "no
  /// comments" while some do not read: those are comments, of a status not known.
  static String _empty(
    CommentFilter filter, {
    required String reviewer,
    required bool none,
    required bool unread,
  }) {
    const how = 'Choose Comment (C) in the toolbar, then click anything in a frame.';
    return switch (filter) {
      CommentFilter.forYou when reviewer.isEmpty =>
        'Say who you are in the toolbar to see what waits on you.',
      CommentFilter.forYou =>
        'Nothing waits on you. When one of your comments is answered, it is listed here for '
            'you to check.',
      _ when none && unread =>
        'The only comments on this round do not read: they are listed above.',
      _ when none => 'No comments yet. $how',
      CommentFilter.open => 'No open comments. $how',
      CommentFilter.resolved => 'Nothing resolved yet.',
      CommentFilter.all => 'No comments yet. $how',
    };
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );
}

/// One comment in the list: who left it and on what, its status, what it says, and its answer
/// when it has one.
class CommentCard extends StatelessWidget {
  /// The card of [mark].
  const CommentCard({super.key, required this.mark, required this.shown, required this.onTap});

  /// The comment.
  final PlacedMark mark;

  /// The round shown, which names its frame and says whether it is drawn.
  final Shown shown;

  /// Opens its thread.
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final m = mark.mark;
    final quiet = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: theme.dividerColor)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Avatar(m.by),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      // One line, cut at its end: a long name gives way to its time, and the
                      // status is never pushed out (seen: a name and time overflowed 294 px).
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(text: m.by, style: theme.textTheme.labelLarge),
                              TextSpan(text: '  ${whenSaid(m.at)}', style: quiet),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      StatusChip(m.status),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${shown.board.nameOf(m.frame)} · ${WidgetChoice.describeAnchor(m.anchor)}',
                    style: quiet,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(m.note, maxLines: 3, overflow: TextOverflow.ellipsis),
                  if (m.status == MarkStatus.answered)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        answerLine(m),
                        style: quiet,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  if (shown.notDrawn(mark) case final why?)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('Not on the board: $why', style: quiet),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Who answered [mark], and how, the commit short.
  static String answerLine(Mark mark) {
    final a = mark.history.whereType<Answered>().last;
    final how = _answered(a.answer, commit: _short);
    return '${a.by}: $how${a.answer.note == null ? '' : ' · ${a.answer.note}'}';
  }

  /// A commit as `git log --oneline` names it. Seen in a browser: a whole one filled the
  /// list's two lines and cut the answer's note off. The thread names it whole, to be copied.
  static String _short(String commit) => commit.length > 7 ? commit.substring(0, 7) : commit;
}

/// How an answer reads in a line: the same words in the list and in the thread, the commit
/// as [commit] gives it (whole, unless given).
String _answered(Answer answer, {String Function(String) commit = _whole}) => switch (answer) {
  // Answer.fixed requires the commit; one without is said, never named "null".
  Answer(kind: AnswerKind.fixed, commit: final c?) => 'fixed in ${commit(c)}',
  Answer(kind: AnswerKind.fixed) => 'fixed, naming no commit',
  Answer(kind: AnswerKind.wontFix) => "won't fix",
  Answer(kind: AnswerKind.question) => 'a question',
};

String _whole(String commit) => commit;

/// When something was said, to the minute, in the reviewer's own time.
String whenSaid(DateTime at) {
  final l = at.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
}

/// What changed in the round shown since the reviewer last opened one: the frames new,
/// changed, gone and not compared, each a tap from the board, and how many are the same.
///
/// The same frames are counted, not listed: they are what the reviewer need not look at again,
/// and the count says how many were looked at. A frame not compared is listed with why, never
/// counted as the same (DESIGN: an unknown is never nothing).
class SinceSection extends StatelessWidget {
  /// The section of [model]'s visit.
  const SinceSection({super.key, required this.model, required this.board, required this.onShow});

  /// Whose visit.
  final CanvasModel model;

  /// The round's board, which names its frames.
  final Board board;

  /// Moves the board to a frame.
  final void Function(FrameKey frame) onShow;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget line(String s) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: Text(s, style: text.bodySmall),
    );
    const heading = _Heading.new;
    return Column(
      key: const ValueKey('since'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: switch (model.since) {
        SinceUnasked() => [
          heading('Since your last visit'),
          line(
            model.signedIn == null
                ? 'Say who you are in the toolbar, and press Enter, to see what changed since '
                      'you last looked.'
                : 'Not asked yet.',
          ),
        ],
        SinceAsking() => [heading('Since your last visit'), line('Asking the galley…')],
        FirstVisit() => [
          heading('Since your last visit'),
          line('Your first visit: every frame is new to you.'),
        ],
        SinceUnknown(:final why) => [
          heading('Since your last visit'),
          line('Not known: $why. No frame is shown as changed or the same.'),
        ],
        ChangesSince(:final n, :final changes) => [
          heading('Since your last visit, round $n'),
          line(sinceCounts(changes)),
          for (final c in changes)
            if (c is! FrameSame)
              ListTile(
                key: ValueKey('since ${c.key}'),
                dense: true,
                leading: Icon(_icon(c), size: 18),
                title: Text(board.nameOf(c.key)),
                subtitle: Text(switch (c) {
                  FrameAdded() => 'new',
                  // Said, so a reviewer does not look for a difference the frame cannot show.
                  FrameChanged(:final how?) => 'changed where no pixel shows: $how',
                  FrameChanged() => 'changed',
                  FrameGone() => 'gone: not in this round',
                  FrameUncompared(:final why) => 'not compared: $why',
                  FrameSame() => 'the same',
                }),
                onTap: c is FrameGone ? null : () => onShow(c.key),
              ),
        ],
      },
    );
  }

  static IconData _icon(FrameChange c) => switch (c) {
    FrameAdded() => Icons.fiber_new_outlined,
    FrameChanged() => Icons.change_circle_outlined,
    FrameGone() => Icons.remove_circle_outline,
    FrameUncompared() => Icons.help_outline,
    FrameSame() => Icons.check,
  };
}

/// One comment's thread: what was said, by whom and when, and what the reviewer can do next.
class Thread extends StatefulWidget {
  /// The thread of [mark].
  const Thread({
    super.key,
    required this.model,
    required this.shown,
    required this.mark,
    required this.onShow,
    this.showLabel = 'Show on board',
    this.onPreview,
    this.view,
  });

  /// Records an event.
  final CanvasModel model;

  /// The round shown.
  final Shown shown;

  /// The comment.
  final PlacedMark mark;

  /// Moves the board, or the preview, to a frame.
  final void Function(FrameKey frame) onShow;

  /// What the button calling [onShow] says.
  final String showLabel;

  /// Opens a frame in the preview (DESIGN D21); no button for it when null.
  final void Function(FrameKey frame)? onPreview;

  /// The board's view, where a comment is pinned again (DESIGN D24); null where there is no
  /// board to pin it on, as in the preview, and no Pin again button.
  final CanvasView? view;

  @override
  State<Thread> createState() => _ThreadState();
}

class _ThreadState extends State<Thread> {
  final _note = TextEditingController();
  String? _error;
  bool _sending = false;

  /// Whether the reviewer chose Withdraw where there is no reply field, and is giving why.
  bool _withdrawing = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Mark get _mark => widget.mark.mark;

  Future<void> _do(Review review) async {
    setState(() {
      _sending = true;
      _error = null;
    });
    final model = widget.model;
    String? error;
    try {
      error = await model.record(_mark, switch (review) {
        Review.verify => model.verified(),
        Review.reopen => model.reopened(_note.text),
        Review.withdraw => model.withdrawn(_note.text),
      });
    } on ArgumentError catch (e) {
      // A reopen or withdrawal with no note, refused by the core as it is built.
      error = '${e.message}';
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      _error = error;
      if (error == null) {
        _note.clear();
        _withdrawing = false;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final mark = _mark;
    final model = widget.model;
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final offered = [
      for (final r in Review.values)
        if (model.offers(mark, r)) r,
    ];
    // A field is shown where a reply is the next thing to do: under an answer, which may be
    // reopened. Withdrawing one's own comment is a step further: its why is asked for when it is
    // chosen, as Figma keeps a comment's removal behind its menu. Observed: an open comment of
    // one's own showed an empty "Reply" field, labelled "Needed to withdraw", under every post.
    final reopens = offered.contains(Review.reopen);
    final withdraws = offered.contains(Review.withdraw);
    final field = reopens || (withdraws && _withdrawing);
    return ListView(
      padding: const EdgeInsets.fromLTRB(8, 8, 16, 16),
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'All comments',
              onPressed: () {
                widget.view?.stopPinning();
                model.select(null);
              },
              icon: const Icon(Icons.arrow_back),
            ),
            StatusChip(mark.status),
            const SizedBox(width: 8),
            // The button gives way, its label cut, before the row overflows the panel.
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => widget.onShow(widget.mark.carried.frame),
                  icon: const Icon(Icons.center_focus_strong_outlined, size: 18),
                  label: Text(widget.showLabel, overflow: TextOverflow.ellipsis),
                ),
              ),
            ),
            if (widget.onPreview case final preview?)
              IconButton(
                key: const ValueKey('thread preview'),
                tooltip: 'Preview: click through the app from here',
                onPressed: () => preview(widget.mark.carried.frame),
                icon: const Icon(Icons.play_circle_outline),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 0, 8),
          child: Text(
            '${widget.shown.board.nameOf(widget.mark.carried.frame)} · '
            'on ${WidgetChoice.describeAnchor(mark.anchor)}',
            style: text.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
        if (widget.shown.notDrawn(widget.mark) case final why?)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 0, 8),
            child: Text('Not on the board: $why', style: text.bodySmall),
          ),
        if (mark.status == MarkStatus.answered)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 0, 8),
            child: Compare(model: model, shown: widget.shown, mark: widget.mark),
          ),
        _Entry(who: mark.by, at: mark.at, what: 'commented', note: mark.note),
        for (final e in mark.history) _Entry.of(e),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.only(left: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (field)
                TextField(
                  controller: _note,
                  autofocus: !reopens,
                  minLines: 1,
                  maxLines: 4,
                  decoration: InputDecoration(
                    labelText: reopens ? 'Reply' : 'Why withdraw it?',
                    helperText: switch ((reopens, withdraws)) {
                      (true, true) => 'To reopen, say what is still wrong; to withdraw, why',
                      (true, false) => 'To reopen, say what is still wrong',
                      _ => null,
                    },
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final r in offered)
                    switch (r) {
                      // Figma's and Webflow's word for "this is done" (DESIGN D20). It records
                      // `Verified`: the reviewer says the answer is what they asked for.
                      Review.verify => FilledButton(
                        onPressed: _sending ? null : () => _do(r),
                        child: const Text('Resolve'),
                      ),
                      Review.reopen => OutlinedButton(
                        onPressed: _sending ? null : () => _do(r),
                        child: const Text('Reopen'),
                      ),
                      Review.withdraw => TextButton(
                        onPressed: _sending
                            ? null
                            : field
                            ? () => _do(r)
                            : () => setState(() => _withdrawing = true),
                        child: const Text('Withdraw'),
                      ),
                    },
                  if (_withdrawing && !reopens)
                    TextButton(
                      onPressed: () => setState(() {
                        _withdrawing = false;
                        _note.clear();
                        _error = null;
                      }),
                      child: const Text('Keep it'),
                    ),
                ],
              ),
              if (offered.isEmpty) Text(_nothingToDo(mark, model.reviewer), style: text.bodySmall),
              if (widget.view case final view? when model.offersPin(widget.mark))
                _PinAgain(view: view, id: mark.id, n: widget.shown.n),
              if (_error case final e?)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(e, style: TextStyle(color: theme.colorScheme.error)),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// Why no button is offered, so an empty row is never left to be guessed at.
  static String _nothingToDo(Mark mark, String reviewer) => switch (mark.status) {
    _ when reviewer.isEmpty => 'Say who you are in the toolbar to act on this comment.',
    MarkStatus.open || MarkStatus.reopened =>
      "Waiting on an answer from the app's developer (`galley answer ${mark.id}`).",
    MarkStatus.verified || MarkStatus.withdrawn => 'Closed: ${statusLabel(mark.status)}.',
    MarkStatus.answered => 'Nothing to do here: the person who left it checks the answer.',
  };
}

/// One line of a thread: who, when, what they did, and what they said.
class _Entry extends StatelessWidget {
  const _Entry({required this.who, required this.at, required this.what, this.note});

  factory _Entry.of(MarkEvent e) => switch (e) {
    Answered(:final answer) => _Entry(
      who: e.by,
      at: e.at,
      what: 'answered: ${_answered(answer)}',
      note: answer.note,
    ),
    Verified() => _Entry(who: e.by, at: e.at, what: 'resolved it'),
    Reopened(:final note) => _Entry(who: e.by, at: e.at, what: 'reopened it', note: note),
    Withdrawn(:final note) => _Entry(who: e.by, at: e.at, what: 'withdrew it', note: note),
    Repinned(:final round) => _Entry(who: e.by, at: e.at, what: 'pinned it again in round $round'),
  };

  final String who;
  final DateTime at;
  final String what;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = theme.textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 0, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Avatar(who),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('$who $what', style: text.labelLarge),
                Text(
                  whenSaid(at),
                  style: text.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                if (note case final n?)
                  Padding(padding: const EdgeInsets.only(top: 4), child: Text(n)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A comment's Pin again (DESIGN D24): the button, or, while it is being pinned, what to do
/// next and how to stop.
class _PinAgain extends StatelessWidget {
  const _PinAgain({required this.view, required this.id, required this.n});

  final CanvasView view;

  /// The comment.
  final String id;

  /// The round shown, the one it is pinned in.
  final int n;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: view.pinning == id
          ? Row(
              children: [
                Expanded(
                  child: Text(
                    'Click what this comment is about, on a frame of round $n.',
                    key: const ValueKey('pinning'),
                    style: text.bodySmall,
                  ),
                ),
                TextButton(onPressed: view.stopPinning, child: const Text('Stop')),
              ],
            )
          : Align(
              alignment: Alignment.centerLeft,
              child: Tooltip(
                message: 'It is not on the board: pin it on what it is about in round $n',
                child: OutlinedButton.icon(
                  onPressed: () => view.startPinning(id),
                  icon: const Icon(Icons.push_pin_outlined, size: 18),
                  label: const Text('Pin again'),
                ),
              ),
            ),
    );
  }
}
