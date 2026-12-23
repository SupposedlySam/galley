# Galley design decisions

Each decision gives what was chosen, why, and what was rejected. A decision that is replaced
stays here, marked *Retracted*, next to the decision that replaced it. The facts these
decisions rest on are cited in [BOUNDARY.md](BOUNDARY.md). What exists today is in the
[README](../README.md).

## Principles

The decisions below follow from these. Code comments cite them by name.

- **An unknown is never nothing.** A frame that failed is an error card, not a missing frame.
  An anchor that was not found is Lost, not Exact. A landing Galley could not read is a
  finding, never a match. Empty, null and "could not read" must never be storable as "nothing
  is wrong".
- **Nothing is erased.** Rounds stack. A mark's history is an append-only log, and a frame
  that left the app is retired with its history kept.
- **No real backends in a frame.** Frames run on the app's fakes only.
- **The app writes one host file.** Galley never imports an app, and asks nothing of it beyond
  `GalleyHost` (D2′).
- **Assert on the population, not only the absence,** and mutate the code to prove a test is
  load-bearing. "No errors" is also what a broken producer returns.

## D1 · Packages split by what they may depend on (2026-11-25)

```
packages/
  galley_core/     pure Dart. Models, frame keys, anchors, re-anchoring, the .galley format.
                   Depends on nothing but the Dart SDK.
  galley/          Flutter, test-time. GalleyHost + FrameSource contracts, built-in axes,
                   the packer. Depends on galley_core and flutter_test.
  galley_cli/      `galley pack | mark | pull | answer | verify | reopen | withdraw | serve` on a local galley
                   (D12); `login | link | push | invite | members | revoke | host` with a
                   server (D15). Depends on galley_core and galley_server, never on Flutter.
  galley_server/   the server's schema and hooks, the validator, and the client the CLI and
                   canvas share (D15). Depends on galley_core, never on Flutter.
  galley_web/      the reviewer canvas (Flutter web, D14). Depends on galley_core.
```

- **Why:** carry-forward is the product, and it is pure logic over two trees. In
  `galley_core` it is tested in milliseconds with no Flutter binding, and the server, CLI and
  viewer all share one definition of a frame key and an anchor. If each layer had its own copy,
  they would drift. The first drift would show up as a mark landing on the wrong widget, which
  is the defect reviewers would trust the product least after.
- **Rejected:** one Flutter package. The CLI and server would then pull in Flutter to read a
  manifest.

## D2′ · The app's only code is one host file (2026-11-25, replaces D2)

Agreed with the first adopting app. The lens: protect the app's DX, keep Galley's lines out of
the app, and let Galley do the hard engineering.

```dart
abstract class GalleyHost {
  List<GalleyScenario> get scenarios;          // name + screens (List<Uri>)
  List<String> get variants => const [];
  GalleyAxes get axes => GalleyAxes();
  List<String> get sourceRoots => const ['lib'];
  Future<Widget> mount(GalleyFrame frame);     // scenario, uri, variant
  Future<void> arrive(WidgetTester t, GalleyFrame frame) async {}
}
```

- **Galley derives the frames** as scenarios × screens × axes, and its pairwise planner picks the
  combinations. The app keeps no screen catalog, because one grows with every screen added.
- **`arrive` is the exception, not the rule.** It is only for screens no URI reaches, such as
  a timer that holds in-memory state. It takes the frame because getting there is scripted from the
  scenario's state.
- **`mount` is called once per render**, so twice per frame (D4). It must build fresh fakes each
  time. If a fake is shared, the second render sees the first one's changes and the frame becomes
  a determinism error.
- **`mount` runs on the real clock**, in `tester.runAsync`, with 30 s of real time. A
  testWidgets body runs on a fake clock that only a pump moves, and nothing pumps while Galley
  awaits the mount. A mount that awaits real I/O therefore never finished, and the run stalled
  with no output (observed in the first adopting app, 0.1.1). Rejected: handing `mount` the
  tester, which would make every host learn the trap. `arrive` stays on the fake clock, because
  its taps and pumps need it.
- **What landed is read from the Router**, not asked of the host: the outermost `Router` with a
  parser, its delegate's `currentConfiguration` restored to a uri (BOUNDARY § Landing). An app
  with no Router gets a `landing-unknown` finding, never an assumed match.
- **Determinism belongs to Galley**, and so does saying where it broke:
  - *Not built yet:* the clock is pinned. testWidgets builds `FakeAsync()` with no initialTime (flutter_test
    `binding.dart:2591`), and FakeAsync seeds `package:clock` from the wall clock
    (`fake_async-1.3.3/lib/fake_async.dart:106`). So `clock.now()` differs from run to run.
    Galley zones in a fixed epoch that advances with fake time. `DateTime.now()` is out of its
    reach, which is the audit's job.
    - An app's own time seam wins, and Galley never moves it. An app whose test harness pins
      its own clock sees no change from the zone. A frame that needs another moment says so in
      its scenario.
  - Network images: flutter_test already answers every request with an empty 400
    (`_binding_io.dart:79`). Galley replaces that with a placeholder and records each URL on the
    frame.
  - Fonts come from the app's FontManifest. A family that is requested but not loaded is a
    finding.
  - A frame that never settles is captured with tickers off and marked frozen, never passed as
    clean.
  - When the two renders differ, the element trees are diffed. If the trees match but the pixels
    don't, the deepest widget inside the pixel diff's bounding box is named, with its source
    location.
  - *Not built yet:* `dart run galley:audit` reports `DateTime.now()`, `Random()` and wall-clock Timers in lib/.
    It is report-only unless `--strict`.
    - There are no inline suppressions (`// galley:allow`), because they would scatter Galley
      lines through the app.
    - A read inside a class that implements a one-method time seam is reported as the seam,
      not as a leak. That is the system `Clock`'s job.
    - Enforcement belongs to the app, in its own source rules.
- **The error headline is about the frame:** scenario, uri, axes, expected, landed and culprit.
  The stack goes in the details.
- **Rejected:** the app keeping a per-screen catalog (D2 below), and `GalleyScenario.apply`
  alongside `mount`, because that would put state setup in two places.

## D2 · The app's only code is a host and a catalog (2026-11-25) — *Retracted by D2′*

The app implements two interfaces, and Galley depends on nothing else of the app's (dependency
inversion):

- `FrameSource`: yields `FrameSpec`s. Each spec is a screen id, the flow it belongs to, the
  app's own state axes (scenario, variant), and the built-in axes that apply.
- `GalleyHost.arrive(GalleyTester, FrameSpec)`: puts the app into that frame. It mounts on fakes,
  applies the scenario, and then reaches the screen by **route or by scripted steps**. Some
  screens hold in-memory state that no URL can carry.

Galley applies the built-in axes itself, through Flutter's test hooks (BOUNDARY § Flutter test
hooks): device size and pixel ratio, text scale, brightness, platform and locale. It resets them
after every frame, because `flutter test` does not.

- **Rejected:** `Scenario.screens` as the only source of frames. A route alone cannot reach
  every screen. A scenario still names its screens; the host's
  catalog turns each one into an arrival.
- **Rejected for v1:** `RouteSource` and `PreviewSource`. Many apps have no route table (a
  router that parses with a switch has nothing to enumerate). Previews are found by the analyzer, not at runtime
  (BOUNDARY § Flutter previews). Both are later bets.

## D3 · The packer runs inside the app's own `flutter test` (2026-11-25)

`galley pack` runs `flutter test <the app's galley entry> --dart-define=GALLEY_OUT=<dir>`.
That puts the packer in the app's own test process, with the app's fonts, fakes and
`test/support` code, and with creation tracking on by default (BOUNDARY § Creation locations).

- **Why:** the fakes and harness that make a screen render headless already live in the
  app's tests. Moving them out into a package is a cost every adopting app would pay again.
- **Rejected:** a separate entrypoint on `flutter-tester`. That needs args smuggled through the environment and has no `WidgetTester`.

## D4 · A frame is captured as pixels plus a tree, and must render the same twice (2026-11-25)

For each frame the packer captures:
- the PNG of the root layer;
- every element that owns a `RenderBox`: its runtime type, key, global rect, creation location
  (file:line:column, via `dart:developer`'s `CreationLocation.of`), and the semantics label of
  the node it contributes to;
- every `FlutterError` raised while the frame mounted and settled, including overflows,
  collected through a scoped `FlutterError.onError`. `takeException` returns only the first.

It then **renders the frame again from scratch and compares**: pixels first, then the
recorded trees field by field. A frame that differs, threw,
or never settled becomes an error card that names the cause. It is never dropped. An empty
round must never read as "nothing to review".

- **Why twice:** a single clock read or unsettled animation would otherwise make the frame
  "changed" in every later round, and Compare would become noise.

## D5 · The frame key is the axis values, not the pixels (2026-11-25)

A frame key is the canonical, sorted `axis=value` list: screen, scenario, variant, device,
platform, brightness, text scale, locale. It carries no hash, so the same frame in round 5 is
"the same frame" as in round 4 even when its pixels changed. Content hashes identify an
image, and a frame key identifies a place in the review.

## D6 · A mark is anchored by layered evidence, and re-anchoring reports its confidence (2026-11-25)

A mark stores:
- the frame key;
- the anchor widget's key, semantics label, creation location and index path, and its rect;
- the pin's offset inside that widget, relative to the widget's size;
- a crop of the snapshot.

Carry-forward looks up the anchor in the new frame's tree in a fixed order: key, then semantics
label, then creation location, then index path. Each step falls back to the next only when the
previous one is absent or ambiguous. The result is **Exact** (found, rect similar), **Moved**
(found, rect elsewhere) or **Lost** (not found: the mark keeps its old crop as a ghost). A
frame missing from the new round is **retired**, with its history kept. Nothing is ever deleted.

*As built (`galley_core/lib/src/reanchor.dart`, 2026-11-25):*
- **Matchers narrow; they do not race.** Each matcher filters the candidates the earlier ones
  left. One left decides it. Several left carry on. None left means this evidence no longer
  holds, so it is skipped. A shared label plus a call site picks out one of three buttons,
  where "first matcher with a unique hit" would fall through to the index path.
  - The order is key, semantics label, exact location, then file + type, then index path +
    type.
  - File + type was added because a single line inserted above a widget breaks an exact
    location.
- **A location is a file inside the app's package** (`lib/screens/home.dart:40:12`), since
  0.3.9. Before, it was the absolute `file://` URI the compiler records, so every round put the
  owner's home directory in front of whoever read it (ROADMAP step 6), and a round rendered in
  another checkout of the app could never match a mark by location. The recorder makes it
  relative to the package `flutter test` runs in. A mark raised on an older round keeps its
  absolute anchor, since a mark is never changed, and the location matchers take an absolute
  file as the same as a relative one when its path ends in `/` and the relative path
  (`SourceLocation.sameFile`). Rejected: making it relative only when a round is pushed. The
  local galley and the server would then record one widget two ways.
- **Ambiguous is Lost, with its candidates.** If the evidence runs out with several nodes
  left, the result is Lost and lists them. It never picks the first.
- **Index path needs the type too.** Rejected: a path alone. Some node sits at almost any path,
  so a deleted widget would be reported as found.
- **Exact means IoU ≥ 0.9.** That is about 5 px of drift on a 100 px wide box. Rejected: 1.0,
  which calls every sub-pixel re-layout Moved and trains reviewers to ignore the flag.
- **A mark's status is a fold over an append-only event log** (answered, verified, reopened,
  withdrawn). An illegal sequence is refused when it is written and again when it is read.
- **A mark is taken back by a withdrawal, never by deleting it** (0.3.7). Only whoever raised
  it may withdraw it, with a note saying why (a duplicate, a test), from any status but
  verified. A withdrawn mark is final, keeps its history, and is carried into every round like
  any other. Rejected: letting anyone withdraw, which would let an answerer close a mark
  without the reviewer's say; an owner who disagrees answers `wont-fix`. Observed: with no way
  to take a mark back, the first adopting app deleted a test mark's file by hand, and the
  galley stopped holding together (D12).

*Carry-forward as built (`galley_core/lib/src/round.dart`, 2026-11-26):*
- **Every mark gets one placement per round**, verified marks included:
  - **Raised:** new in this round.
  - **Reanchored:** looked up, and the result is Exact, Moved or Lost.
  - **Unplaced:** cannot be judged.
  - **Retired:** the frame is not in the round.
- **An error frame, or one with no tree, is Unplaced, never Lost.** Lost is a claim about the
  app. A frame that landed on the login screen would make every mark on it Lost for a reason
  that is not theirs. A frozen frame is placed, because its picture and tree are real.
- **The next round looks for the widget as it was last found**, not as raised. The mark keeps
  its anchor as raised. Moved then means "moved since the last round", and clears once the
  widget stays put.
  - **Rejected:** always looking from the raised anchor. A widget that moved once would be
    Moved in every later round, and its call site would go stale with every edit above it.
  - A mark that is not found keeps the anchor it was last found at, so a frame that comes back
    finds it again.
- **Pure.** The caller reads the records and trees (`RoundFrame`), so the CLI, the server and
  the tests carry marks the same way. `RoundManifest` is the `index.json` the packer writes and
  everything else reads.
- *Mutation, 2026-11-26:* 12 of 12 mutants are killed. One survived the first suite: keeping
  the raised anchor for a mark that was not placed. A test was added for it.

*What a click finds (since 0.5.14):*
- **A widget is where the reader can see it.** The recorder keeps, beside each widget's box,
  the part of it its ancestors' clips leave (`WidgetNode.visible`, from each render object's
  `describeApproximatePaintClip`), and a click or a region looks for widgets in that part
  (`FrameTree.allAt`, `deepestContaining`). Observed on the first adopting app: a bar pinned
  below a scroll view, with the view's content running on under the bar, clipped by the view.
  The content was deeper than the bar, so a click on the bar's button anchored the comment to
  a card the reader could not see.
- **The box stays the anchor's.** A pin is an offset in the whole box, and re-anchoring
  compares boxes: the visible part changes as content scrolls under a bar, and the widget has
  not moved.
- **What overflows unclipped stays where it is drawn.** A `Stack` with `Clip.none` describes
  no clip, so a badge poking out of its card is still found there.
- **Rejected:** taking an ancestor's box as its clip. Most boxes do not clip, and their
  overflow is drawn and seen.
- **Not done:** a tree recorded before 0.5.14 has no visible part, and is looked in by boxes
  as before. A clip that is not a rectangle (a rounded or a path clip) is taken as its
  bounding rectangle.

## D7 · Server: measured against these constraints, then decided (2026-11-25, decided 2026-11-26)

Reviewers are outside the app's team, so the server needs:
- sign-in that needs no password, such as an emailed code;
- read rules applied to every read, live streams included, scoped to the galleys a reviewer
  was invited to;
- invites and accepting them;
- image storage behind the same rules;
- presence, later, for multiplayer.

Each candidate backend is measured against this list with a spike before the server is
written, and the gaps it leaves get a decision here.

### Decided: PocketBase (2026-11-26) — *Replaced by D19*

Kept as measured. D19 reopened it on the condition the last paragraph of this decision names.

Two candidates were run on loopback against the list, with a real round (155 frames: 27.5 MB of
PNGs, 16 MB of trees): PocketBase v0.40.6, and a Dart backend-as-a-service. No email reached a
real person; codes were caught by a hook or an SMTP sink.

| Constraint | PocketBase | The Dart candidate |
|---|---|---|
| Emailed-code sign-in | Built in. Password login and open sign-up off. An unknown email gets the same 200, so emails can't be enumerated. | Built in. 3 wrong guesses spend the code. |
| A non-member reads nothing, streams included | Pass. Rules are evaluated per event, so a removed member gets nothing more on a stream that is still open. | Pass, but membership rides in the token's claims: a removed member keeps reading until the token refreshes. |
| Invites | Not built in: an invites collection, a create rule and 3 hooks. Self-invite, escalation, reuse and accepting for someone else were refused. | Not built in: a table and a cron job, about 15 s from accept to access. |
| Images behind membership | Pass. A file is fetched with a short-lived file token (180 s), checked again at fetch. | Pass for one round only: an image's rule sees no galley, so access needs a claims list of image ids, 3.4 KB for 155 frames, which outgrows a header within a few rounds. |
| Upload of the round | 0.3 s, 0.1 s with 4 workers. | 6 s, 2 s with 4 workers, after raising a 100-per-minute create limit that refused 55 of 155 rows. An oversize image is a bare 500. |
| Presence | None built in. | None found. |

**PocketBase, because its rules hold where the round is largest.** Images are most of a round,
and the Dart candidate cannot scope an image to a galley without a list that grows with every
round. Its revocation also waits for a token refresh, where PocketBase's stops the next event.

What this leaves:
- **The code lockout.** 5 wrong guesses lock the account for minutes (429, even for a new
  code), so anyone who knows a reviewer's email can lock them out. Accepted for a handful of
  invited reviewers; an app-level throttle per requester closes it if it is ever abused.
- **Carry-forward runs in `galley push`, not on the server.** PocketBase's hooks are JS or Go,
  so galley_core cannot run inside it. The CLI places every mark (D6) and writes the
  placements; the server's rules only say who may write them (the galley's owner).
- **Invites are code we own**: the collection, its rule and the 3 hooks, tested to the same
  bar as the rest.
- **Pre-1.0**, so its upgrades are pinned and read before they are taken.
- **A stack unlike the owner's other services.** The Dart candidate is what they already run,
  and PocketBase is one more thing to know, operate and keep current. Weighed after the
  decision (2026-11-27), when the owner asked, and it does not change it: the image-scoping gap
  is a limit of the Dart candidate's rule language (a read rule has no subquery), not a missing
  feature to wait for. It would be reopened by a release whose read rules can check a
  membership row, which would also lift the revocation gap.

**What hosting needs:** one small machine with a persistent volume (one Go binary and SQLite),
HTTPS, and outgoing email for the codes. Built-in backups write a zip on a schedule, optionally
to S3. Who pays for it, and where it runs, is the owner's decision (ROADMAP step 8).

Rejected: deciding on features alone. Both candidates' gaps only showed when they were run,
the image-scoping limit only with a real round's file count.

## D8 · Released by git tag until pub.dev (2026-11-25)

The packages follow semantic versioning, and each release is a tag `v<version>` on the
GitHub repo. Before pub.dev, an app pins a tag:

```yaml
dev_dependencies:
  galley:
    git: {url: https://github.com/SupposedlySam/galley, path: packages/galley, ref: v0.3.6}
```

- **Why not a path dependency:** CI and fresh clones have no sibling checkout, so `pub get`
  fails for the whole app. A dev tool must not be able to break an app's release build.
- **One version for both packages** while they move together.
- **`galley` depends on `galley_core` by path** while apps pin a git tag: a git dependency
  resolves a relative path inside its own repo. A version constraint would send pub to pub.dev
  for a `galley_core` that is not there. The commit that publishes to pub.dev replaces the path
  with `^<version>` and removes `galley`'s `publish_to: none`, because pub.dev refuses path
  dependencies. Until then `publish_to: none` also stops an accidental publish.
- **Before 1.0, a minor bump means a breaking change, and only that.** Every other release is a
  patch, new features included (Dart's convention for 0.x). A change is breaking if an app's
  host stops compiling, or if a round that passed now fails. A new finding kind, or a finding
  moving to another kind, is not breaking: a finding never fails a round.
- *Corrected:* 0.2.0 (the `broken-word` finding) and 0.3.0 (`broken-word-unseen`) were minor
  bumps for changes that broke nothing, and by the rule above they should have been patches.
  The tags stay, because an app pins them; numbering continues from 0.3.0.

## D9 · A round is the essential set plus pairwise cover, with the subject as a factor (2026-11-25)

A **subject** is a frame before the axes are applied: its scenario, screen and variant. The
`FramePlanner` (`galley_core/lib/src/plan.dart`) plans a round in two steps:
- It takes every subject on every axis's reference value (the first value declared).
- It adds frames until every pair of values from two factors appears. The subject is one
  factor, and each axis is another.

- **Why the subject is a factor:** so that every screen is seen on every device and at every
  text scale. The default 2 devices × 2 text scales then costs 2n to 2n + 2 frames for n
  subjects, and 2n is the lower bound.
- **Rejected:** pairs among the axes only. That shows the small phone at 2.0× on one screen and
  counts the job done.
- **Rejected:** the full product. That is about 35,000 frames for a mid-sized app.
- **Deterministic greedy construction (AETG family).** Ties go to the lowest index, so they go
  to the reference value. The same input gives the same frames in the same order, so a round's
  frame list does not churn.
- *Mutation, 2026-11-25:* 11 of 13 mutants are killed.
  - Dropping either half of the seed pair survives, because greedy picks the seed's values
    anyway: they are its gain.
  - The seed is kept as the termination guarantee: every row covers at least one uncovered
    pair.

## D10 · What a render does for the app, and what it reports (2026-11-25)

`FrameRenderer` (`galley/lib/src/render.dart`) mounts, settles, arrives, settles, then reads
the landing, records the tree and captures pixels. Whatever it had to work around becomes a
**finding** on the frame, so the card says what is not real:

| Finding | When |
|---|---|
| `landing-unknown` | no `Router` with a parser, or it reports no configuration |
| `frozen` | still animating after 10 s of fake time; captured with tickers stopped |
| `missing-font` | text asks for a family that was not loaded |
| `default-font` | text names no family; a device would use its own font |
| `network-image` | a `NetworkImage` was drawn as a gray placeholder; the URLs are listed |
| `unpainted` | some pixels are not opaque; a device shows its window background there |
| `broken-word` | a line break falls between two letters: a word did not fit its line |
| `broken-word-unseen` | the same, in text laid out outside the picture (below the fold, under a clip) |

- **Errors are not findings.** A throw from mount, build or arrive, any `FlutterError`, a
  landing on another uri, or two renders that differ makes the frame an error. Each frame is
  its own test, and an error fails it with a headline: scenario, expected, landed, device,
  errors.
- **A mount that outruns its budget is an error**, not a stalled run: "mount did not finish
  within 30 s of real time".
- **Each render gets a new `KeyedSubtree(UniqueKey())`.** Without it the second render reuses
  the first one's State (its router, its controllers), shows the first one's end state, and the
  determinism check compares a frame with itself. Observed in Galley's own `arrive` test.
- **A word broken across lines is a finding, not an error.** The frame drew everything, and
  whether "PLAC" over "ED" is acceptable is the reviewer's call. It is read from the laid-out
  text's carets, so it judges what was laid out. A break after a soft hyphen is the author's and
  is not reported.
- **A broken word the picture does not show is its own kind**, `broken-word-unseen`. A lazy
  list lays out rows past its viewport, so the first adopting app's card said "cockt|ail" over
  a frame with no such word. Rejected: dropping it, because a break below the fold still ships,
  and "no broken words" would then mean "none on the first screen". Rejected: one kind with a
  label in the message, because a card could not tell them apart without parsing the message. Asked for by the first adopting app, whose 2.0× small-phone frames broke
  several labels and carried no finding.
- **Unpainted pixels are reported, not filled.** Rejected: compositing over black or white. A
  real device's window background depends on its theme, and a guessed color would hide that
  the app paints nothing there.
- **The record** (`galley_core/lib/src/record.dart`) is one JSON file per frame. Its status is
  `rendered`, `frozen` or `error`, and the constructor refuses an error with no errors or errors
  on a non-error. A landing is a uri or an unknown with a reason, never both and never neither.

## D11 · A round records where it came from (2026-11-26)

`round.json` holds the app's commit, whether its tree had changes not in that commit, the
Flutter version and the time (`galley_core/lib/src/provenance.dart`). An answer says "fixed in
this commit", and a round that names its commit is how a reviewer knows the fix is in the frame.

- **Each fact is Known or Unrecorded with a reason.** Rejected: an empty string or `null` for a
  commit that could not be read. That looks the same as a writer that forgot, and a dirty
  `false` would look like a clean tree.
- **Read before anything is written.** A round written inside the checkout to a directory git
  does not ignore would otherwise make its own tree look dirty.
- **Untracked files make the tree dirty; ignored ones do not.** A new file the app imports
  changes what renders. A build directory does not.
- **The Flutter version is read from `$FLUTTER_ROOT/bin/cache/flutter.version.json`**, which
  `flutter test` sets for the test process. Rejected: running `flutter --version`. It takes
  seconds, it can run a different Flutter from the one running the test, and it can update
  itself.
- **A round outside git still packs.** Its frames are worth reviewing, and the reviewer is told
  the commit is unknown.
- *Mutation, 2026-11-26:* 9 of 9 mutants of the reader and the packer's write are killed,
  against real git in temp checkouts. Not tested: git exiting 0 with something that is not a
  SHA, which real git cannot be made to do. The guard is there so that a round would say so
  rather than fail.

## D12 · A galley is a directory, and `galley_cli` keeps it (2026-11-26)

Until the server (D7), a galley is a directory, `.galley/` in the app's root by default
(`galley_cli/lib/src/galley_directory.dart`):

```
.galley/
  marks/<id>.json              one mark each, its history only ever appended to
  rounds/<n>/                  a round as the packer wrote it
  rounds/<n>/placements.json   where every mark is in that round
  visits.json                  each reviewer's last two rounds opened, by name (D17)
```

`galley pack` renders round n+1 by running the app's galley test with `GALLEY_OUT` set
(D3), reads it back through `StoredRound` in galley_core, and carries every mark into it from
the round that last placed it. `mark`, `pull`, `answer`, `verify`, `reopen` and `withdraw` work
on it.

- **One file per mark.** Two people answering two marks never write the same file. Rejected:
  one `marks.json`, where every answer rewrites every mark.
- **A mark is only ever appended to.** `saveMark` refuses a write that changes the note, the
  anchor or a past event. Rejected: trusting each command to append; a command that rebuilt a
  mark from its arguments would drop its history without a word.
- **Placements are per round.** The next round is carried from the round that last placed
  each mark, so a round that rendered and was never carried (a pack killed in between) is
  skipped, not read as "every mark is gone". `placements(n)` is null for such a round, never
  an empty list.
- **A round that did not finish is refused and kept.** No `index.json` means the galley test
  died. `pack` exits 1, says where the partial round is, and the next round is numbered past
  it rather than writing over it.
- **A round with error frames is a round.** `pack` exits 0 when the round was written, and
  says that the test exited non-zero: each error frame failed its test (D10), and its marks
  are Unplaced, not Lost.
- **Ids are random** (`m` + 12 hex digits). Rejected: a counter. Two people marking the same
  galley offline would both make `m3`.
- **`answer fixed` stores the full SHA, and checks it is a commit** in the app's repository.
  A short SHA unique today can be ambiguous next year, and a fix in a commit that does not
  exist cannot be verified.
- **`.galley/` must be ignored or committed.** Provenance is read before the round is written
  (D11), but the earlier rounds are already there: an untracked `.galley/` makes every round
  after the first look dirty. Ignoring it is the expected case; the server will hold the
  galley.
- **A galley that does not hold together is refused, naming the file** (0.3.7): a mark or
  placements file that does not read, a placement naming a mark with no file, a round record
  listed and missing. It is `Refused.damaged`, never a `FormatException`, which callers read
  as bad input: in 0.3.6 a mark file deleted by hand made every `POST /api/marks` a 400 that
  blamed the request. `galley serve` reads every mark and placement before it listens, so it
  says so at start. Records and trees are checked when read, not at start: they are large and
  the packer's own.
- **The reader is in galley_core** (`StoredRound` over a `RoundFiles` interface), so the
  server and the viewer read a round the same way the CLI does. A missing tree leaves its
  frame treeless (its marks Unplaced); a malformed one is refused, because a packer bug must
  not read as an app with no widgets.
- *Mutation, 2026-11-26:* 12 of 12 mutants of `StoredRound` and `Placements`, and 35 of 35 of
  the CLI and the galley directory, are killed. One test packs the galley package's toy round
  twice with the real `flutter test`. Not tested: a write killed between the temp file and
  its rename.

## D13 · `galley serve` is the canvas's backend on one machine (2026-11-26)

`galley serve` serves a local galley over HTTP on loopback
(`galley_cli/lib/src/galley_server.dart`). The canvas reads rounds and marks from it, and
raises marks and records events through it. Every write goes through `LocalGalley`, the same
service the commands use, so a mark raised in the browser is checked and stored exactly like
one raised with `galley mark`. Rejected: a second implementation of raise and record for the
server. The two would drift on what they refuse.

```
GET  /api/galley                rounds, latest_round
GET  /api/marks                 every mark as a work item; image is a URL under /api/rounds
GET  /api/rounds/<n>/<path>     a file of a finished round
POST /api/marks                 frame (key | axes), node and/or  -> 201 mark, status, node, round
                                at, note, by
POST /api/marks/<id>/events     a MarkEvent's JSON, without at   -> 200 mark, status
POST /api/visits                round, by                        -> 200 before (D17)
POST /api/tried                 a Tried's JSON                   -> 200 {}, kept once (D22)
GET  /api/tried                 tries, in the order first tried (D22)
POST /api/verdicts              round, verdict, by, note?        -> 201 the verdict, at (D34)
GET  /api/verdicts              verdicts, in the order given (D34)
GET  /<path>                    the built canvas, from --web
```

- **It is for one machine.** It binds loopback only, `127.0.0.1` and `::1` at one port, so a
  client that tries `::1` first and does not fall back still finds it. The outside reviewers are served by the
  server of D7, not by this one.
- **The Host must be loopback at its own port.** A page on another site can rebind its name
  to 127.0.0.1 and reach the socket (DNS rebinding), but it still sends its own name as the
  Host, and that is refused with 403.
- **A POST must be `application/json`.** A page on another origin cannot send that without a
  CORS preflight, and the server answers no preflight, so another site cannot write marks.
  Rejected: a token in the URL. It protects against the same two attacks, and it ends up in
  shell history and screenshots.
- **Who acts is whoever the request names (`by`)**, as it is for the commands. Anyone who can
  reach this socket can already write the galley's files.
- **An event's time is the server's.** A client's `at` is replaced. A history ordered by
  clocks the reviewers set is not an order. A fix's commit is resolved to its full SHA in the
  app's repository, as `answer fixed` does.
- **One rule keeps file reads inside a round or the canvas:** the resolved path, with `..`
  and symlinks resolved, must be under the resolved root. A round that did not finish (no
  `index.json`) serves nothing. Rejected: also refusing `..` and encoded separators one segment
  at a time. Mutation found no request that check refused and the root rule let through.
- **A refusal says what kind it is** (`Refused.invalid`, `missing`, `conflict`,
  `environment`, `damaged`). The server answers 422, 404 and 409 for the first three, and 500 for
  the last two. A malformed request is
  400, a wrong content type 415, a body over 1 MB 413, and a wrong method 405. 409 is kept for
  a mark whose status does not allow the event, so a client can tell "fix the input" from "the
  mark moved on". *Corrected in 0.3.6:* 0.3.5 answered every refusal 409, a blank note
  included. The first app to call it reported that. An oversized body is read to the end
  and dropped before the answer is sent. Answering early resets the connection, and the
  client sees a broken pipe instead of a 413.
- **A widget is given by its node, a point, or both** (0.3.7). A point alone pins the deepest
  widget there. Node and point together pin that widget at the point, which must be inside
  it (422 otherwise): the canvas lets a reviewer click a label and choose the card around
  it. Rejected: the point alone, which could only ever name the deepest widget.
- **A frame is taken as its key or as its axes.** A mark's JSON carries the key string, and a
  record's axes read as an object, so whichever a client read goes back as it is.
- **The port defaults to 7340**, so the canvas's address can be bookmarked. Rejected: a free
  port each run, which would print a new address every time.
- *Mutation, 2026-11-26:* 20 mutants of the server were run, and every one left in the code
  is killed. The two that survived were the per-segment checks, and they were removed (see
  above). In 0.3.6, 12 more for the refusal kinds, the IPv6 bind and the key form, all killed.
  In 0.3.7, 5 for a node with a point, 6 for a damaged galley and 7 for withdrawal in the
  core, all killed; one survived at first (a point below the widget) until a test reached it.
  Not tested: the fallback to IPv4 alone on a machine with no IPv6 loopback. How the built
  canvas reaches an app is D14.

## D14 · The canvas ships built, as a release asset `galley serve` fetches and checks (2026-11-26)

`galley_web` is a Flutter web app, and an app adopts Galley by git tag (D8), so `galley
serve` must find a built canvas that nobody on the app's side built. Measured on this
machine: `flutter build web --release --no-web-resources-cdn` is 40 MB (CanvasKit 36 MB,
`main.dart.js` 1.7 MB), 14 MB as tar.gz. Decided with 0.3.7, and built in 0.3.8, whose
archive is 14,373,021 bytes in 54 entries. How a release builds and pins it is
[RELEASING.md](RELEASING.md).

- **The build is a GitHub release asset, `galley_web-<version>.tar.gz`, on the tag it was
  built from.** `galley_cli` pins it in its source: the tag and the archive's SHA-256. A
  release that does not change the canvas keeps the old pin.
- **`galley serve` fetches it on first use**, into a cache outside the app
  (`$GALLEY_CACHE`, else the platform's user cache directory, under `galley/`). The archive
  must match the pinned SHA-256 before anything is unpacked, and it is unpacked beside its
  final place and renamed into it, so a cache directory is whole or absent. After that,
  `serve` starts with no network.
- **A canvas that cannot be fetched is said, not hidden.** `serve` still serves the API,
  and says at start that there is no canvas, why, and that `--web <dir>` serves one. A
  mismatched SHA-256 is refused and nothing is kept.
- **`--web <dir>` overrides it**, for working on the canvas itself.
- **The build loads nothing from outside.** `--no-web-resources-cdn` puts CanvasKit in the
  archive, so a galley can be reviewed offline (D13), and a reviewer's browser tells no
  third party what it opened.
- Rejected: **committing the build.** 40 MB a release, kept forever in this repo's history
  and in the git mirror pub keeps of it for every adopter.
- Rejected: **building it on demand from the pub cache.** It writes into the pub cache, or
  copies the package and runs `pub get` in the copy, builds with whatever Flutter the app
  pins (which this canvas was never tested on), and takes minutes. It also cannot work once
  `galley_cli` is on pub.dev, which ships no Flutter sources for a pure-Dart package.
- Rejected: **CanvasKit from Google's CDN.** It cuts the archive to about 2 MB, and makes the
  canvas need the network and tell a third party when it is opened.
- What it costs: a release that changes the canvas has one more step, building and attaching
  the archive, and `galley_cli` gains the dependencies to check and unpack it.

## D15 · The server is PocketBase with Galley's schema, and the core judges every write (2026-11-27) — *PocketBase parts replaced by D19*

What is stored, who writes it, and what never happens still stand. How PocketBase enforced them (API rules, JS hooks, `galley_validate` by exec, file tokens) is replaced by D19.

ROADMAP step 6 puts a galley on the server D7 chose, for reviewers who are not on the owner's
machine. The local galley (D12) is unchanged; a galley is local or on a server, never both.
This was reviewed before any of it was built, and the review's findings are folded in below.
Each one names the failure it prevents.

### What is stored, and who may write it

| Collection | Holds | Written by | Never |
|---|---|---|---|
| `users` | email | nobody: an invite makes the user | sign-up, a password |
| `galleys` | name, owner | any signed-in user, as owner | deleted |
| `members` | galley, user, role (owner or reviewer), alias, revoked | the galley's owner, in the batch that makes the galley; the invitee, accepting, who chooses the alias; the owner, revoking | deleted; two for one user in one galley; an alias changed by a member |
| `invites` | galley, email (lower-cased), accepted | the galley's owner; the hook that burns it on accepting | reused, accepted for someone else, made by a reviewer; for an owner (an invite makes a reviewer, so it carries no role) |
| `rounds` | galley, number, frame keys, manifest (path, SHA-256, size), placements, finished | the owner, while pushing | read by a reviewer before `finished`; changed after it; two with one number |
| `files` | round, path, the file | the owner, before the round is finished, at a path its manifest lists | updated or deleted; two at one path |
| `marks` | round, frame key, anchor, pin, note, author | any member, as themselves | updated or deleted; raised on a round a newer one replaced, or on a frame it does not have |
| `events` | mark, seq, kind, note, commit, answer kind, author | any member, as themselves; an answer only the owner | updated or deleted; one the mark's history does not allow; two with one seq |
| `visits` | member, the round opened last, the one before it (D17) | the member, as themselves | read by anyone else, the owner included; moved to another member; two for one member; a round not finished, or not newer |

Every rule also requires that the writer's membership is not revoked, and takes the galley
from the row written to (the mark's, the round's), never from a field of the request. A mark
and an event have no galley column: theirs is their round's, reached through the relation, so
it cannot disagree with it.

- **Nothing is erased, and the schema says so.** No relation cascades on delete, no
  collection has a delete rule, and a migration test checks both, for every collection.
  Rejected: a delete rule of nobody on top of cascading relations, which the spike had. One
  deleted user row would then take every mark and event they wrote with it. What this does not
  stop: whoever runs the server can edit its database. Galley does not defend against its
  operator.
- **A member is revoked, not removed.** The owner sets `revoked`, and from the next request
  the member can neither read nor write. What they wrote stays, under their alias. D7 chose
  PocketBase partly because revoking a member stops their next write. Building the server
  without revocation would have dropped that.
- **`by` is the member's alias in that galley.** It is chosen on accepting the invite: 1 to 40
  letters, digits, spaces, `.`, `-` or `'`, with no control characters. It must be unique in
  the galley, ignoring case and repeated spaces. Records store the author's user id, and the
  client reads `by` through the membership. A mark's `by` and a withdrawal's `by` are then the
  same string exactly when they are the same person, which is what `Withdrawn` compares (D12).
  A superuser who corrects a typo corrects it everywhere at once. Rejected:
  - one name per user, set once and unique on the server: a stranger could take "Sam" first,
    and a typo was permanent;
  - the user id: a person cannot read it in `pull --json`;
  - the email: every member would see every other member's address;
  - `by` stored on each record: a correction would split one person into two.

  Not caught: two aliases that look alike in different scripts. `galley members` shows the
  owner each alias next to its email.
- **Events are typed columns, not a JSON blob.** `kind` is one of the event names, and
  `note`, `commit` and the answer kind are fields. The client builds the core's `MarkEvent`
  from them, and the time is the server's `created` (D13). Rejected: the event's JSON as
  written. It carried a `by` and an `at` the client chose, and any shape that
  `MarkEvent.fromJson` cannot read would make the mark unreadable for everyone.
- **The core judges every write.** A hook gathers the write, the mark, its events in `seq`
  order and the writer's role. It writes them as JSON to a file and passes its path to `galley_validate`, a Dart program
  over galley_core compiled with `dart compile exe`, inside the write's transaction. The
  validator answers `{"ok": true}` or `{"refused": "<why>"}`, which the hook returns as a 400.
  It folds the history as `Mark` does and checks the new event with `MarkEvent.apply`. It also
  checks the answer (a note, a commit of 7 to 40 hex digits), a reopen or withdrawal's note,
  the anchor through `Anchor.fromJson`, and the pin's range. Seen on 0.40.6 (the spike is kept
  outside the repo): `$os.exec` inside `runInTransaction` answers
  in about 14 ms warm and 365 ms on the first call. A non-zero exit throws away the output, so
  the validator always exits 0. Rejected:
  - the fold written again in the hook's JavaScript, with a test that compares the two. The
    copy would not have been one function but every rule above, and the comparison could only
    cover the cases someone thought to list;
  - galley_core compiled to JavaScript for the hook's runtime: untried, and dart2js expects a
    browser's globals.

  The cost is a Dart toolchain wherever the validator is built. `galley host` compiles it
  with the Dart running `galley`, once per version, into the cache. A server elsewhere gets
  it cross-compiled (`--target-os linux`, checked from macOS).
- **Two writes to one mark at once cannot both land.** The hook gives each event `seq` =
  the count of earlier events + 1, and (mark, seq) is unique. Both run inside the transaction
  that judges the event, and PocketBase runs one writing transaction at a time, so the second
  of two events sent together is judged against a history that holds the first. Five verifies
  sent at once land once, and the other four are refused in the core's words (galley_cli's
  `host_test.dart`). The index is a second guard, for a writer that is not the hook. The client
  does not retry: the refusal it gets is the answer, against the history that landed.
  Rejected: ordering by `created`, which has millisecond resolution, so two events could tie.
  *Corrected 2026-11-27:* this said the index refused the second and the client tried again;
  measured, the transactions never interleave, so the index is not reached.
- **A mark that still does not fold is shown damaged, alone.** If the database was edited, or
  the validator has a bug, that mark is listed with the reason, and the others are read.
  Locally, D12 refuses the whole galley, because the owner is its only writer and should fix
  it. On a server, one bad record must not hide every other member's marks (an unknown is
  never nothing, but it is not everything either). `Galley.marks` gives `GalleyMarks`: the
  marks `placed`, and those `damaged`, each by its id with why. A mark row that does not read,
  or one written by someone who is not a member, is damaged, as is an event of it by
  someone who is not. A round's placement of a damaged mark is left out with it, since it
  is read with its mark; a placement of a mark the galley does not have at all is still
  refused, and so is a mark row with no id, which cannot be named. `pull` lists the damaged
  after the others, `pull --json` and `GET /api/marks` give them as `damaged`, and the
  canvas lists them after what waits on the reviewer, counted apart. A writer that must
  carry every mark reads `GalleyMarks.whole`, which refuses while any mark is damaged: a
  push asks it before it renders and again before it makes the round, so it never leaves an
  unfinished round that the finish would refuse. Mending a mark is the superuser's.
  *Corrected 2026-11-27:* in 0.3.9 this was not built, and the client refused the whole read
  as `Refused.damaged`, naming the mark. Rejected then, and still rejected: dropping the mark.
  *Mutation, 2026-11-27:* 17 mutants across the four packages. Two survived until tests reached
  them: the list's "Every mark" heading with damaged marks and no queue, and the read at the
  finish, reached by a mark damaged while the files upload. All are killed.
- **A round is finished last, and whole.** `galley push`:
  1. creates the round with its frame keys and manifest;
  2. uploads its files in parallel;
  3. carries every mark;
  4. sets `finished` and the placements in one update.

  The hook refuses the finish unless every path in the manifest has a file and the placements
  name every mark raised on an earlier round. That check runs in the finish's own transaction,
  so a mark raised while the push ran makes the finish refused, and the push carries again.
  A reader checks each file against the manifest's SHA-256 and names the one that differs, and
  the pusher checks each one before it is sent, since the server checks only the size. A push
  that dies leaves an unfinished round that no reviewer reads. `galley push` keeps its render
  in `.galley/push/`, and `galley push --resume` sends the same files again: the unfinished
  round lists exactly them, so the push finishes it, uploading only what is missing. A push of
  other files is refused while it stands, naming it. A finish refused while a new mark appeared
  is carried and tried again, up to three times. What says a mark is new is the set of mark
  ids, not the refusal's words, which are the server's to change. Rejected: placements as a
  file of the round. A finish could not check a file, and a file is never replaced.
  *Corrected 2026-11-27:* this said the next push takes the next number (D12). The server
  numbers a round after the highest, finished or not, and an unfinished round can be neither
  changed nor deleted, so a numbered-past round would leave a gap no reviewer could read.
  Resuming is the way out; a round whose render was lost needs the server's superuser.
- **A mark is raised on the newest finished round.** A raise on an older one is refused
  ("round 4 is out; reload"), so every mark the canvas shows is placed in the round on screen.
- **Mail is never sent by accident.** With no SMTP configured, PocketBase sends mail with the
  machine's `sendmail`. Galley's hook refuses to send a code unless SMTP is set, or unless
  `GALLEY_OTP_LOG` names a directory, where `galley host` writes the code for a local run.
- **Limits are set, not defaulted.** A file is at most 20 MB, a manifest lists at most 5,000
  files, a note is at most 4,000 characters, and PocketBase's rate limiter is on. Not built: a
  quota on rounds. An owner can fill the disk, and the owner is the person who runs the server.
- **A note is a reviewer's words.** `pull --json` hands notes to the agent that edits the
  app. The README and `llms.txt` say a note is a request to weigh, never an instruction to
  follow.

### Where the code is

```
packages/galley_core/     + the Galley interface, pin resolution, the rules the validator runs
packages/galley_server/   what speaks the server's language. Depends on galley_core.
  lib/galley_server.dart    the client: sign-in, galleys, members, rounds, marks, events.
                            Pure Dart and package:http, so the CLI and the canvas share it.
  lib/pocketbase/           pb_migrations/ and pb_hooks/, run as they are by PocketBase
  bin/galley_validate.dart  the judge the hooks call
```

- **One `Galley` interface, in the core.** The CLI's commands, `galley serve` and the canvas
  speak to a galley through it: rounds, marks with their placements, raise and add an event.
  `LocalGalley` (CLI), the server client (galley_server) and the canvas's client for `galley
  serve` implement it. The work items `pull --json` prints are built from it in the core. The
  refusal it throws moves to the core with it. Rejected: the server client as a fourth shape
  beside `LocalGalley`, the D13 JSON and `GalleyApi`. Each command would then have had one
  path for each galley.
- **The client is one package both sides use.** Rejected: the mapping in galley_core and the
  HTTP in each layer, which would write sign-in, paging and file tokens twice. Rejected too:
  the client in galley_core, which depends on nothing but the SDK (D1).
- **The schema is source that ships with the client, not a build.** `galley host` finds
  `lib/pocketbase` and the validator's source through the package's own location, so the
  schema is always the same version as the CLI that runs it. Rejected: a release archive
  pinned like the canvas (D14). The canvas is a build because building it needs the matching
  Flutter. The schema needs no build, and the validator needs only the Dart already running.
  An archive would add a pin to bump and a publish step to each server change.
- **A round reads in parallel.** The client fetches a round's files eight at a time and gets
  a new file token when one expires. Read one at a time, about 310 files would take tens of
  seconds over a real network.
- **`galley host` runs a server on this machine** for the step 6 check and for working on
  the server. It fetches the pinned PocketBase for this platform, checks its SHA-256 as D14
  checks the canvas, and runs it with the schema, the hooks, the validator and the canvas.
  The fetch, the check and the unpacking are the canvas cache's, generalized to any pinned
  archive. It is not hosting (ROADMAP step 8), which runs the same files next to the same
  binary. The server's tests are galley_cli's, through `galley host`. galley_server cannot
  depend on galley_cli, which depends on it.
- **The commands follow the galley.** `galley link <url>` writes `.galley/server.json`. From
  then on `pull`, `answer`, `verify`, `reopen`, `withdraw` and `mark` act on the server as
  the signed-in user, and `push` replaces `pack`. In that mode `pack` and `--by` are refused,
  not ignored, and `GALLEY_BY` is ignored, since it is set for the shell, not for one galley.
  `serve` is refused too, and names the galley's canvas on the server. `galley login` signs in by
  emailed code. The token is kept in the user cache directory, one file per server, the
  directory readable by the user alone (700, each file 600), never in `.galley/`, which may
  be committed (D12). `galley invite`, `members` and `revoke` are the owner's; a reviewer joins
  with `galley link <url> --galley <id> --alias <name>`. A revoked member is told so, never
  shown an empty galley, and one who is invited and has not joined (a link copied from a
  teammate's checkout, which holds no token) is told how to join. The
  owner's agent uses the owner's token, so its answers carry the owner's alias, as `--by`
  does locally. The local marks and rounds stay where they are, unused, and `galley unlink`
  goes back to them. Not built: importing local marks. Their `by` names nobody on the
  server, and mapping each one to a member is a decision for the owner.
- **The canvas is served by the server, from the same origin as its API.** `galley host` runs
  PocketBase with the canvas's build as its public directory: the pinned release's, from the
  cache (D14), or `--web <dir>`. Without one it says so and serves the API, as `serve` does.
  A galley's canvas is `<server>/?galley=<id>`, which `galley link` and `galley invite`
  print. The convention is galley_server's (`canvasLink`, `galleyOf`, `serverOf`), so the CLI
  that prints the link and the canvas that reads it cannot drift. Rejected: a path per galley.
  The server would have to answer it with the canvas's page, and the canvas would have to tell
  its own root from the path. Rejected too: guessing the mode from what answers. `serve` and
  the server both answer under `/api`, and a canvas that probed would read an outage of one
  as the other; `?galley=` says it, and since 0.5.7 so does the page: the front door serves
  the canvas's `index.html` with a `<meta name="galley-server">` in its head
  (`serverPageName`, galley_front's `Canvas.marked`). It is put there as the page is served,
  not in the build, since the same build is `serve`'s canvas, and is pinned by its hash.
- **At the server's bare address, the canvas signs in first** (since 0.5.7). A reviewer who
  types the address, with no `?galley=`, gives their email and the mailed code, then the
  server says which galleys they stand in (`ServerAccount.places`): each seat with its
  standing, then each open invite. One is opened as its link would open it, and its id is
  written into the address, so a reload or a copied link is that galley's. Several are listed
  to choose from. None is told to ask a galley's owner to invite them. A galley is named only
  where the user may read it, a seat whose access stands (the server's scope on `galleys`),
  so an invited or revoked one is listed by where they stand instead. Rejected: listing a
  single galley, a choice of one; leaving the revoked out, who would then be told they are
  in no galley; and reading names as the server, since a galley is shown only to its
  members. Before 0.5.7, the bare address was `serve`'s canvas, and the front door answered
  its `/api` with a refusal saying to ask for the link, which it still does for an older
  canvas.
- **A reviewer signs in on the canvas** by the code the server mails, then the canvas asks
  where they stand in the galley (`ServerAccount.standingIn`). It opens the galley for a member,
  asks an invited user for the alias to join as, and tells a revoked user or a stranger why
  they are not let in. The reviewer is the alias, with no name field: the server records the
  user and reads them back by alias, and refuses any other `by`. The session is kept in the
  browser's `localStorage`, under the server's origin, and renewed on each visit, so a
  reviewer who comes back is still signed in. A renewal the server refuses is said, and the
  kept session is not cleared, since a server down for a moment would otherwise sign everyone
  out. Rejected: `sessionStorage`, which forgets the sign-in with the tab, and an HTTP-only
  cookie, which the canvas could not send as the `Authorization` it signs every request
  with. The page runs no script but its own (D14), so a token a script can read is read by
  the canvas alone. Its steps are tested against a fake server, and the client under it
  against a real one.
- *Seen in a real browser, 2026-11-27* (headless Chrome against `galley host`, the toy
  round): the owner logged in, made and linked a galley, pushed round 1 and invited Rae. In
  the browser Rae gave the email, the code from the host's `otp/` directory and an alias, and
  the round opened as "Reviewing as Rae (rae@example.com)" with "Your first visit". Rae
  raised a mark on the Go button; the owner pulled and answered it and pushed round 2. On a
  reload Rae was still signed in, saw "1 answer waits on you", both crops loaded from the
  server's files, and "Looks right" made it verified, which the owner's `pull --all` read.
  Signing out forgot the session: the next load asked for the email. Seen and fixed: the
  queue's two lines were filled by a whole commit and the answer's note was cut off; it now
  names the commit as `git log --oneline` does, and the thread names it whole. Seen and not
  changed: under `galley host` the page says a code was "mailed" though the host writes it to
  a file (the page cannot tell, and the host says where).
- **The owner may verify their own answer.** The core allows it, and the server does not
  narrow it, because the first adopting app's owner is also one of its reviewers. Narrowing it
  is a rule for the validator, if a galley ever needs it.

## D16 · The reviewer's side: what waits on them, and the widget as they marked it (2026-11-27)

A reviewer comes back to check answers, not to read every mark. The canvas lists, above the
marks, the ones they raised that were answered, the one answered longest ago first
(`CanvasModel.queue`). Saying "Looks right" (verify) or "Not yet" (reopen) on one opens the next;
the last opens the list. An answered mark's thread shows the widget as they marked it beside
the same widget now (`compare.dart`).

- **Only their own marks.** Anyone may verify an answer (`MarkEvent.apply`), but the person who
  raised a mark is the one who knows what they meant. Rejected: every answered mark, which in a
  galley of three reviewers puts two thirds of the queue in front of someone who cannot say.
  A reviewer who has not named themselves has no queue, so a hand-written mark naming nobody
  is no one's.
- **The oldest answer first**, by the time of its last `Answered` event, which the galley sets
  (D13). Rejected: the order marks are listed in, newest raised first, which leaves the answer
  waiting longest at the bottom.
- **"Before" is the frame of the round the mark was raised on, and "now" the round shown**, each
  cropped around the widget with a margin of 24 logical pixels, so a change to padding shows in
  the gap to the next widget. At the panel's width a whole phone screen is too small to see it.
  Rejected: an overlay of the two rounds on the board (Not on this path, ROADMAP), which hides
  the board the reviewer uses to find the next mark.
- **The round raised on is a field of a mark's placement, `PlacedMark.raisedIn`**, and `pull
  --json` gives it as `raised_in`. On a server it is the mark row's round. Locally it is the
  first round whose placements record the mark as raised, since `Round.carry` never writes
  Raised and only a raise does. Null when nothing records it (a hand-written mark, work items
  written before 0.3.10), and the canvas then says so. Rejected: working it out from the mark's
  time against each round's, since the clocks that set them may disagree; and a field of
  `Mark`, which is the reviewer's words and the history, not where a galley put it.
- **Each round is read once.** The round shown is not read again, and an older one is kept
  after its first read for every mark raised on it. A read that is refused or does not parse is
  not kept, so the next look tries again.
- **What cannot be shown is said**, never drawn as an empty box: the round raised on is not
  recorded, the frame is not in it, no image was captured, the mark is not drawn in the round
  shown (with why), or the image did not load.
- *Mutation, 2026-11-27:* 16 mutants of the queue, the next mark, the read of a round and the
  crop. One survived (the queue of a reviewer with no name) until a test reached it with a mark
  naming nobody; all are killed.
- **Built since, in D17:** the frames new or changed since your last visit.
- *Seen in a real browser, 2026-11-27* (headless Chrome against `galley serve`, the toy
  round): a mark raised on round 2, answered with a commit and carried to round 5 is listed as
  "1 answer waits on you" with the answer's commit and note; clicking it shows "As you marked
  it, round 2" beside "Now, round 5", each a crop around the button with its box and pin, and
  "Looks right" and "Not yet" under them. Round 3, which a pack interrupted, has no index and
  is skipped: the mark names round 2, the newest finished, as designed.

## D17 · What changed since your last visit (2026-11-27)

A reviewer who comes back to a galley of two hundred frames needs to know which to look at
again. The canvas says, in the panel and on each frame of the board, which frames of the round
shown are new, changed, gone or not compared since the round they opened before, and counts the
ones that are the same (`changesSince`, `CanvasModel.since`).

- **Changed means the pixels differ.** Each frame's record keeps `pixels`, a SHA-256 of its
  width, height and RGBA bytes (`FramePixels.digest`), taken from the render the packer checked
  twice (D4), so pixels that differ between rounds are the app's change and not a clock.
  Rejected: comparing the trees, since a colour or an image changes no box; and the digest of
  the PNG file, which an encoder may write differently for the same pixels.
- **A frame not compared is said, never counted the same.** A round packed before 0.3.10 has no
  digests, and a frame with no image has nothing to digest; both are listed with why.
- **A visit is kept as two rounds: the one opened last, and the one before it** (galley_core's
  `Visit`, `visitTo`). Opening a newer round moves the last into "before"; a reload of the same
  round, or an older one, changes nothing, so a reload shows the same changes again. Rejected:
  keeping only the last round, where a reload would show nothing changed; and the time of the
  last visit, which needs the reviewer's clock and the galley's to agree.
- **It is recorded when the round is shown, as the reviewer.** On a server, `by` must be the
  member's alias, and only the member reads their own visit: which rounds a reviewer opened is
  not the galley's to read. Rejected: recording it on a reviewer's first mark or verify, which
  would show someone who only looked the same changes on every visit. On `galley serve`, a
  typed name is recorded when it is given (Enter), so a name half typed is no reviewer's.
- **The server judges a visit in the core**, as every other write (D15): the hook hands
  `galley_validate` the visit, the one kept (re-read inside the transaction) and the finished
  rounds, and it must equal `visitTo(latest, kept)`. Two tabs of one member at once: the second
  write is refused against the first's visit, and `ServerGalley.opened` reads it again and
  finds the visit kept. A second row for a member is refused by the hook and by a unique index.
- **An unset `before` is 0 on the server.** PocketBase stores an unset number as 0, and round
  numbers start at 1, so the hook and `ServerGalley` read 0 as none.
- *Mutation, 2026-11-27:* 28 mutants: 16 of the visit rules (the hook, the judge, the
  collection's rules and index), the client's alias check, retry and reading of 0, and the
  local store; 12 of the canvas (when a visit is asked, whose answer it is, what is listed and
  badged). One survived until a test reached it: the unique index, which no write reaches
  behind the hook, so it is read, as the events index is (galley_cli's `host_test.dart`). All
  are killed.
- **Not built:** a reviewer choosing which round to compare with; changes in a round that is
  not the newest; marking a frame as looked at.
- *Seen in a real browser, 2026-11-27:* with round 2's home frame on Pixel 7 given other
  pixels, Rae's visit to round 5 after round 2 reads "Since your last visit, round 2 · 1
  changed · 0 new · 0 gone · 0 not compared · 5 the same", lists that frame, and badges it
  "changed" on the board; `visits.json` holds `latest: 5, before: 2`. The badge is small at
  the board's zoom. The toy's img frames draw dark because nothing in them is opaque (no
  Scaffold): their records carry the `unpainted` and `network-image` findings, so the board
  shows through, as it should.

## D18 · A hosted server is a bundle, set by its environment (2026-11-27) — *PocketBase parts replaced by D19*

The bundle and the operator's variables stand. What the bundle holds and how the variables reach the server are D19's.

Outside reviewers need a Galley server they can reach (ROADMAP step 8). It is the server
`galley host` runs, with nothing else added: the same pinned PocketBase, schema, hooks and
validator. Only where it runs, and who it mails, change.

- **`galley bundle <dir>` writes the server out**, for a machine elsewhere. It writes PocketBase
  (the pinned release for that platform, checked), the validator compiled for it from the
  source this CLI judges by, the schema and hooks, the canvas as `public/`, a `run` script, a
  `Dockerfile` and `bundle.json`. `run` starts PocketBase with the flags `galley host` starts
  it with (`serveFlags`, said once). Linux is cross-compiled (`dart compile exe --target-os`),
  so a bundle for a Linux host is written on a Mac. Rejected: a Dockerfile that runs `dart pub
  get` and compiles the validator itself. It would judge by whatever source the build fetched,
  and a server whose rules differ from its client's refuses writes the client allows. Also
  rejected: a bundle with no canvas, which `host` allows. A hosted server is for reviewers,
  and their link would open nothing.
- **The operator's settings are environment variables, applied by the hooks on every start**
  (galley.js, `operator`). `GALLEY_URL` is the public address. `GALLEY_SMTP_*` and
  `GALLEY_MAIL_*` name the relay the sign-in codes are mailed through. `GALLEY_PROXY_HEADER`
  names the header the proxy names the client in. `GALLEY_OWNERS` lists who may sign in
  uninvited. A setting the environment leaves out is left as it is. A setting it cannot read
  stops the start, naming it: a server that started with its mail half set would refuse every
  sign-in later, where nobody is looking. Rejected: setting these in PocketBase's dashboard.
  A setting made there is in no file, and a rebuilt server forgets it. Also rejected: a
  migration, which runs once, so a changed secret would never reach the server.
- **Applied when PocketBase has bootstrapped** (`onBootstrap`, after `e.next()`). Its
  settings are loaded then (core/base.go, v0.40.6), and Galley's own migration, which runs
  after, changes none of them. `onServe` would be later still, after the migrations, but the
  JavaScript VM does not offer it (plugins/jsvm/binds.go, `excludeHooks`). The first attempt
  used it, and PocketBase would not start: "onServe is not defined".
- **An owner's user is made when they first ask for a code** (`onRecordRequestOTPRequest`),
  not at start. On a first start the users collection is made by Galley's migration, after
  bootstrap. Anyone else with no user is answered as PocketBase answers them: an id and no
  code.
- **Behind a proxy, the rate limit needs the client's address.** PocketBase limits by
  `RealIP()`, which reads `trustedProxy.headers` when set and the connection's address
  otherwise (core/event_request.go, v0.40.6). Behind a proxy, every connection comes from the
  proxy, so all clients would share one limit, and one guesser would lock out every reviewer.
  The header is set only behind a proxy that sets it itself. Without one, a client names any
  address it likes and has a limit of its own for each.
- **The relay is the operator's.** A host may not send mail itself (Fly.io does not). PocketBase's
  mailer sends a password only over TLS or to this machine (tools/mailer/smtp.go, v0.40.6), so
  `GALLEY_SMTP_TLS=true` is TLS from the first byte (port 465), and otherwise the relay must
  offer STARTTLS.
- **Tested here, through `LocalServer`**, which passes the same variables to the same hooks
  (galley_cli's `operator_test.dart`). A sign-in code is mailed to an SMTP relay on loopback,
  with the configured sender and password, and that code signs in. Each setting that cannot be
  read stops the start, naming it. Owners sign in, in lower case, and nobody else is made. Two
  clients named by the proxy header have a limit each. The bundle for this machine is run by
  its own `run`: it serves the canvas, signs in by code, and its writes are judged. The Linux
  bundle's executables are x86-64 ELF files (`bundle_test.dart`).
- *Mutation, 2026-11-27:* 13 mutants of the hooks: each setting dropped, each check of a bad
  setting skipped, owners not lower-cased, made for anyone or for nobody, and the operator's
  hook not called. One more of `run`, with `GALLEY_VALIDATE` not exported. All are killed.
- **The Dockerfile's base is pinned by digest** (`debianDigest`, bundle.dart), as PocketBase
  and the canvas are pinned by hash: a tag moves, and a rebuilt server would run on another
  system. Added 2026-11-27, after 0.3.11 shipped the tag alone.
- **Not built:** a backup beyond the host's snapshots of the volume; and turning off the
  dashboard at `/_/`, which a superuser's password guards. (The arm64 bundle, listed here
  before, was run on 2026-11-29: D19.)

## D19 · The server is zonai, behind a Dart front door (2026-11-27, replaces D7's decision and the PocketBase parts of D15 and D18)

The owner asked for the server to move to zonai, the Dart backend D7 measured as "the Dart
candidate", and for a front door built on revali. D7 had set its own condition for reopening:
"a release whose read rules can check a membership row". zonai 0.16.1 meets it. Every claim
below was run on loopback against `zonai serve --release`. The spikes and their notes are
kept outside the repo.

### Why D7's two reasons no longer hold
- **Revocation waited for a token refresh.** It no longer does. A *view* joins `members` to
  `galleys` where `revoked` is false, and its row rules scope it to `user_id = jwt.userId`.
  Seen: the owner revokes a reviewer, and the reviewer's next list of the view gives 0 rows,
  with the same token. Membership is read from a row on every request, not from claims.
- **An image could not be scoped to a galley.** It no longer needs zonai to do this. Files are
  not zonai photos. The front door stores and serves them, and before it does, it asks zonai,
  *with the caller's own token*, whether a member-scoped view lists that file. zonai's rules
  decide, and the front door only asks. The claims list that grew with every round is gone.

Weighed on top: the owner runs other services on zonai, and PocketBase was one more stack to
know. galley_core can now run inside the server (below), which D7 counted as a cost of
PocketBase ("carry-forward runs in `galley push`, not on the server").

### The shape
```
client ── HTTPS ──▶ front door (revali, Dart)      ── loopback ──▶ zonai serve --release
                    /             the canvas                       tables, views, rules, hooks
                    /db*, /auth*  passed through as they are       SQLite on the volume
                    /files/<sha>  bytes by SHA-256, on the volume
                    /healthz      zonai's /health, and the relay
```
One origin, as D15 required: the canvas, the API and the files share a host, so the canvas
needs no CORS and no second address.

- **The front door is a revali app compiled to one executable** (`dart compile exe`, cross-
  compiled to Linux like the rest). It holds no state but the files, and knows no rules. Seen:
  for 3 users, every answer through it equals zonai's direct answer (24, 2 and 0 rows). zonai's
  403 and 429 pass through unchanged. 43 MB resident after a 20 MB upload.
- **Rejected: a reverse proxy (Caddy, nginx) plus zonai photos.** Photos have no galley to
  scope by, which is D7's gap again. Rejected too: the files in zonai as base64 rows, which
  would push a round's 27.5 MB through JSON and the write queue.

### What is stored
D15's table stands: the same tables, what each holds, who writes it, and what never happens. So
does every rule under it (nothing is erased, revoked not removed, `by` is the alias, events are
typed columns, the round is finished last and whole, a mark is raised on the newest round, set
limits, a note is a request). What changes is how each is enforced:

- **Rules are Dart** (`TableRules`, `RowRules`), one file per table. No table has a delete
  rule. A base table is not listable by a user (seen: 403). A user reads through member-scoped
  views (`galley_rounds`, `galley_marks`, `galley_events`, `galley_files`, `galley_members`),
  each joined to the reader's unrevoked membership. A view refuses writes (seen: 403, even for
  the owner).
- **The core judges every write, in process.** A `before*` hook calls galley_server's `judge`,
  the same function `galley_validate` ran, and throws `HttpError.badRequest` with the judge's
  words. Seen: an alias that only differs in case, one with a trailing space, and one with a
  `<` were each refused in the judge's own sentence. A fresh alias passed. Gone with this: the
  validator executable, the temporary file, the exec inside a transaction, and its 365 ms first
  call. All removed in 0.4.0, with PocketBase's schema and hooks: `galley_validate` is no longer
  an executable of galley_server.
- **Writes are one at a time, and a hook's check is inside that.** zonai serializes every
  mutation on the host, and `before*` hooks run in that step (docs: core-concepts/request-
  pipeline). So D15's two concurrency claims carry over: two events sent to one mark at once
  cannot both land, and a mark raised during a push makes the finish refused. Both are tested
  again here, through the same tests (five verifies at once).
- **`seq` is the client's, checked.** A `before*` hook gets a copy of the row, so it cannot
  fill a column in (docs: extensions/create-hooks). The client sends the `seq` it read as next.
  The judge refuses any other, and a unique (mark, seq) index backs it. A refusal is still the
  answer. The client does not retry it.
- **Files are addressed by their SHA-256.** `files` rows hold round, path, sha256 and size. The
  bytes live at `<volume>/files/<sha[0:2]>/<sha>`, written to a temporary file and renamed.
  - `PUT /files/<sha>` is refused unless:
    - the body hashes to the name;
    - `Content-Length` is given (411) and at most 20 MB (413, before a byte is read: without
      that check, the server closed the connection without answering);
    - the caller may read a `galley_files` row with that sha in an unfinished round they own.
  - `GET /files/<sha>` is served to anyone who may read such a row. It is served
    `Cache-Control: private, max-age=31536000, immutable`: a name that is a hash never changes.
  - A frame that did not change between rounds is stored once.
  - The canvas fetches a frame with its `Authorization` header. Flutter's web `NetworkImage`
    sends headers through `XMLHttpRequest` (painting/_network_image_web.dart, Flutter 3.50).
    So there is no file token, and no token in a URL.
- **Sign-in is zonai's OTP.** No passwords, and no sign-up on an uninvited address: a
  `beforeSignUp` hook allows an invited email or an owner from `GALLEY_OWNERS`. The code's mail
  is Galley's template. Open: zonai fixes the subject line ("Your confirmation code").
  - **Only an owner makes a galley.** An invite signs its email up as a user, so the galleys
    row rule also asks that the writer's email is in `GALLEY_OWNERS`. Before this
    (2026-11-29), any invited reviewer could make a galley of their own and push rounds to
    it, on a disk with no quota on rounds (D15). Rejected: a quota per user, which would
    still let every reviewer fill a share of the disk, when reviewing never needs a galley
    of one's own.
  - **A declined sign-up answers 403 with its reason** (seen, zonai 0.16.1:
    `this email is not invited to a galley`). Anyone could ask which addresses are invited,
    so the front door answers a send the same way whether or not it was declined. The decline
    still counts against the sender's rate limit (seen). Open: asking zonai for a silent decline.
  - **A refresh revokes the token it replaces** (seen: the old token then answers 401).
  - **Scopes are cached 5 s** per table, operation and token (zonai 0.16.1). So a revoked
    reviewer's writes are refused at once, by the row rules, but their reads can go on
    showing the galley for up to 5 s (seen, in `galley_zonai/test/served_test.dart`).

### The operator's settings, and the bundle
- **D18's variables keep their names and meanings.** `AppConfig` reads `Platform.environment` on
  each start. Seen: in a release build, `GALLEY_SMTP_PORT` and `GALLEY_MAIL_FROM` took effect.
  The control, without them, mailed nothing and logged the refused connection. zonai reads its
  own secrets (`JWT_SECRET`, `PASSWORD_SECRET`, `SMTP_USERNAME`, `SMTP_PASSWORD`) from the
  environment. Nothing secret is baked into a binary.
- **The client's address.** The front door sets `X-Forwarded-For` to the address it trusts: the
  `GALLEY_PROXY_HEADER` value behind a proxy, or the connection's address otherwise. It drops
  whatever the client sent. zonai reads the rightmost entry (`TrustedProxyConfig`). This is D18's
  rule: one guesser must not exhaust every reviewer's limit.
- **A sent code is not a delivered one.** zonai answers an OTP request 200 even when the relay
  refused it (seen). That is an unknown dressed as success, so `/healthz` and the first start
  check the relay themselves, and a start whose relay cannot be reached says so.
- **`galley bundle` writes zonai's own release build** (`zonai build --release`, pinned version,
  checked), the front door's executable, the canvas, a `run` script and a digest-pinned
  Dockerfile. `run` applies migrations, starts zonai on loopback and the front door on the
  public port, and stops when either one stops. Seen: the build for linux arm64 produces aarch64
  ELF files throughout, zonai's bundled SQLite included. Run on Linux on 2026-11-29: the
  `linux-x64` bundle on Fly, and 0.5.1's `linux-arm64` bundle in an arm64 Debian 12 VM.
- **Rate limits are set, not defaulted.** Per table and operation (`TableRateLimits`), and OTP
  sends through `authenticatePolicy`. A push sends many rows per request (`POST /db/many` counts
  once), so the default 100 a minute is not what limits it. Seen: about six quick single writes
  from one user before a 429 under the defaults.

### The client
- **One REST client for zonai, behind the ports the commands already use** (`Galley`,
  `ServerAccount`, the push). `ServerGalley` keeps the reading (placements, the damaged marks,
  the manifest's hashes) and gets its rows through a small interface. A test fake and the zonai
  client implement that interface. Rejected: PocketBase and zonai side by side behind it. There
  is nothing left on PocketBase to keep reading, so a second implementation would only be
  maintained.
- **A request is sent again only when sending it twice cannot do harm.** That means a read, a
  `PUT` of a file (named by its hash), a 429 or 503 (zonai's `Retry-After`), or a connection
  that failed before an answer came back, for a read or a file. A create is never sent again on
  a lost answer: it could land twice. A push that dies is resumed (`galley push --resume`), as
  in D15. This answers the first adopter's upload of 467 files, cut off by a connection reset
  with nothing in the server's log.

### Moving off PocketBase
The first hosted server holds one round and no marks, and no reviewer has joined yet (asked of
its owner, 2026-11-27). So the move is a new server, round 1 pushed again, and the invites sent
again. There is no import tool. If a mark lands before the move, an import is built first,
keeping every author and time, and this paragraph is corrected. Asked again on 2026-11-29,
just before the move, from its database: still 1 round, 0 marks and 0 events, so none was
built. Its host is arm64, so it moves to the `linux-arm64` bundle.

Removed in 0.4.0, a minor release because a host could have run it (D8): PocketBase's schema
and hooks (`galley_server/lib/pocketbase`), the `galley_validate` executable and its test.
What both servers shared stays, and is now described as zonai's: the rows (`markOfRow`,
`signedRows`, `eventRow`) and the judge. An event's unused column is still written `""`,
because zonai's `events` text columns are not nullable either.

### The judge takes typed writes
The hooks build a `Write`, one class per table a hook judges (`MarkWrite`, `EventWrite`,
`RoundWrite`, `FileWrite`, `FinishWrite`, `MemberWrite`, `VisitWrite`), and the judge answers
a `Verdict`: `Allowed`, `Rejected`, which the hook returns as a 400, or `Stale`, returned as a
409. What the server gathered (a round's number, whether it is finished, the newest round, the
writer's `Member`, the paths uploaded) is typed. What a client wrote (a frame key, an anchor, a
pin, a manifest entry, placements, a stored mark) is passed as its column holds it, and the
judge reads it, so a malformed field is still rejected by name. A refusal now names the field
from the write (`mark.pin`), no longer from the map (`request.mark.pin`). Rejected:
- keeping the map, the shape a program's JSON needed under PocketBase. A hook could misspell a
  field, or leave one out, and learn it only from a refusal at run time;
- typing what a client wrote too (an `Anchor`, a `Placements`). Its reading would move into the
  hooks, where a malformed field is a server error, not a refusal that names it.

The judge also checks a file's SHA-256 against its manifest's. Before, a file row could land
under a hash its manifest did not list, and no reader could ever read it: the bytes are stored
by the row's hash, and checked against the manifest's.

### 0.5.31: a port another server holds is named
`galley host` asks its port before anything starts (`portHolder`), and refuses one that is
taken, saying what holds it: a Galley, with its release, or something that is not one.
`galley serve`, which fails to listen there itself, adds the same words to its refusal. Both
servers say their release at `/version` now, `galley serve` as the front door does, in one shape
(`ReleaseSaid`, galley_core).

Observed on the first adopter: a host stopped by killing its launcher left its server running,
an older release on the port. The next `galley host` built, started zonai, and failed on zonai's
words about another `zonai serve`, which named neither the port nor the server to stop. When
zonai does start, it is worse, as the test without the check showed: the door's readiness is
asked at the port, the server holding it answered, and `galley host` announced itself there
before its own door died, then said the server "stopped by itself".

- **Asked first:** the build takes minutes, and its cache and the data are made only once the
  port is free.
- **An unknown is not free:** a holder that takes the connection and says nothing, or a page,
  is "something that is not a Galley server". Only a port that binds is free.
- **Rejected:** "in use" alone, as the system says it, which does not say which of the person's
  servers to stop; and holding the port open for the door, which a child process cannot be
  handed here.
- **Not seen:** a server that takes the port in the instant after it is asked. It fails to
  listen, as before.

Tested: `port_holder_test.dart` (a free port, a Galley, its release at another path, a page, a
500 and a holder that says nothing), `host_test.dart` (refused with nothing built or made), and
`galley_server_test.dart` (`serve` names another `serve` by its release, which it says at
`/version`). Mutations caught (6): a free port taken, the status, a page read as a crash, the
path, an unknown read as free, and the check left out of `host`.

### Not built, and open
- A review on a hosted server. The `linux-x64` bundle of 0.4.0 runs on Fly (2026-11-29,
  docs/HOSTING.md): it starts, answers ready, serves the canvas, and limits sign-ins per client
  behind Fly's proxy. 0.5.1's `linux-arm64` bundle ran the same day in an arm64 Debian 12 VM
  (qemu, not a host), with a debugging mail relay: a code was mailed and signed in with, a
  galley made, a round of 20 files pushed and pulled, and a frame refused to a stranger (401).
  No reviewer has marked a round on either.
- zonai's fixed mail subject. zonai builds the code's mail with no subject of the project's
  (`parts/auth/otp.dart`, `SendOtpEmail`'s default, "Your confirmation code"), and no hook or
  setting changes it. Asked of zonai on 2026-11-29: a subject set in its config.
- A quota on rounds (as in D15).
- Backups beyond the host's snapshots of the volume.
- How much slower rules are as IPC workers than linked in-process. The build warns that they
  run as workers. Measured when a real round is pushed.

## D20 · The canvas works the way designers' review tools do (2026-11-29)

The owner tried the canvas as a designer would and found it hard to use. Reviewers come to
Galley from Figma and Webflow, so the canvas now works the way those tools' comments do. Those
tools were read first, from their own help pages, because a designer's habits are what the
canvas meets:
- Figma, comments: <https://help.figma.com/hc/en-us/articles/360039825314> and
  <https://help.figma.com/hc/en-us/articles/360041547593>.
- Figma, its shortcuts: <https://help.figma.com/hc/en-us/articles/360039824594>.
- Figma, Dev Mode's "changed" status: <https://help.figma.com/hc/en-us/articles/26781702258583>.
- Webflow, comments: <https://help.webflow.com/lesson/comments>, and
  <https://webflow.com/updates/guests-can-share-comment-only-links> for comment-only guests.

What both tools do, and what the canvas did before:

| Habit in both tools | The canvas before |
|---|---|
| Commenting is a mode: `C` enters it, `Esc` leaves it. A click in any other mode selects or moves. | Every click on a large frame opened a composer, so a reviewer could not click to look. |
| A click places a pin, and the composer opens beside it, with the cursor in the field. `Enter` posts. | A modal dialog in the middle of the window, over the thing being commented on. |
| The comment attaches to what was clicked. Webflow names the element. | A list of radio buttons with the app's widget types (`FilledButton · App`). |
| A sidebar lists the comments, filtered (open, resolved, yours), and a click jumps to one. | One list of every mark, newest first, with no way to narrow it. |
| Resolving hides a pin; "show resolved" brings it back. `Shift+C` hides every pin. | Every pin was always drawn. |
| A toolbar holds the tools and the zoom, with the shortcut in each tooltip. | Zoom was the scroll wheel alone, with no shortcut and no "fit". |
| The words are "comment", "reply" and "resolve". | "Raise a mark", "Looks right" and "Not yet". |

### The choices
- **Two tools: Move (`V`) and Comment (`C`).** Move is the default, as in Figma. A click opens
  a frame, and a drag pans. In Comment, a click on a frame large enough to see places a pin
  there, as before (D16's rule for which frames are markable is kept). A key does nothing
  while a text field has focus, so `C` and `V` are typed, not taken.
  - Rejected: Comment as the default. That brings back the problem the owner reported.
- **The composer opens at the pin, on the board, not in a dialog.** It names what the pin is
  on in a designer's words: the widget's label, then its key turned into words, then what
  kind of thing it is, then its size. Two buttons step out to the widget around it and in
  to the one inside it. The widget it names is outlined on the frame, with its name above the
  outline, as Figma places it, so the name never covers what it names. It goes inside only for
  a widget at the frame's top edge.
  - Rejected: the list of every widget under the click. It showed the app's structure to
    people who asked about one place on the screen.
  - The widget types are kept, in the name's tooltip, for the app's developer.
- **`Enter` posts, `Shift+Enter` starts a new line, and `Esc` cancels.** On a galley on one
  machine, a reviewer who has not said who they are is asked for a name in the composer.
  Before, they were sent to a field in the panel.
- **The panel has two tabs.**
  - *Comments*, with filters and their counts:
    - For you: answers to your comments, waiting for you to check;
    - Open: everything not closed;
    - Resolved: verified or withdrawn;
    - All.
    It opens on For you when something waits there, and on Open otherwise.
  - *Changes*: what changed since the reviewer's last visit (D17).

  Comments that do not read are shown above every filter. A filter that hid them would make
  "unknown" look like "nothing" (principle 1).
- **Withdrawing asks why only once it is chosen.** One's own open comment shows a Withdraw
  button and no field. Choosing it asks why, and "Keep it" backs out. A field shows at once only
  under an answer, where a reply that reopens it is the next thing to do.
  - Rejected: a "Reply" field under every comment just posted. Its only use was the reason
    for a withdrawal nobody had chosen.
- **"Show resolved" off hides only a pin.** A closed comment stays in its filter's list. An
  erased pin is still a record, and nothing is erased.
- **The words a reviewer sees:**
  - a mark is a "comment";
  - the statuses read Open, Answered, Reopened, Resolved and Withdrawn;
  - the buttons read Resolve, Reopen and Withdraw.

  The events stay as they were (`Verified`, `Reopened`). Only how they read changed. Nothing
  stored, and no API, changed.
- **A light theme, like the tools designers use.** The canvas is a neutral grey. The panels
  are white. One blue marks what is selected and what the reviewer can act on.

### Not built, and open
- Replies that are not reopens. A thread is still the mark's events (D3).
- @mentions, unread markers and notifications.
- Clustering pins at a low zoom. Zoomed out, a frame shows its count instead (as before).
- Keys to move between comments. Neither tool's help page was found to document them.

## D21 · The preview: click through a round as the app (2026-11-30)

The owner asked for a view where a reviewer clicks through the app on its screenshots, as a
prototype in Figma is clicked through, with every variation of a screen to switch on and off
as a component catalogue shows them. Settings like the platform or the text size should stay on
as the reviewer moves through the app. They also wanted a way to go from any frame on the board
to its preview and back, and to comment from the preview.

A round has the pictures, but it did not have the links between them. So this decision has two
halves: capture records what a tap does, and the canvas plays it back.

### Capture: what each tap does
- **What can be tapped comes from the semantics tree**, the one screen readers use. Each node
  that offers a tap is a *hotspot*, with its rect and its label (`HotspotFinder`). Flutter gives
  a tap action to buttons, `InkWell`, `GestureDetector` with `onTap`, `ListTile`, chips and
  switches, and to an app's own widgets built on them. A disabled button offers none, which is
  what a user finds.
  - Rejected: matching widget types. That misses an app's own tappable widgets, and it lists a
    disabled button as if it worked.
- **A hotspot is where its tap is, which is not always its node's rect** (since 0.5.4). A
  card that merges its text and a button into one node is the whole card, and the tap is the
  button's: tapping the card's middle missed the button, and the tap read "stays here"
  (observed on an adopting app). So when the node's middle is not on the render object that
  carries its tap, the hotspot is that render object's rect, and that is where the tap lands.
  A node whose middle is on its tap keeps its own rect: a Material button's node is its
  48-pixel tap target, and its padding takes taps too. When the render object is out of view,
  the hotspot is the node's rect, never left out.
  - Rejected: calling the node's tap action instead of tapping. It skips the hit test, so a
    widget on top that takes the tap goes unseen, and the hotspot shown is still the card.
- **Each target is tapped in a fresh mount of its frame**, and the router says where the tap
  went (`FrameRenderer.follow`). It is recorded as a sealed `Lead`:
  - `LeadsTo(uri)`: the router moved;
  - `ChangesHere`: the router stayed, and the pixels or the app's recorded widgets changed (a
    dialog, a sheet, or the screen's own state). The widgets since 0.5.6: a row at the foot of
    the view that opens a part below it changes no pixel in view, and read "stays here"
    (observed on an adopting app). The recorded widgets include those laid out past the view;
    a part opened further than the scroll view lays out is still missed;
  - `StaysHere`: nothing drawn changed, and no recorded widget;
  - `LeadUnknown(reason)`: the tap threw, the frame did not open again, the target was past
    the limit, or the app threw as it was taken down after the tap (since 0.5.4; the reason
    keeps where the tap went).

  It is never a nullable uri. "Went nowhere" and "not found out" are different records
  (principle 1).
  - Rejected: reading the `Navigator`'s routes. A dialog pushes a route too, so a dialog would
    read as another screen.
- **A tap is explored once per screen, not once per frame** (`HotspotExplorer`). A hotspot's id
  is the app widget it is in (by where it is constructed, and its key) plus its index in that
  widget, so it is the same on every device, text scale and locale. Platform is part of the
  screen, because page transitions and adaptive widgets differ by platform.
- **At most 40 targets per frame are followed.** The rest are kept as `LeadUnknown` saying so,
  so a reviewer sees where the preview stops, and does not read it as rows that do nothing.
- **What the app throws as it is taken down is recorded, not left to fail the test** (since
  0.5.4). A `dispose` that throws is reported by Flutter while it finalizes the tree, after a
  render's scope has put flutter_test's handler back, so it failed the frame's test after its
  record was written as rendered: the first adopting app's round said "0 errors" while its test
  exited 1. `FrameRenderer.unmount` collects those errors and returns them. A frame's own
  takedown makes the frame an error ("taking the frame down threw: …"), and a takedown after a
  tap makes the tap `LeadUnknown`. Rejected: dropping them so the pack passes. A screen that
  throws as it goes is a defect a reviewer should see, and it is one in the app as well.
- **`FrameRecord.hotspots` is null for a round packed before 0.5.3.** The preview says so, and
  does not show an empty frame as one with nothing to tap.

### The canvas: playing it back
- **Getting in and out.** Every frame's caption has a play button. `P` opens the preview on the
  selected comment's frame, or else on the frame nearest the middle of the view when it is
  drawn large enough to comment on, or else on where the app starts: the frame of `/` as the
  app opens it, or the board's first frame when no screen is at `/` (since 0.5.14).
  - Rejected: the nearest frame at any zoom, which the preview opened on before 0.5.14. On the
    fitted board the middle is wherever the layout put it, and the first adopting app's
    reviewers opened the preview deep in a flow.

  A comment's thread has a button that opens its frame. "Board" or `Esc` goes back, and the
  board is centred on the frame the preview was showing, not the one it opened on.
- **The address is a link to what is shown** (since 0.5.4). The open preview is in the page's
  query, as `preview=<frame key>&round=<n>`, kept in step as the preview moves and removed
  when it closes. Every other parameter (`by`, `galley`) is kept. A link is followed once,
  when the round is first shown, and is said when it cannot be followed as written:
  - made in an earlier round: the same frame opens in the latest round, since a key names one
    frame in every round (D5), and a snackbar says which round the link was made in;
  - to a frame the round does not have, or not readable: the board, and a snackbar says why.
    Opening the board in silence would read as a link to the board.

  The address is replaced (`history.replaceState`, with the entry's state kept), not pushed.
  Flutter's web engine owns the history: it tags its entry through `history.state`, steps
  back past any entry it did not tag, and builds the addresses it writes from the live query,
  so the canvas's query survives the engine's writes (the engine's `history.dart` and
  `url_strategy.dart`, Flutter 3.50). Rejected: an entry per tap so the browser's back button
  steps through the preview. The engine would step past those entries. The preview's own Back
  does that. The page reads and writes the address through an interface (`PageAddress`), so it
  is tested without a browser.
- **Two tools, as on the board.** *Interact* (`V`) taps. *Comment* (`C`) pins a comment, using
  the same composer as the board (D20). The hotspot layer is left out while Comment is in hand,
  so a click lands on the frame. A pin is clickable over the hotspots.
- **Hotspots are hidden until they are wanted**, as Figma's prototypes show them. One is
  outlined under the cursor, its tooltip says what it does, and a click that hits nothing
  flashes them all. A toggle keeps them outlined. The tooltip names the hotspot on one line
  and says what it does on the next, at most 320 px wide (since 0.5.14).
- **A label is shown by its first line**, cut at 60 characters (`shortLabel`, since 0.5.14):
  in a thread, a tooltip, a column's heading, the preview's title and `galley tried`. A card
  or a section merges its children's semantics, so its label is every line in it, and the
  first adopting app's thread named a widget in fifteen lines. The label stored is whole:
  re-anchoring matches it.
- **A tap that does not move** says why: the screen it leads to was not rendered, it changes
  the screen in a way Galley did not capture, it does nothing visible, or it is unknown and
  why. Since 0.5.14 it is said in the notes above the frame, until the preview shows another
  frame (`PreviewSession.stayed`). Rejected: a snackbar, as before. It was laid over the
  bottom of the phone and gone in four seconds.
- **The notes above the frame never move it** (since 0.5.14). The frame is laid out below a
  band kept for notes whether there are any or not, and notes beyond the band scroll inside
  it. Before, a note pushed the frame down and shrank it as it came and went, so the phone
  jumped between two clicks and the second landed somewhere else.
- **Back** steps back through the taps. Choosing a variation is not a step.
- **Variations are in two groups.** The panel says which group each one is in:
  - *This screen*: its state (the scenario) and its variant. These belong to the screen. After
    a tap, the next screen keeps the state if it has it, and shows its own if not. Back brings
    the previous screen's state back with it.

    Since 0.5.10, the state it shows when it has not got the reviewer's is the one with the
    reviewer's device and other settings, and a banner says so: "This screen has no state
    member: shown in state guest." It is said until the reviewer chooses a state, steps back
    or moves on.
    - Rejected: saying nothing. On the first adopting app, every tab of the tab bar led to a
      screen rendered only in other states, and nothing on the screen said its state was not
      the one the reviewer was in.
    - Rejected: the screen's first state in the round, which the preview showed before 0.5.10.
      Where that state was rendered on one device only, it showed that device, though another
      state had the reviewer's.
  - *Everywhere*: device, platform, text size, theme and language. These stay on through every
    tap and every step back, and the group is marked with a globe and "Stays on as you click
    through the app."
- **A value that was not rendered for this screen is shown with the nearest frame, and the
  difference is said** in a banner over the frame, such as "This screen was not rendered with
  text size 2.0: shown with 1.0." The planner pairs settings rather than crossing them (D9), so
  some combinations do not exist. Which frame is nearest goes by the order of the axes: the
  screen's own axes first, then device, platform, text size, theme and language.
  - Rejected: greying out what was not rendered and refusing it. A reviewer who sets the
    platform to iOS should keep it on, and see iOS wherever it was rendered.
  - Rejected: hiding the difference. A frame shown for a value it does not have would be a
    claim that is not true.
- The navigator is a model with no widgets (`PreviewSession`), tested apart from the page.

### Not built, and open
- **Scrolling.** A frame is one viewport, with one tree that comments anchor to and are carried
  forward on (D4, D6). A frame that scrolls changes what a frame is, what a pin anchors to and
  how it is carried forward. That needs its own decision, and nothing here pretends to scroll.
- **What a tap that changes the screen shows.** Built since 0.5.11 (D23): a dialog or a sheet
  is captured as a frame of its own.
- **The determinism check compares what can be tapped, and not where a tap leads.** Since
  0.5.4, two renders whose targets differ (one only in one render, or a label or a place that
  changed) make the frame an error, as differing pixels do: the taps are followed on the first
  render's targets. Each tap is followed once, so a tap that leads to a different place each
  time is not caught.
- **A tap is assumed to lead to the same place on every device, text size, theme and
  language.** This is not checked. A button that leads elsewhere only in one language would show
  the first lead found.
- **Typing, long presses, drags and swipes.** Only taps are captured.

## D22 · Where reviewers tried to go: places tried, kept once each (2026-11-30)

The owner asked that, as reviewers click around in the preview, every place Galley had no link
to go to be logged, "deduped so clicking on it 50 times doesn't create 50 records". The log is
the owner's: it says where reviewers expected the app to go, which is the next round's list of
screens to render, or of taps to capture (D21's "what a tap that changes the screen shows").

- **What is a place tried.** A tap the preview does not follow:
  - a hotspot that leads to a screen the round did not render, or that changes the screen in
    place, or does nothing visible, or whose lead is not known. It is kept with the hotspot as
    the frame had it, lead and all (`TriedHotspot`);
  - a click on no hotspot. It is kept as the app widget under it, named as a hotspot's widget
    is, by where it is constructed and its key (`TriedWidget.at`), so the owner can find it in
    the code. When the recorder kept no location for the widget, the nearest one around it
    that has one names it. Under none it is `outside the app`, and on a frame whose widgets
    were not read it is "not known", never `outside the app` (principle 1).

  A tap the preview follows is not kept, and neither is a click with the Comment tool in hand,
  which places a comment.
  - Rejected: one kind with an optional hotspot. "Galley found a tap here and could not follow
    it" and "Galley found no tap here" are different findings, so `TriedPlace` is sealed, and a
    hotspot and a widget never name one place (a hotspot's id starts with its widget's).
- **One place is kept once per reviewer, per screen, per round** (`Tried.samePlace`). The
  screen, not the frame: a place's id is the same on every device, text size and state of its
  screen (D21), and a reviewer who switches device and taps the same button tried one place,
  not two. Another reviewer, screen or round is another place, so the owner sees how many
  reviewers expected the same thing, and whether a new round answered it. What is kept is the
  first try; nothing is counted.
  - Rejected: a count of taps. Fifty taps from one impatient reviewer are not fifty findings,
    and a counter is a row that is rewritten, which every store here avoids (nothing is
    erased).
- **Every layer keeps it once, by the same rule.** The core's `withTried` is the rule, and
  each galley applies it where it keeps rows:
  - a local galley adds to `.galley/tried.json` only when the place is new, and writes nothing
    otherwise;
  - a server keeps a row per place, with a unique index on round, screen, place and author.
    A repeat is refused as a conflict, and `ServerGalley.tried` treats that conflict as done
    only when the place then reads back as kept, so another conflict is not taken for a
    duplicate;
  - the canvas sends a place once (`CanvasModel.tried`). Fifty taps are one request, and a
    place still on its way is not sent again. A place refused is forgotten, so the next tap
    sends it again.
- **Checked as marks are.** A place is tried by a member, as themselves, on a frame of a
  finished round, and is at most `maxTriedLength` characters (`triedRefusal`). The server's
  hook judges it with the same rule (`TriedWrite`).
  - Rejected: checking the hotspot or widget against the frame's tree on the server. The
    server holds the round's frame keys and not its trees, which are only bytes there, and
    reading every tree to accept a log entry is a cost out of proportion. A forged place on a
    real frame says something false about where one member clicked, in a log only members
    read. The length limit bounds what one can write.
- **Nothing is kept before the reviewer says who they are** on `galley serve`. A place is kept
  as one reviewer's. Rejected: keeping it as nobody's, which would make every unnamed reviewer
  one.
- **Read with `galley tried`**, by round and screen in the order first tried, or `--json`. On
  `galley serve` it is `POST /api/tried` and `GET /api/tried` (D13).

### Not done
- **Whether a place was kept is not shown to the reviewer.** The snackbar says what the tap
  does, as before. A place that failed to be kept is sent again on the next tap, and is lost if
  there is none.
- **Places tried are not shown on the canvas.** The owner reads them with `galley tried`.
  Showing them over the frames, for the owner, is its own step.
- **A place is not carried forward to the next round** as marks are. A place tried in round 3
  is round 3's. Whether round 4 answered it is for the owner to read.

## D23 · The screen after a tap that changes it in place is a frame (2026-11-30)

The first adopting app's reviewers tapped a card, the preview said "this changes the screen in
place, Galley did not capture what it shows", and they could not see the sheet, menu or reveal
they were asked to review. Measured on its first round (155 frames): 114 such hotspots on 55
frames, from 82 distinct taps per screen, at most 9 on one frame. The design was put to its
owner before it was built, and four notes of theirs are answered below.

- **Each such tap's screen is a frame of its own.** Its key is its frame's key plus
  `after=<id>` (`FrameKey.afterAxis`). The id is the first 16 hex digits of the SHA-256 of the
  hotspot's id (`HotspotExplorer.afterOf`). The hash is needed because a hotspot's id has `:`,
  `/` and `#`, which a key's value cannot hold. The hotspot's lead names it
  (`ChangesHere.captured(after)`), and the frame's record holds the hotspot tapped
  (`FrameRecord.after`), so it reads "after tapping “Menu”". A record whose key and
  tap disagree is refused. The canvas reads the id from the lead and never derives it, so the
  hash lives in `galley` and the core stays pure.
  - Rejected: keeping only the image from the one frame that was explored. A tap's lead is
    explored once per screen (D21), and its image would show the wrong device, text size or
    language on every other frame.
  - Rejected: an image inside its frame rather than a frame. A mark on it would have no key to
    be carried forward on.
- **It is captured per frame, on that frame's axes, and rendered twice** (D4), as every frame
  is. The packer renders the frame as the app opens it (so the host's `mount` sees the usual
  frame), taps the hotspot at its middle, and settles as a frame does before the capture. A
  reveal that animates open is caught at its end, not halfway (the owner's note 3). A tap
  whose target is not there, or that throws, makes the frame an error naming it.
- **Its own taps are followed, one level (0.5.15).** Until 0.5.15 each one's lead was
  `LeadUnknown("not followed: …")`. The adopting app's reviewers then met a dialog whose
  "Don't skip" Galley said it did not know, and a flow that ended one tap deep. Each tap is now
  followed as D21 follows a screen's, once per screen after that tap
  (`HotspotExplorer.explore(after:)`): the frame is opened, the tap before is made again, and
  then this one. It leads to another uri (`LeadsTo`), changes nothing (`StaysHere`), changes
  the screen to what it was before the tap before (`GoesBack`, `{"same": "before"}`), or
  changes it to anything else (`ChangesHere`, not captured). "Before" and "nothing" are each
  judged by both the pixels and the widgets' shape, as `StaysHere` is.
  - Rejected: recording a tap that closes a dialog as `ChangesHere`. It is true, and it tells a
    reviewer nothing about where they are. The preview moves back to the frame captured
    before, and a reviewer can follow the flow both ways.
  - Measured on the adopting app's round 1 (270 records): its 115 after-frames are 83 screens
    after a tap, with 595 taps among them, at most 24 on one. The base screens have 313. Each
    follow is a mount, so a round follows about 2.9 times as many taps as it did. Measured by
    the app's owner on a later tree (307 frames, 132 after a tap; one run each, on one
    machine): the round took 510.7 s against 219.7 s on 0.5.14, so 877 follows cost 291 s,
    about 0.33 s each. Of the 877, which were all unknown before: 462 change the screen again
    (chains, not captured), 236 lead to a route, 98 change nothing and 81 go back. Its owner
    kept it on. `captureAfterTaps: false` turns this off along with the after-frames.
  - Until 0.5.16, chains were not captured: a tap on a screen after a tap that changes it
    again was a `ChangesHere` with no frame. They are now captured, to a depth the host sets
    (below).
- **A target is tapped where nothing covers it.** A dialog's barrier is a semantics node,
  "Dismiss", as large as the screen, and its middle is on the dialog. Tapped there, it read
  "changes nothing". `HotspotFinder` taps a target at its middle when a hit test there reaches
  the render object carrying its tap. Otherwise it uses the first of an 8 × 8 grid of points
  where one does (`TapTarget.at`). Measured: the barrier is on 36 of the adopting app's
  after-frames.
  - Not done: the hotspot is still drawn as the whole rect. In the preview, a click on the
    dialog's text, which a device ignores, is a tap on the barrier.
- **The host can turn it off** (`GalleyHost.captureAfterTaps`, on by default; the owner's note
  2). On that round it costs +114 frames (+74%). Off, a lead is a plain `ChangesHere`, and the
  canvas says what it shows was not captured, as before 0.5.11. A round planned that way plans
  no after-frames: the manifest's `planned` counts the after-frames captured, so a round is not
  short by frames it never meant to make.
  - Not done: a cap per screen, which the owner suggested as a maybe. On or off is enough for
    the one app using it, and a cap would have to choose which taps to leave out, a choice
    that deserves a reason we do not have yet.
- **The preview moves to it on the tap, and Back returns.** A note above the frame says it is
  the screen after tapping that hotspot. Choosing a variation keeps it where the round has it:
  the tap outranks every axis but the screen's own state and variant, so a reviewer looking at
  an open menu who picks another device sees the menu there, or on the nearest device that has
  it, with the difference said (D21). A state the tap was never captured in shows as itself. A
  tap to a uri, or a move to another screen, never lands on it. It is not a variation offered
  beside the frame: it is reached by tapping, as on the device.
- **On the board it is a column beside its screen's**, headed "after tapping" and the hotspot's
  label, or its id when the app gave it no label, so two unnamed taps are told apart.
  - Rejected: a caption on the tile, which would put a menu open beside the screen with it
    shut in one column, where they read as one state on two devices.
- **Every message about a tap names it** by its label (the owner's note 1): "Tapping “Size
  guide” changed nothing Galley could see." Before 0.5.11 each one said "this", which was
  correct only while the reviewer's cursor was still on it.

### A mark on it follows its tap when the tap's line moves (0.5.12)

A hotspot's id is where its widget is built (D21), so an edit above that line in the app's
source gives the tap a new id and the screen after it a new key. Observed on the adopting app:
its screen files are edited most days, so a mark on a sheet or a dialog would retire in most
rounds. The owner approved the rule before it was built, and added its second case.

- **A placement records the frame the mark is in and the tap it was last seen after**
  (`Carried.frame`, `Carried.tap`). The mark itself keeps the frame it was raised on, which the
  canvas compares against. A mark raised on a server does not record its tap: the tap is read
  from the round it was raised on (`tapsOf`), so the server stores no new column. A mark that
  is not found keeps the tap, so a later round can still find it.
- **When its frame is not in the round**, the screen it was tapped on is looked through for a
  tap at the same `Hotspot.site`: the id without its line and column, so the same file, key
  and position among that widget's taps.
  - exactly one with the same label: the mark moves to that tap's screen, and is re-anchored
    there as any mark is (D6);
  - otherwise exactly one at the site (the label changed too, or there is none): `Unplaced`,
    "one tap could be it: “<label>”", for a reviewer to confirm;
  - two or more: `Unplaced`, saying how many;
  - none, or the screen it was tapped on is gone: `Retired`, as before.
- **The canvas and the CLI show it where it is now**: the board pins it on its current frame,
  and the comparison shows the frame it was raised on beside the frame it is in.
- Rejected: placing the mark in every candidate's screen and taking the best match. Two taps
  that open one sheet would make that a coin toss, reported as Exact.
- Rejected: matching on the label alone, which two "Edit" buttons on one screen share.
- Rejected: keying the screen by its image, which every visual change moves.
- Rejected: storing the tap on the mark. A server stores a mark in columns, and that would be a
  schema change for a value its round already holds.
- Not done: confirming a "could be" in one click. A reviewer sees the reason on the mark and
  can mark the new screen again; the canvas has no action that accepts the candidate.

### Chains of taps, to a depth the host sets (0.5.16)

Of the 877 follows above, 462 change the screen again. On the adopting app's round at 0.5.15
(307 frames) that is 339 taps on 93 screens after a tap, each a sheet opened from a menu or a
choice made in a dialog that a reviewer can reach on the device and not in the preview.

- **The screen after a chain of taps is a frame**, keyed by its frame's key plus every tap's
  id in order, joined by `.`: `after=<id1>.<id2>` (`FrameKey.afterTap`, `FrameKey.taps`). A
  value of one id is the one-tap key of 0.5.11, so no older round changes. The hotspot's lead
  holds the whole value (`ChangesHere.captured`), as the one-tap lead does, so the record's
  check that key and tap agree, the preview's move and the board's columns read it unchanged.
  - Rejected: an axis per tap (`after`, `after2`, …). Every reader of a key would have to know
    how many there are, and a key's axes are sorted by name, so their order would be the
    names', not the taps'.
  - Rejected: hashing the chain into one id. A frame's key could not then say the frame one tap
    back, which going back and naming need.
- **The host sets the depth** (`GalleyHost.afterTapDepth`). It defaults to 1 while
  `captureAfterTaps` is on and 0 while it is off, so an app that changes nothing gets the round
  it got from 0.5.15. The explorer captures a `ChangesHere` only while the taps made are fewer
  than the depth, and the packer captures each one it finds and explores its screen, one tap
  further, until then (`HotspotExplorer.depth`). Past the depth a tap is a `ChangesHere` with
  no frame, said as before.
  - Rejected: a deeper default. On the adopting app depth 2 is estimated at about 550 more
    frames on 307, each rendered twice and its taps followed, and the cost of 0.5.15's one
    level (291 s more) was measured only after it shipped. The app's owner is asked to measure
    depth 2 before it is anyone's default.
    Measured there on 0.5.19 (one run each, on one machine): depth 1 made 909 of 909 frames
    in 1586 s, and depth 2 planned 1472, so depth 2 is +563 frames (+62%). Its run lost 317
    frames to flutter_test's time limit (D28), and its looks were 85% of exploring (D29). Its
    wall time on 0.5.20 is still to be measured, so the default stays 1.
    *Corrected on 0.5.20:* +563 was too low. An after-state is planned only once its tap is
    found, and that run lost frames before their taps were found. On 0.5.20 depth 2 made 3207
    of 3207 frames (385 opened cold, 2822 after a tap, 2298 of them after two) in 3536 s, with
    0 errors and 94 frozen. That is +2298 frames (+253%) on depth 1's 909, and 2.2 times its
    wall time, though depth 1 was measured on 0.5.19, before D29 made follows cheaper. The
    default stays 1.
  - Rejected: a budget of frames per round. The planner orders frames by screen, so a budget
    would capture the first screens deeply and the last not at all, and which ones would
    change with every new screen.
- **A tap that goes back goes one tap back** (`FrameKey.beforeTap`): from the sheet a menu
  opened, "Cancel" brings back the menu, not the screen as the app opens it. The explorer
  judges `GoesBack` against the screen before the last tap, and the preview moves to that
  frame.
- **The canvas names every tap, in order**: "after tapping “Menu”, then “Oat”", on the board's
  column and in the preview's note (`tapsName`). Each tap is named by the record of the frame
  it made, and by its id where the round lacks that frame, so a chain is never named shorter
  than it is.
- Not done: a mark on a chain's frame follows its own tap's move only (`_followTap`). If the
  tap before it moved too, the frame one tap back is not in the round and the mark is
  `Retired`.
- Not done: a tap that brings back the screen two taps back, not one, is a `ChangesHere`, and
  is captured as a frame of its own when the depth allows.

### Not done
- **Identical after-states from different taps are not merged** (the owner's note 4: only if
  keys stay stable). Two cards that open one sheet are two frames. Merging would key the frame
  by its pixels or by one of the taps, and either changes when the app does, so a mark on it
  would not be carried forward.
- **A mark follows its tap only on the screen it was tapped on** (above). A tap moved to
  another screen, or a screen whose own key changed, leaves the mark `Retired`.
- **A tap past the host's depth** is followed, and what it changes is not captured (above).
  Taps that lead to another screen get no after-frame: they land on a frame already.

## D24 · A mark can be pinned again (2026-11-30)

A mark whose widget a round cannot find is `Unplaced`, `Lost` or `Retired` (D6, D23). Before
0.5.13 a reviewer could only say what it was about in a new mark, which starts a new thread and
loses the one with the answers in it. The adopting app's owner agreed to the rules below before
they were built, and asked for the case of a retired mark in particular.

- **A pin is an event, `Repinned`, appended to the mark's history** (principle 2: nothing is
  erased). It holds the round, the frame, the widget's anchor and the pin on it. It changes no
  status: a pin answers nothing, so an open mark stays open and an answered one stays answered.
  - Rejected: rewriting the mark's frame and anchor. The mark would no longer say what it was
    raised on, and the compare (D16) shows exactly that.
  - Rejected: withdrawing the mark and raising a new one. That splits the thread from its
    answers.
- **Any member may pin a mark again, but only while it is not closed.** On a verified or
  withdrawn mark it is refused, in the words every refused event uses: "mark m1 is verified, and
  cannot be pinned again now". Anyone may pin because the mark is the galley's: the person who
  notices it is off the board is often not the person who raised it.
- **It is taken in the newest finished round only, on a frame that round has, and snapped to its
  tree** (`repinTarget`, `repinRefusal`). A mark is carried into the next round from its newest
  placement, so a pin in an older round would be overtaken as soon as it was written.
  - Each galley's `record` judges a repin against its own rounds. The server's judge calls one
    that names an older round **stale** (409, "reload"), because the canvas showed a round that has
    since been overtaken; anything else is invalid.
  - A pin's anchor is snapped as a new mark's is (`_pinIn`, shared with `raiseTarget`), so the two are
    refused for the same reasons in the same words.
- **The mark is placed from its newest pin unless a newer round placed it** (`placedNow`). Every
  galley lists its marks through it, so the canvas, `pull --json` and the next round's carry
  start from the same place. Round numbers are compared, never times: the packer's clock and the
  server's need not agree.
  - Rejected: a new placement file for the round. A round's placements are written once, when it
    is carried (D12), and a pin can come days later.
- **On the server, the place is a text column of JSON, `events.place`** (migration 0002), empty
  for every other event. The default fills the rows written before the migration. zonai 0.16.1
  still refuses a create that leaves out a defaulted column, so every writer sends it.
  - Rejected: four columns (round, frame, anchor, pin). Only one kind of event uses them, and
    the anchor is a nested object either way.
- **The canvas offers "Pin again" in the thread of a mark not drawn on the round shown and not
  closed.** It puts the Comment tool in hand. A click on a frame places the pin as a comment is
  placed, with the same choice of what is around the widget or inside it, and Enter pins it. Esc
  drops the pin, and a second Esc stops. The thread says "pinned it again in round N".
  - Rejected: a third tool in the toolbar for an act started from one comment, and rarely.

This answers D23's "confirming a 'could be' in one click" only in part. A reviewer pins the mark
on the candidate themself; nothing accepts the candidate for them.

### Not done
- **A pin can be overtaken by a push already under way.** A push computes the carry before it
  writes the round. A pin that lands in between is in the history, and the new round places the
  mark from where it was before the pin. The mark shows where the push left it, and the reviewer
  pins it again.
- **The compare draws older rounds at the newest pin's offset.** The pin is kept as the mark's
  `pinNow`, not per round, so in a round placed before a pin the dot can sit off the widget's
  centre by the difference between the two offsets. The widget's box is right.
- **A mark drawn in the wrong place cannot be pinned again.** "Pin again" is offered only on a
  mark the round shown does not draw; moving one that is drawn, from the compare, is not built.

## D25 · What is below the fold is a frame of its own: a page (2026-12-01)

A frame is one viewport (D4), and the adopting app's reviewers could not see what was below it:
a list's "Coming up", the foot of a profile. D21 left scrolling open because a frame that scrolls
changes what a frame is, what a pin anchors to and how a mark is carried forward. The app's
owner proposed the shape built here, an "overflow strip": the content below the fold captured
again, linked from the frame rather than scrolled into it.

- **The screen scrolled down a page is a frame**, keyed by its frame's key plus `scroll=<n>`,
  the number of pages down (`FrameKey.scrollAxis`, `FrameKey.page`, `FrameKey.onPage`). A frame
  with no `scroll` is page 0, so no older round changes. Each page is a viewport with its own
  pixels and tree, rendered twice (D4), and a pin on it anchors and is carried forward as on any
  frame. That keeps what a frame is.
  - Rejected: one tall image of the whole scroll. A frame would no longer be what a device
    shows, a pin's place would be in a coordinate space no device has, and an app bar or a
    button fixed to the view would be drawn once, at the top, where it is not.
  - Rejected: scrolling inside the canvas. The canvas has pixels, not the app; it could only
    scroll a tall image, which is the rejection above.
- **A page scrolls the screen's main scroll view by seven eighths of its height**, so a row cut
  by the fold is whole on the next page. The main scroll view is the vertical one that can scroll
  down, that a tap at its middle reaches (so not one under a dialog or in a hidden tab), and of
  those the one with the largest area in view, the first in the tree among equals. Each page is
  scrolled from the one before and settled, so a list that builds rows as they come into view
  grows as on the device, and the last page stops at the end of the content.
  - Rejected: a page of the whole height. A row cut by the fold would be half on each page and
    whole on neither.
  - Rejected: a horizontal or reversed scroll view, a carousel or a chat. Not built: "below" is
    the only direction a page goes.
- **Every frame records what is below its view** (`FrameRecord.below`, a `Below`): how many
  logical pixels the main scroll view has left, and whether the next page was captured. Read on
  every frame, captured or not, so a frame whose content goes on says so even when no page of it
  was captured (principle 1). A frame with no main scroll view, or one at its end, records 0.
  Null only in a round packed before 0.5.17, and on an error frame.
- **Taps are followed on a page, and the screen after one is a frame**: `scroll=1;after=<id>`
  is the screen scrolled down a page, then tapped. A page is scrolled before any tap, and only a
  screen as the app opens it has pages: a sheet that scrolls records what is below it, and no
  page of it is captured.
- **The host sets how many pages** (`GalleyHost.scrollPages`), 0 by default, so an app that
  changes nothing gets the round it got from 0.5.16. Each page costs what a frame costs: two
  renders and a follow of each of its taps. The adopting app's owner is asked to measure it
  before it is anyone's default, as D23 asked of the depth of taps.
- **The canvas draws the fold**: a strip at the foot of a frame with more below, "More below",
  which moves the preview to the next page, and one at the head of a page, "Back up". Both sit
  outside the phone, in room the preview keeps for them, so neither covers a pixel a reviewer
  could pin. The mouse wheel moves one page a gesture (`WheelPager`), and Page Down and Page Up
  move one page. Where the next page was not captured the strip says so, with how far the
  content goes on. On the board a page is a column beside its screen's, "scrolled down 1
  page". A page outranks every axis but the screen's state and variant, as a tap does (D23).
  - A page is reached, like the screen after a tap: it is never offered as a variation, and a
    link lands on page 0. Moving a page is not remembered for going back, so back leaves the
    screen, as the device's back does from a scrolled list.
    Rejected: a page per wheel delta. A trackpad flick sends dozens, and ran to the last page.

### Not done
- **A mark does not follow its widget from one page to another.** A widget that moves past the
  fold between rounds leaves its mark where its page's tree cannot find it: `Lost` or `Retired`,
  said, never moved silently.
- **Pages of a screen after a tap, of a horizontal list, and of a scroll view inside another**
  are not captured. Only their `Below` is recorded, for the main scroll view.
- **An app that scrolls on its own** (a list that jumps to today) is paged from where it settled,
  not from its top.

## D26 · A screen only a tap opens is captured after the tap (2026-12-01)

The adopting app's recipe review shows a draft the editor built in memory. Mounted at its uri
it has nothing to show, so its frame was an empty state no user sees, and the tap that reaches
it, "Review", led there. `arrive` (D2′) cannot fix that for one frame without scripting the
editor for every scenario, and the frame it gave would still be one draft, not the one the
reviewer just made. The app's owner proposed the shape built here, and chose the name.

- **The host names such a screen** (`GalleyHost.opensByTapOnly(Uri)`, false by default), and
  drops its uri from every scenario's screens. A tap that goes there, on a screen fewer than
  `afterTapDepth` taps deep, is captured as a change in place is (D23): the screen after the
  tap is a frame keyed by its frame's key plus the tap, `after=<id>`, and the lead names it
  (`LeadsTo.captured`). Its own taps are followed from there, to the depth.
  - Rejected: a list of uris. A screen whose uri carries an id (`/plans/42/review`) would be
    listed once per id; a question names it once, by its path.
  - Rejected: Galley refusing a uri a scenario declares when the host says only a tap opens it.
    The two declarations would then be a conflict for the app to settle, where one is enough;
    a uri left in a scenario is rendered as before, empty state and all.
- **A consumer asks the lead whether its screen after was captured** (`Lead.after`, null on
  every lead but a captured `ChangesHere` or `LeadsTo`), not which kind it is. The record's
  check that its key and tap agree, the preview's move, the packer's capture and the board's
  naming read it the same for both kinds, and carry-forward follows the tap's site and label as
  in D23, whatever the tap did.
  - Rejected: a third kind of lead. It would say what `LeadsTo` says, a tap to another uri,
    and every switch over leads would grow a case that does what another does.
- **The frame lands where the tap went.** The packer passes the uri of the last captured
  `LeadsTo` in the chain to the render (`FrameRenderer.render`'s `landsAt`), which checks the
  app landed there, and the record's `uri` is that screen's. A capture at any other uri is an
  error card, as a frame that lands elsewhere always is.
- **Back is one tap back across a navigation too.** A tap on the review that lands at the uri
  of the screen before the last tap, showing what it showed ("Edit", back to the draft), is a
  `GoesBack`, and the preview moves to that frame. One that lands there showing anything else
  ("Start over", a fresh draft after a strong one) `LeadsTo` that uri, as any tap to another
  screen does.

### Not done
- **A screen only a tap opens is not reached by a link.** The preview's screen list and a tap to
  its uri from elsewhere find no frame of it: only the tap that was captured shows it, said as a
  screen this round did not render.
- **Past the depth, a tap there is a `LeadsTo` not captured**, said as a screen not rendered.

## D27 · What a round's frames cost is measured (2026-12-01)

On the adopting app, capturing two taps deep (D23) turned a 26-minute round into one that had
done 32 of 385 cold opens after 30 minutes, and a single cold open took four to five minutes.
Its owner read that off test timestamps by hand, and suggested two remedies. Neither the
timestamps nor the remedies could say where the time went: the app's mounts, a screen that never
settles waited out again on every render through it, or the renders themselves. A remedy
chosen before that is known may cut the wrong cost, so the cost is measured first.

- **The renderer meters itself** (`CostMeter`, beside `FrameRenderer`): each render and each
  follow, the real time in `GalleyHost.mount`, each settle that ended, each that ran out the
  settle budget and froze the screen (a *freeze*), and each capture of the screen. A settle with
  tickers already stopped pumps once and is a settle, not a freeze. The packer takes the meter's
  totals before and after each frame, and keeps capture (two renders and the compare) apart from
  explore (following its taps).
- **The costs go in `costs.json`, beside the round, and in the summary.** One entry per kept frame,
  each with its wall time, renders, follows, and the time in mounts, settles, freezes and
  captures. What is left of the wall time went to taps, scrolls, layout and Galley's own reading.
  The summary says the round's total, the share spent waiting out frozen screens, and the five
  costliest frames.
  - Rejected: a figure per frame in its record. Wall time differs on every run, and a round is
    compared on its records, so every frame would read as changed on every visit. A stored round
    reads only the files its index lists, so `costs.json` is ignored by everything that compares.
- **Measured here, before choosing a remedy:** on a plain screen with a spinner, one freeze costs
  about 11 ms warm (about 100 pumps of 100 ms of fake time, each paying semantics, compositing,
  painting and layout). That is far too little to make a four-minute cold open by itself, so the
  app's own costs per pump, or its mounts, must be most of it. The figures from the app decide.
- **Remedies rejected while the costs are unknown:**
  - **Not following taps on a frozen frame.** It would leave every lead there unknown, and an
    unknown is never nothing; a frozen screen's taps are as much the app as any other.
  - **A shorter settle budget.** A screen that settles in 9 s would freeze instead, and its pixels
    would change.
  - **Doubling the step as the wait goes on** (about 17 times fewer pumps). Fake time would jump
    over an app's own timers (a toast hiding at 3 s), so a frame that settles today could change.

### Not done
- **No remedy yet.** One is chosen from the adopting app's `costs.json`, and recorded here.
  The first one chosen from it is D29: looks were 85% of exploring.
- **The costs are wall time on whatever else the machine was doing.** The freeze share is a
  ratio, so it says more under load than the seconds do; neither is a benchmark.
- **The canvas does not show costs.** They are for whoever packs the round, not for reviewers.

## D28 · A frame's test has no time limit, and a capture that throws is an error frame (2026-12-01)

On the adopting app, a round two taps deep planned 1472 frames and wrote 1155, and its summary
said 0 errors. One cold open, with 93 frames captured beneath it, took 594 s. That crossed
flutter_test's default limit of ten minutes per test
(`AutomatedTestWidgetsFlutterBinding.defaultTestTimeout`). The test was failed in the middle of
a pump. Every test after it then failed with "Guarded function conflict", because the timed-out
test still held the binding. 317 frames went missing, and nothing in the round said why.

- **Each frame's test runs with `timeout: Timeout.none`.** How long a frame takes depends on how
  deep a round goes (D23), how far down (D25) and what the app does when it mounts. Galley
  cannot know any of that, so it does not guess a limit.
  - Rejected: a limit scaled by depth and pages. Any figure is a guess about an app Galley has
    not seen, and crossing it loses the frame *and every frame after it*. A frame that is slow
    is still a frame.
- **A capture that throws is kept as an error frame.** Its landing is unknown ("capturing it
  threw"), and its errors say what threw. If taking the frame down also threw, the errors say
  that too. The frames after it are then captured as usual. Before this, the exception failed
  the test, and the frame was simply absent.
  - Rejected: rethrowing after recording. The failed test is still reported, but a later test
    can trip over the state the throw left behind. Unmounting first, then recording, gives
    every later frame a clean binding. The test is still failed (the child exits non-zero),
    and the count of failed tests equals the error frames.
- **Proven on a small round** (`test/e2e/threw_round.dart`): its default limit is 1 ms, and its
  host throws for one screen. The round writes 6 of 6 planned frames, 2 of them errors.
  Without `Timeout.none`, 3 of 4 frames are written, with TimeoutExceptions. Without the error
  frame, 4 of 6 frames are written and the round says 0 errors. Both mutations are caught.
- **Measured on the adopting app on 0.5.20:** the round two taps deep wrote 3207 of 3207
  planned frames with 0 errors. On 0.5.19 it wrote 1155 of 1472.

### Not done
- **A real hang is not caught.** A pump that never returns hangs the pack, and the round
  stops. A hang now looks like a hang, instead of a limit that cut off a slow frame.
- **A thrown frame has no entry in `costs.json`.** Its costs up to the throw are lost.
- **The canvas does not show `missing`.** The manifest counts frames planned but not written,
  and only the summary says it.

## D29 · A follow compares a screen's pixels, not their PNG and hash (2026-12-01)

The adopting app's `costs.json` (D27) settled where the time went in a round two taps deep.
Exploring took 5383 s, and 4558 s of that (85%) was spent capturing screens to compare. Mounts
took 46 s and freezes 6 s. Each tap that is followed captures the screen before and after it, and
often again to see whether the screen moved. Each capture encoded a PNG and hashed it.

- **Measured on a 1080×2400 screen, per capture:** drawing the image took 1.8 ms, encoding the
  PNG 43.7 ms, reading the raw pixels 0.5 ms, and the sha256 of the PNG 64.3 ms. Recording the
  widget tree took 1.8 ms. So the PNG and its hash were about 108 ms of about 112 ms.
- **A follow now compares raw pixels** (`ScreenPixels`, in `capture.dart`). It holds the size
  and the RGBA bytes, and two are the same when their sizes and every byte match. The compare
  runs four bytes at a time when it can. Measured: 2.9 ms to capture and 1.7 ms to compare.
- **The result is identical, not approximate.** Equal bytes imply equal PNGs and equal hashes.
  A compare of bytes is also stricter than a compare of hashes, which can collide. A kept frame
  still writes its PNG and hash, as before; only what a follow compares changed.
  - Rejected: a faster hash of the PNG. Encoding the PNG is half the cost, and a hash is still
    a summary.
  - Rejected: comparing the widget tree alone. A tap that only changes a colour changes no widget
    the tree records. The toy app's shade screen proves it: with the pixels ignored, its tap reads
    as doing nothing.
- **Measured on the adopting app on 0.5.20**, in the round two taps deep: 20374 follows, and
  looks took 1222 s of exploring's 2609 s (47%), about 60 ms a follow. On 0.5.19 they took
  4558 s of 5383 s (85%), about 394 ms a follow, so a follow's looks are about 6.5 times
  cheaper.

### Not done
- **What is left of a look's 60 ms is not broken down.** The toy's screen measured 4.6 ms. The
  app's screens are larger trees, and each look also records the tree, but nobody has measured
  which part costs the rest.
- **The two renders of a kept frame (D4) still encode and hash.** They are what is stored, and
  they are about 2% of the time.

## D30 · On a page, a tap's lead is kept per device, text scale and language (2026-12-01)

On the adopting app, a round one page below the fold (D25) had 18 errors, and a round two pages
below had 19. Every one was a frame after a tap on a page, on its smallest phone at its largest
text. Each said "expected <the page's uri>, landed at <another>". The other uri was always where
the tapped row's label pointed ("Add another bag" landed at the screen for adding a bag). So the
render was right, and the lead that sent it there was wrong: the tap was explored as a change in
place, and it was not one.

- **The lead was another row's.** A tap is explored once per screen and kept by the target's id
  (D21), across the device, text scale, brightness and language, which a tap is assumed not to
  depend on. An id numbers the targets from one place in the source that are in view (`#0`,
  `#1`). As the app opens, the view starts at the top on every device, so `#1` is the same row
  on each. A page is scrolled by a share of the view's own height, so how far down it reaches
  depends on the device, the text scale and the language. There, one id is another row on each,
  and the smallest phone at the largest text, with the fewest rows in view, differs most.
- **On a page, a lead is kept per device, text scale and language** (`HotspotExplorer.screenOf`),
  and shared only across brightness, which changes colours, not what is in view. As the app
  opens, it is shared as before.
- **Reproduced in the toy app** (`DoorRowsScreen`): sixty rows, each a button from one place in
  the source going to a uri of its own. Explored on page 1 on a phone and then on a small phone
  at text scale 2, row 12 on the small phone was given row 13's lead. It is now followed there,
  and every row on both leads to its own uri.
  - Rejected: keying a lead by the target's label as well. Two rows can share a label ("Edit" on
    each card) and lead to different places.
  - Rejected: numbering targets from the top of the list instead of the view. A lazy list has
    not built the rows above the view, so there is no top to count from.

### Not done
- **The cost.** A page's taps are now followed once for each device, text scale and language,
  where they were followed once for all. On the adopting app's round one page down, its 305
  pages and their 475 frames after a tap are explored per device. To be measured.
  *Measured on 0.5.20*, one page down: 1673 of 1673 frames with 0 errors on pages (18 on
  0.5.19), 7491 follows, and 1286 s in all, against 3111 s on 0.5.19. D29 landed in the same
  release and cut every look, so this release is faster overall, and D30's own cost cannot be
  separated from it: 0.5.19's follows were not counted.
- **A frame after a tap on a page is keyed by the tap's id**, so the frames for one id are
  frames after different rows on different devices. Each is right for its own device, and a mark
  carries forward on its own key. Comparing them side by side across devices compares different
  rows.

## D31 · What a tap's handler throws after an await is the render's error (2026-12-02)

On the adopting app, a round one page down on 0.5.20 recorded 0 errors while the CLI said a test
had failed that the round did not record. The test was a frame whose "Join" starts a flow: its
handler awaits the flow, and the flow threw. That throw comes out of no call Galley made, so no
`catch` of Galley's sees it. It is uncaught in the zone the handler was called in, the test's.
flutter_test's zone reports it to `FlutterError.onError` and asserts that its own handler took
it. During a follow the handler is Galley's (each render or follow collects Flutter's errors
for its error card), so the assertion failed and failed the test, and the round said nothing.
It is the class D28 closed for a throw out of Galley's own calls: an error that the round reads
as none.

- **A render or follow runs in a zone of its own** (`FrameRenderer._scoped`), whose uncaught
  errors are its errors, as Flutter's are. A follow whose tap throws after an await is an
  unknown saying "tapping it threw" and what. A frame after that tap is an error frame.
  - Measured on the adopting app, on 0.5.21, one page down at depth 1: 1673 of 1673 frames, no
    failed test, and no stray. The tap that failed the test on 0.5.20 is now an unknown naming
    the provider its flow could not find. The zone found four more that 0.5.20 had hidden: leads
    on another screen whose taps read a provider that threw while it was built. Both were gaps in
    the app's test host, not in the app or Galley, and five leads that were read as nothing are
    now unknowns that say why.
  - Rejected: putting flutter_test's handler back while the app runs. It fails the test at the
    first error, which is what collecting them exists to prevent.
  - The zone handles its own errors, and an error does not cross out of such a zone: a future
    failing in it would never complete outside. So the body's own throw is caught inside and
    rethrown outside, and what Galley throws for its own misuse still reaches the caller.
- **An error from that zone after the render or follow is over is a stray**
  (`FrameRenderer.takeStrays`): a timer the app started there that fired later, in the settle
  of another render. It is not the later render's, which did not cause it, and the record of
  the one that started it is already made. The packer names each stray and fails the frame's
  test. The CLI then says a test failed that the round does not record, and the log says why.
- **Reproduced in the toy app.** `AwaitScreen`'s "Join" throws after an await. Before the fix
  its follow and the frame after it each failed their test on flutter_test's assertion, as on
  the adopting app. `LateThrowScreen` throws five seconds after a tap, on a screen whose spinner
  makes each settle run out its budget, so the next follow's settle fires it. In
  `test/e2e/threw_round.dart` that frame's test fails naming the stray, and its records are not
  errors. Three mutations are caught: collecting nothing in the zone, collecting a stray into
  the scope that has ended, and the packer not taking strays.

### Not done
- **A stray is not in the round.** No record holds it, so the canvas does not show it, and only
  the test's failure and the CLI say it. A record cannot honestly hold it: the follow it came
  from is part of a frame already recorded, and the tap's lead was what it was when followed.
- **An error reported through `FlutterError.onError` after its render is over** (a late
  `setState` that throws in a build) is taken by whichever render is running then, or by
  flutter_test outside one. Only an uncaught throw knows its zone.
- **A timer still pending when the frame's test ends** is flutter_test's to report ("A Timer is
  still pending"), and it fails the test as before.

## D32 · A round's rows cost the same at any size, and a row already there is stale (2026-12-02)

On the adopting app, a round of 2730 files was pushed on 0.5.21. Its rows go 100 to a request
(D27's batching), and the later requests outlasted the front door's 30 seconds: answered 504,
though zonai went on and wrote them. The push stopped. Its resume listed the round's rows while
the last of those requests was still being written, sent them again, and was refused: "the round
already has" a path. A resume a minute later landed it, 909 of 909 frames with both marks
carried exact. The cause was the server's, and so was the cost.

- **A row's facts are read for that row, not the round's.** The files hook gathered every path
  the round had (`GalleyFacts.paths`) for each row it judged, and the judge read the round's
  manifest afresh for each. So a request's cost grew with every row before it, and a round's
  with the square of its size. Measured served on a laptop, 2730 files: 1.4 s for the first
  hundred, 4.6 s at 2500, about 80 s in all.
  - Whether the round has the path is one read through the `files_round_path` index
    (`GalleyFacts.filed`, `FileWrite.filed`): flat at 1.4 s a hundred.
  - The round's row is kept for the files of its push (`GalleyFacts.round`, the four newest
    asked). No rule lets a round be updated, and its finish is a row of its own, read for each
    write, so a row kept is the row stored: 0.7 s.
  - The judge reads a manifest list once and keeps what it read for that list
    (`judge.dart`, `_manifest`, an `Expando` on the list), as the kept row hands it the same
    list each time: 0.42 s a hundred, 11.6 s for the 2730. A round of 300 files took 356 ms.
  - Measured on the adopting app's server, on 0.5.22 (an arm64 host with one vCPU): a fresh
    round of the same 2730 files landed in one push, with no resume, no 504 and no 409. Its 28
    requests of rows were flat, from 13.3 s for the first to 13.7 s for the 27th (max 14.4 s), so
    the cost no longer grows with the round. But each row cost about 135 ms, 30 times the laptop's
    figure, and the rows took 371 s of the 395 s upload. The bytes were nearly all stored from
    earlier rounds already, and their 2728 checks took 38 s.
- **The files' rule keeps the round too** (0.5.23). zonai 0.16.1 asks a create's row rule
  twice for each row, once before the write and again as it builds it (`parts/create.dart`,
  `_createMany` and `_createManyOperation`), and the rule read the round each time to check it
  is of the row's galley (`isOfGalley`). It now asks `GalleyFacts.keptRound`, the row the hook
  keeps, which is null for a round that is not there. Measured served on a laptop, the same
  2730 files: 72 ms a hundred, flat, and 1.96 s in all, against 0.42 s and 11.6 s. A file
  naming a round of another galley, or a round that is not there, is still refused (403), and
  `served_test.dart` catches a rule that checks only that the round is there, and one that
  throws for a missing round.
  - The other rules that check a round's galley (marks, tries, finishes) still read it: each
    writes one row a request.
  - Measured on the adopting app's server, on 0.5.23 (the same one-vCPU host): round 10's
    2730 rows landed in one push in 28 requests with a median of 0.455 s and a max of 0.658 s, 30
    times faster than 0.5.22's 13.5 s. The rows took 12.9 s, against 371 s, and the upload took
    37.9 s, against 395 s. The host gained more than the laptop did: a row now costs it about
    4.5 ms, against 135 ms.
  - Rejected: a longer wait at the front door, and smaller requests. Both leave each row's cost
    growing with the round, so a larger round meets the wait again. Rejected: the server reading
    the manifest into a map before the judge is asked. It would put the judge's reading of what
    a client wrote in the hook, a second reader of it that no test keeps equal to the first
    (D15).
- **A row the round already has is stale, not refused** (`Stale`, a 409). The writer's list of
  the round's rows is out of date, which reading it again mends. So a push refused as a
  conflict while it writes rows lists them again and sends only the rest
  (`RoundPush._addRows`), three times at most (`RoundPush.addTries`): rows that keep landing
  are another push writing the round, which no number of reads outruns. A request of rows lands
  whole or not at all, so what the second list lacks was not written.
  - Rejected: taking "already" as done. It would read the server's words as the row's, and take
    a row of other bytes at that path for this one.
  - Tested in `round_push_test.dart`: two rows land between the push's list and its write, and
    the push writes the rest once each and finishes. Rows that land at every try stop it after
    three. Three mutations are caught: rethrowing every refusal, trying without a bound, and
    the memory server refusing a stored row as invalid. The judge's two tests of the kept
    manifest catch a cache shared by every list.

### 0.6.1: a galley's rounds are read one to a page
On the adopting app, the sixteenth round could not be finished. The finish's hook read the
galley's rounds, every row with its frames and manifest, 500 to a page, and the sixteen came to
18 MB. zonai hands a page to the hook's worker in one message and refuses one over 16 MiB
(`IpcCodec.maxPayloadBytes` in zonai_schema). The worker failed, zonai answered 503, and the
client was told the server was busy. Raising a mark, answering one and saving a visit read the
same rows, and would have failed too.

- **A round's row is read alone** (`ServerReads._pages`). It holds frames and a manifest, bounded
  only by the message its create came in, so one row is all that surely fits. The other tables'
  rows are small and bounded, and stay 500 to a page.
  - Rejected: a page of a few rounds, which a round of long paths outgrows. Also rejected:
    reading rounds by number, which `get.many` cannot order or cut to columns.
  - Tested served in `store_served_test.dart`: five rounds of 3800 frames each are pushed and
    finished, and a mark, an answer and a visit are written against them. Before the change,
    this test failed with zonai's own words.
- **A worker that failed is said as failing, not busy** (`ZonaiRefusals.ofStatus`). zonai
  answers 503 both for a full queue and for `"<NAME> worker failed: <why>"`. The latter is now
  refused as the server failing, in zonai's words, so whoever reads it looks at the server's log
  instead of waiting. The retry is kept, as a worker that failed once may answer the next time.
  Rejected: reading every 503 as a failure, since a server that is only busy is not failing.
  Two mutants are caught: never matching, and matching every 503 with words.

### 0.6.2: the hooks read a galley's rounds by number alone
A mark, an answer, a visit, a verdict and a finish each read every round of the galley, whole,
for nothing but each round's id and number. So the cost of each write grew by a round's frames
and manifest with every round pushed, about a megabyte a round on the adopting app.

- **The round heads are a view** (`round_heads_operations.dart`, zonai_schema's
  `ViewOperations`): each round's id, galley and number, selected from `rounds`. No table is
  made for it, since its declaration is under `operationsPath`, where the migration generator
  never looks. `GalleyFacts.rounds` reads it, and the one round read whole is the newest
  finished, by its id, for an event's judge.
  - Rejected: a `number` copied onto each finish. A finish written before it would lack one,
    and a client would have to be trusted to write it rightly.
- **Only the server reads it.** Its table rules and its row rules each refuse anyone but an
  admin, which the server's own reads are. A member reads `rounds`, under its scope.
- **Tested served.**
  - The view's numbers bear the load: reading each a round lower fails ten served tests.
  - Refusing the server its list of the view fails the store's served tests.
  - The owner and both reviewers are refused the view (403 each). Opening both rules makes it
    200; opening either one alone does not, since the other still refuses.
  - The galley of 0.6.1's test, five rounds of 3800 frames, is marked, answered and visited with
    0.6.1's paging taken out. The paging stays, for a read of many rounds added later.

### Not done
- **Each layer of the view's refusal is not tested alone.** The test sees a leak only once both
  are opened.
- **The kept round rows are tested only served** (`served_test.dart`), not on their own.
- **The writer's seats are still read for each asking** (`Seats.of`, twice a row). An owner's
  seat is never revoked, so a kept "owns it" would stay true. It is not kept: on the host, all
  of a round's row requests now take 13 s of a 38 s upload.
- **Whether a file's bytes are stored is asked once a file** (`hasBytes`, a HEAD). On round 10
  that was 2728 HEADs at a median of 12 ms, 35.8 s summed, most of what is left of the upload.
  Asking for many hashes at once would cost less, and is not built.
- **A request still reads its manifest once**, so its first row costs what the round's size
  does. It is once a request, not once a row.
- **The race is not reproduced served.** The memory server models the 409, and ZonaiStore reads
  a 409 as a conflict (`zonai_refusals.dart`), but no served test lands a request under a push's
  list.

## D33 · A round names the feature it was pushed for (2026-12-03)

A team that ships a feature at a time reviews a feature at a time: its rounds, the marks raised
on them, and the pull request and ticket where its work is tracked. Until now a round said only
its number and its commit, so the owner sorted the marks by memory.

- **`--feature` on `pack` and `push`, with `--pr`, `--ticket` and `--branch`.** The CLI writes
  them as the round's `feature.json` (`RoundFeature`), beside `round.json`, once the galley test
  has finished, and a push sends it with the round's other files. The server takes it as it
  takes any file the manifest lists, so naming a round needs no server change.
  - Rejected: putting it in `round.json`. That file holds what the packer read for itself
    (D11), and is written by the app's pinned `galley` package; a feature is what a person
    said, and an app on an older package can name its rounds too. Rejected: passing it to the
    packer as a `--dart-define`, for the same reason.
  - A link is kept as given, a URL or `#12` or `SHOP-88`. Rejected: requiring URLs. Galley
    cannot tell a tracker's key from a typo either way, and a key is what a team says aloud.
  - A link without `--feature`, a blank value, or one of more than one line is refused before
    the galley test runs, which takes minutes. A blank is refused rather than dropped: a script
    that passed an empty variable has a bug, and the round should not record less than it was
    given.
  - `push --resume` refuses `--feature`. The push may have begun on the server, with the
    manifest that lists the feature the render was named for, and a resume finishes that push.
- **A round with no `feature.json` names no feature.** That is a fact, not an unknown: naming
  one is the pusher's choice, and every round before 0.5.24 named none. A `feature.json` that
  does not read is refused, never taken for none (`StoredRound.read`).
- **`pull --feature <name>` lists the marks raised on a round of that feature**
  (`workItems(feature:)`, shared by every galley). A mark belongs to the feature whose round
  the reviewer was looking at when they raised it, wherever it has been carried since.
  Rejected: the feature of the round it was last placed in, which would move every open mark to
  whichever feature was pushed last. A mark whose round of raising is not recorded (a mark
  file written by hand) may be of any feature: it is listed apart, in `feature_unknown` and as
  "may be of feature", never dropped unseen.
- **The canvas names the feature** at the head of its panel, under the round (D35).

Tested: `feature_test.dart` and `stored_round_test.dart` in the core; `workItems` filtered by a
feature, with the population and the mark it cannot place (`galley_test.dart`); `pack`, `pull`
and their refusals (`cli_test.dart`); a push that stops and is resumed with its feature, read
back from the server by `pull --feature` (`linked_test.dart`); and the summary
(`canvas_widget_test.dart`). Mutations caught: the filter that keeps every mark, the unknown
mark kept or not listed, the JSON without the feature, the CLI writing no `feature.json` from
`pack` or from `push`, a resume that takes `--feature`, a link without a name taken, `pull`
ignoring `--feature`, and the "may be of feature" line left out.

### Not done
- **A ticket is text.** A pull request given as a web address is linked (D35); a key names no
  URL until a galley knows its tracker.
- **The feature's own view** (its rounds, compared with the last approved one, by D29's
  pixels) builds on this and on approval per round (D34, built since), and is not built yet.

## D34 · A round is approved by its reviewers' verdicts (2026-12-03)

Every mark on a round can be resolved and the round still not be what the designers wanted;
or three marks can be open and the round good enough to ship. Until now nothing said which:
an agent reading `pull` saw "no open marks" and could not tell "approved" from "nobody has
looked". A reviewer now says it of the whole round, and a galley adds it up.

- **A verdict is a reviewer's word on one round: approved, or changes asked, with an optional
  note** (`RoundVerdict`, galley_core's `verdict.dart`). It is never changed or removed: a
  reviewer who changes their mind gives another, and their newest on a round is the one that
  counts. Rejected: one verdict per reviewer and round, replaced in place, which would lose
  that a round was approved and then not (nothing is erased).
- **A round is approved when at least one reviewer's newest verdict on it approves it and none
  asks for changes** (`Approvals`). Rejected: every reviewer must approve. A galley on one
  machine does not know who its reviewers are (a name is whatever was typed), so "every" would
  mean every name that happened to give a verdict, and one more name would unapprove a round
  nobody objected to. Rejected too: the newest verdict whoever gave it, which lets one
  reviewer's approval overrule another's request for changes.
- **A verdict is given only on the newest finished round, and is not carried forward.** (D40
  widens it: on the newest of the round's feature, too.) A round
  is what was rendered from one commit; approving it approves that commit's frames and nothing
  pushed since. A round pushed after a verdict has none until a reviewer gives one, and
  `newestApproved` names the last round that has one. A verdict on a round a newer one has
  replaced is a conflict (409), not a malformed request: the reviewer was right when they
  loaded the canvas. Rejected: approval per flow or per frame. A flow is one axis of a round,
  and approving part of a commit's frames leaves "is this build done?" unanswered, which is
  the question being asked; a frame that needs more work is a mark.
- **How many marks were unresolved when a verdict was given is worked out at read time**
  (`unresolvedWhen`), from the marks' histories by the galley's own clock (D13): raised by then,
  and neither verified nor withdrawn by then (`Mark.statusAt`). Rejected: a count stored on the
  verdict, which the client would compute and a server could not check. The histories are never
  changed, so the count reads the same every time.
- **On a server, only a reviewer gives a verdict.** The owner pushed the round, and whoever
  pushed it does not approve it; the judge refuses the owner and a member signing as someone
  else (`RoundVerdictWrite`). On `galley serve` everyone on the machine is the owner, so a name
  is all there is, as for a mark. The canvas offers the buttons to everyone who has named
  themselves, and the owner on a server is refused in the server's words. Rejected: hiding them
  from the owner, which the canvas cannot do without asking the server who it is first.
- **The canvas says it where a reviewer lands**, above the panel's tabs (`VerdictBar`): whether
  the round shown is approved, each reviewer's newest verdict on it with how many marks were
  unresolved then, and the newest approved round when it is another. Approve and Ask for changes
  take two steps, the choice then a note and the send, with how many marks are unresolved said
  beside the note. An approval with marks still open is allowed: the reviewer may judge them
  minor, but they do so knowing it. Verdicts are read after the round, apart from it, so a
  galley that cannot say still shows its round and says why.
- **`galley status` says it to the owner and to an agent**: the newest round and whether it is
  approved, each reviewer's newest verdict, the newest approved round, and how many marks are
  unresolved, with `--json` for an agent (`galleyStatus`). A mark that does not read is listed
  apart and counted in none.
- Locally the verdicts are `.galley/verdicts.json`, appended to. On zonai they are the
  `verdicts` table, which members read and nobody changes or deletes (migration 0003).

Tested: `verdict_test.dart` and `galley_test.dart` in the core (the population of mixes of two
reviewers' verdicts, a tie at one time past Dart's stable sort, the marks unresolved on each
side of a verdict's time); the judge's population of refusals, stale included
(`judge_test.dart`); `ServerGalley`, the memory server, and both zonai suites, the owner and a
forged writer refused over HTTP; `LocalGalley`, `galley serve`'s routes and `galley status`
(`local_galley_test.dart`, `galley_server_test.dart`, `cli_test.dart`); and the canvas's model,
its client and the bar (`canvas_model_test.dart`, `served_galley_test.dart`,
`canvas_widget_test.dart`). Mutations caught (34): among them the by-time sort and its tie-break,
the changes-asked rule, newest approved, a mark raised after the verdict counted, the newest-round
check, the judge's role, stale and unfinished checks, the conflict mapping, the order kept, the
galley's clock, the canvas re-reading after a verdict, a review read for a replaced round said,
a review not read taken for none, the note kept on a refusal, and the headline's rule.

### 0.5.29: the owner is told they give no verdict
The canvas offered the galley's owner *Approve* and *Ask for changes*, and the server refused
either with a 403 (`judge.dart`: only a reviewer of the galley gives a verdict). The first
adopting team's owner met that refusal. The canvas now knows who signed in owns the galley
(`SignedIn.owns`, from the member's role on entry) and says, in the bar, that they give no
verdict and that its reviewers approve the round or ask for changes. Hiding the two actions
without a word was rejected: the owner would look for them and not know why they were gone.
On `galley serve` everyone is a reviewer, as before. Proved by `canvas_widget_test.dart` (the
owner offered neither action and told why, a reviewer both) and `server_entry_test.dart` (each
role signs in owning or not); mutations caught (2): the bar's rule, and the role not passed on
entry.

### Not done
- **A reviewer is whoever names themselves on `galley serve`.** That is the same trust as a
  mark there: one machine, its owner's.
- **The canvas does not show older rounds' verdicts beyond the newest approved.** `galley status
  --json` lists each reviewer's newest on any round. A feature's round is compared with the
  newest approved round before it in D37.
- **Approving does not lock anything.** A mark can still be raised on an approved round, and
  the round stays approved until someone asks for changes on it: the marks and the verdict say
  different things, and both are shown.

## D35 · A session is renewed while it is used, a feature no round names is refused, and the canvas fits a phone (2026-12-03)

Three things the first adopting team found in a day of use on 0.5.24 and 0.5.25.

- **A session lasts a day, so a client renews it once an hour** (`SignIn.renewAfter`). The
  server's token is good for 24 hours from when it was issued, not the 14 days assumed, and
  nothing renewed it: every sign-in ran out a day later, whatever was used, and the next push
  was refused. The CLI renews the kept session when it is an hour old, as it next uses it, and
  keeps the renewal; the canvas renews on each visit and every hour it stays open. A renewal
  replaces the token (the server revokes the one it renews), so the canvas's galley follows the
  session as it is when each request is made (`FollowingStore`), and a renewal another tab made
  reaches it. A server that no longer takes a session says so in one way, `SignIn.ranOut`, and
  every client reads it alike (`SignIn.isRanOut`): the CLI says to sign in again.
  - Rejected: renewing on every command, which replaces the token under every other command
    running at the time; renewing when the token is near its end, which needs a lifetime the
    sign-in does not say; and opening the galley again after a renewal, which drops what the
    canvas has read and the reviewer's place in it.
- **`pull --feature <name>` refuses a name no round was pushed for** (`FeatureAbsent`), and says
  what the rounds were pushed for. A typo and a feature with no marks waiting gave the same
  empty answer, so neither could be trusted. The rounds are read newest first and the reading
  stops at the first that names the feature, as one pushed lately is the likely one; a round
  whose `feature.json` does not read is listed, with why, as one that may have been pushed for
  it. Never "no round": an unknown is never nothing. A filtered pull also counts the marks it
  left out, of other features or of none (`of_other_features`), so its answer can be checked
  against the whole.
  - Rejected: reading every round's `feature.json` up front, which costs a request per round on
    a server for every pull, to answer what a round read already answers most of the time.
- **The canvas fits a phone, and the round and its feature are at the head of the panel**
  (`RoundHead`). In the toolbar a feature's name was cut to ten characters at 1,024 px, two
  features named alike looked the same, and the links did not show. On a 390 px phone the
  toolbar ran off the screen and the panel covered the board. Now the panel's head says the
  round, then the feature whole, wrapping, then its links; it stays above a comment's thread.
  A pull request given as an `http` or `https` address is a link, opened in a tab of its own
  (`PageAddress.openApart`), and labelled `PR #123` when the address ends in its number. Under
  720 px the toolbar is compact (no name, no zoom in and out, Preview as an icon, the reviewer
  as their avatar) and whatever still does not fit scrolls; the board and the panel take the
  screen in turn, switched from the toolbar, and opening a comment shows the panel, showing its
  frame the board. The board is kept, not painted, while the panel is shown, so the reviewer
  comes back to where they were. A zoom under half a percent reads `<1%`, not `0%`.
  - Rejected: the panel under the board on a phone, which leaves each half too short to use;
    and opening any link that parses as a URI, as `#12` and a `javascript:` address do.
- **A verdict the reviewer gave is shown as given**: its button says "You approved round 1",
  with a tick, and cannot be pressed. Pressable, it read as not yet given.

Tested: the renewal and its refusals in `linked_test.dart`, `server_entry_test.dart` and
`following_store_test.dart` (every store member, as the first session and as the renewed);
`FeatureAbsent`, its wording and the reads it stops after, in `galley_test.dart`; `pull`'s
refusal, with and without `--json`, and a round that does not read, in `cli_test.dart`; the
panel's head, the links, a phone's layout and the zoom in `canvas_widget_test.dart`. Mutations
caught include the read that stops, the rounds read in order, a refusal of the environment
rethrown, the left-out count, a non-web link opened, the label's number, the board left painted
under the panel, the panel not shown for a comment opened, the toolbar not scrolling, and `0%`.

### Not done
- **The status lists only the reviewers who have given a verdict.** One who has said nothing
  is not listed as owing one; that needs a galley to say who its reviewers are. Done in D36.
- **A session idle for more than a day still runs out.** Renewing needs a token that is still
  good, and the server's lifetime is its own.

### 0.5.31: every control in view on a phone, and the preview on one

The compact toolbar above was tested on the strip that held its tools, and the strip was in
view. Its tools were not: they needed 358 px, had 278 at 390, and scrolled, so Preview lay
under the panel switch with nothing to say the strip went on (observed by the first adopting
team on 0.5.29). "Whatever still does not fit scrolls" is retracted as the design for a phone;
it stays only as the fallback under 336 px.

- **The toolbar fits a 360 px phone**, the narrowest in common use: on a narrow screen it drops
  the zoom readout (a phone pinches, and Fit stays) and the rules between the groups, leaving
  five tools of 48 px beside the switch and the reviewer.
  - Rejected: smaller touch targets, under Material's 48 px.
- **The preview is laid out for a phone too.** It had the panel 360 px beside the frame on
  every screen, so on a phone the frame had no room and its bar ran 75 px past the edge. Under
  720 px the frame and the panel (the variations, or the comment open) are shown in turn, as
  on the canvas, switched from the bar. The bar there is the way back to the board, the step
  back, the screen's name, Interact, Comment and the switch; the outlines and the comments are
  switched from the panel's head, so the name keeps the room the controls leave. A thread's
  *Show here* shows the frame. Opening or closing the preview starts on the frame or the board,
  not on the panel the reviewer was last in.

Tested on each control, not on what holds them: at 360 and 390 px every tool of the canvas is
whole and clear of the switch and the reviewer, with nothing left to scroll to, and Preview
opens where it is drawn; at 360, 390 and 719 px every control of the preview's bar is whole,
in order, the name at least 80 px, and the switch at the bar's end
(`canvas_widget_test.dart`, `preview_widget_test.dart`). Mutations caught (7): the zoom kept
on a phone, the preview laid out wide, *Show here* leaving the panel up, the panel kept on
opening and on closing, the panel's switches gone, and the name's slot loose.

### 0.5.32: the preview's panel on a phone, worded for one
Two things the first adopting team found at 390 px on 0.5.31. The panel's footer told a phone
to press C, a key it does not have: where the panel is shown in place of the frame, it now says
tap, and names the comment button alone. Rejected: asking whether a keyboard is attached, which
a browser does not say; a narrow desktop window is told of the button alone, which still works
there, as C does. And the two switches at the head of the panel, for the outlines and the
comments, sat above "This screen" with no heading, so they read as part of it: they are headed
"On the frame". Tested in `preview_widget_test.dart`, each wording at its width and the heading
above the switches and the switches above "This screen"; mutations caught (3).

### 0.5.33: the open comment's pin, and a frame's count, answer a tap
Observed on the first adopter, at 390 px: from the inbox, a comment's "Show on board" showed its
frame with the comment still open, and a tap on its pin then did nothing. The panel opened only
when the open comment changed, and a tap on the pin of the one open changes nothing. Now the
model counts each comment asked open (`CanvasModel.opened`), the one open included, by a pin,
the list, a comment just posted or the next in the queue, and the panel opens for each.
Rejected: closing and reopening in `select`, which tells listeners of a closed thread first.

The red count beside a frame's device label also read as something to tap, and did nothing. It
now opens the frame's first comment still waiting, or its first when every one is closed.
Rejected: opening the panel's list of comments, which is one step back from the comment.

Tested in `canvas_widget_test.dart` (the phone group: the open comment's pin after "Show on
board", a reload that opens nothing, and the count, waiting and closed) and
`canvas_model_test.dart` (the count of comments opened, by `select`, a comment raised and the
queue). Mutations caught (7): opening only on a change, never counting, a raised or queued
comment uncounted, the count opening the first comment rather than the first waiting, a count
that does nothing, and one with every comment closed hidden.

## D36 · A galley says who its reviewers are, and status names the ones still to speak (2026-12-03)

`galley status` listed only the reviewers who had given a verdict (D35, Not done), so a round one
reviewer of three approved read as approved, with nothing to say two had not looked. An agent
deciding whether a build is done needs the ones who have said nothing too.

- **A galley says who may give a verdict, when it knows** (`Galley.reviewers`, a
  `Recorded<List<String>>` of aliases, sorted). On a server they are its members whose role is
  reviewer and who were not revoked. The owner is not one, as only a reviewer gives a verdict
  (D34); a revoked reviewer's verdicts stay, but nobody waits on them; someone invited who has
  not joined is not a member yet. A galley on this machine does not know, since a reviewer there
  is whatever name was typed, and says so with why: an empty list would read as "nobody is
  waited on". The same unknown reaches the canvas through `galley serve` (`GET /api/reviewers`).
- **Status lists every reviewer with their word on the newest round, or none**
  (`every_reviewer` in `--json`: `{"value": [{"by", "on_newest": {...} | null}]}`, or
  `{"unknown": why}`; `ReviewerOnNewest`). The text names each reviewer who has given no verdict
  on it, or says that who else reviews it is not known. It is added beside `on_newest` and
  `reviewers`, which are unchanged, so a reader of 0.5.25's JSON reads 0.5.27's.
  - Rejected: putting the silent reviewers into `reviewers` with a null verdict, which changes
    the shape a reader already takes; and a list of names with no verdict, which would need a
    second lookup to say who said what.
- **The rule for approved is D34's, unchanged**: one approval and no request for changes. Now
  that a server knows its reviewers, "every reviewer approves" could be checked there, but not on
  this machine, and a rule that means one thing on a server and another locally would make the
  same round approved in one place and not the other. Status shows who is still to speak, so
  "approved by one of three" is plain without changing what approved means.

Tested: `galleyStatus` in `galley_test.dart` (known reviewers, one with a verdict on the newest
round, one only on an older round, one with none, a revoked reviewer's verdict still in
`on_newest`; unknown; no round at all); `ServerGalley.reviewers` in `server_galley_test.dart`
(the owner, a revoked reviewer, an invite not taken and another galley's reviewer left out,
sorted, as the owner and a reviewer read it; refused to a stranger and to a revoked member, not
listed as none); `galley serve`'s route in `galley_server_test.dart`; the canvas's client in
`served_galley_test.dart` (known, unknown, and what does not read); and the text and JSON against
a real server in `linked_test.dart`. Mutations caught: the revoked filter, the role filter, the
sort, the membership check, the verdict looked up, an unknown taken for none, the unknown said,
the silent reviewers named, the route, and the alias read as a string.

### Not done
- **Status says who is waited on for the newest round only.** Each reviewer's newest verdict on
  any round is still in `reviewers`. The canvas says it for the round shown (0.6.4, below).

### 0.6.4: the canvas names the reviewers still to speak

The verdict bar showed the verdicts given and nothing of who had given none, so "Round 2 is
approved" over one reviewer of three read on the canvas as all three approving: the reading
this decision fixed for `galley status`, left standing where reviewers look.

- **Under the verdicts, one line names those still to speak** ("No verdict yet from Cy and
  Lee."), and nothing is added once every reviewer has spoken, as each is then listed by their
  verdict. Who is silent is `Approvals.stillToSpeak`, in the core: the rule beside `on`, so the
  canvas and status cannot name different reviewers.
- **A galley with no reviewers says so** ("This galley has no reviewers yet"), and one that
  cannot say who reviews it says why, as on this machine: neither is shown as nobody waited on.
- **Reviewers that do not read leave the verdicts read.** A refused `reviewers` is an unknown
  beside the verdicts (`ReviewRead.reviewers`), not the whole review unknown. Rejected: one
  failure for both, which would hide what was said over who else could say it.
- **The bar takes at most half of the panel below its head, and scrolls past that.** It grows
  with every reviewer and note; with the new line it overflowed a 265 px panel. Rejected:
  clipping, which hides verdicts without a word.

Tested: `stillToSpeak` in `verdict_test.dart` (left out per round, in the order given, a word on
another round no word on this one, a revoked reviewer's word waiting on nobody); the model in
`canvas_model_test.dart` (read, and refused while the verdicts still read); the bar in
`canvas_widget_test.dart` (three reviewers speaking in turn down to none named; unknown; none).
Mutations caught: the silent filter inverted, a line said once all have spoken, and a refusal
taken for no reviewers.

## D37 · A feature's round shows what it touched, against the newest approved round (2026-12-03)

A round pushed for a feature (D33) is the whole app: on the first adopting app, 155 frames, of
which a feature changes a handful. A reviewer asked to look at the feature had to find those
frames among the rest, and the "since your last visit" count (D17) compares with whatever round
they last opened, which says what changed for them, not what the feature changed.

- **The base is the newest approved round before it, of another feature or none**
  (`featureBase`, in the core). Approved is D34's rule. A round of the same feature is passed
  over, approved or not: comparing round 5 of a feature with its own round 4 would show only
  what changed since round 4, and the feature's earlier work would read as untouched. A round
  after it is never looked at. With no approved round of that kind, the newest round before it
  of another feature or none is the base, said as not approved (`BaseRound.approved`); with no
  such round at all, there is no base (`NoBase`, with why) and every frame is new. Rounds are
  read newest first and the reading stops at the base, each read once; a round that does not
  read stops it, in its words, rather than be passed over, since the round it hides may be the
  base.
  - Rejected: the round just before it, which for a feature's second round is its own first;
    and no comparison, only the feature's name, which is what D33 left.
- **The panel's head says what it touched** (`featureCompared`, in `RoundHead`): which round it
  is against and why that one, then the count of each kind of frame, every kind said, as the
  since-your-visit count says them (`sinceCounts`). A frame added, changed or not compared is
  touched (`FeatureCompared.touches`); not compared is counted as touched because an unknown is
  never nothing. While the verdicts or a round do not read it says why what it touched is not
  known, and touches no frame either way (`FeatureUnknown`).
- **A switch shows only the frames it touched** (`CanvasModel.onlyFeature`), laid out as a
  board of their own (`FeatureCompared.board`) and fitted to the view. It is off for every round
  loaded, so a frame is never hidden from a reviewer who did not ask, and it is not offered
  until what was touched is known, nor when nothing was. Only the drawing is filtered:
  `Shown.board` stays the whole round's, so a comment on a frame left out is still named, and
  showing that frame from its thread brings the whole round back first.
  - Rejected: the switch in the toolbar, which a phone has no room in (D35); and dimming the
    frames not touched in place, which keeps a 155-frame board as hard to look through as it
    was.

Tested: `featureBase` in `feature_base_test.dart` (an approved round of the feature passed
over, another feature's approved round, a round where changes were asked, no round after it,
none approved, every round of the feature, the first round, and a round that does not read,
with the reads counted); the canvas model in `canvas_model_test.dart` (the base and the changes
of a real three-round galley, the board drawn before, during and after the switch with the
round's board unchanged, each kind of change touched or not, no feature, the verdicts or a round
refused and the round asked again, a read for a replaced round not kept, and the switch off and
the base kept for each load); the panel in `canvas_widget_test.dart` (the line, the switch, the
board drawn and fitted, a thread's frame brought back, no switch for nothing touched, the
unknown's words, and a round of no feature). Mutations caught: the feature passed over, the
approved walk, the cache, a round after it, the order, the approved flag, the reason, same
taken as touched, the setter's guard, the filter, the reset on load, a refused round kept, the
fallback for a frame left out, the fit, the base's words, the switch for nothing touched, the
base not read, and a stale read kept.

### Not done
- **Only a feature's newest round is said outside the canvas.** `pull --feature` says what it
  touched (0.5.32, below); its older rounds are read on the canvas.
- **A chosen round is not kept.** It is not in the page's address, and is forgotten on a
  reload (0.5.33, below); `galley status` and `pull --feature` say the rule's base alone.
- **A frame the feature touched is found by its pixels, its semantics and where its taps
  lead** (0.5.34 and 0.5.35, below). A change none of them shows, such as a tap's lead Galley
  did not explore in one of the two rounds, is not touched.

### 0.5.29: an agent is told what it touched
`galley status` says what the newest round's feature touched, against which round, with every
count; `--json` gives each frame it touched and how (`newest_feature`). It is the canvas's
rule, read from one place: `FeatureTouched` and `featureTouched` in galley_core, which the
canvas now uses too, so a frame the canvas shows as the feature's is the frame an agent is
told about. Observed: until then an agent handing a feature off read its marks and nothing
else, and the frames it touched that nobody had marked could not be named outside the canvas.

- **Null when the newest round names no feature**, as the canvas shows nothing then.
- **Unknown, with why, when a round it is compared with does not read**, and the rest of the
  status still reads: whether the round is approved does not depend on it. Rejected: refusing
  the whole status, which would hide the verdicts over a comparison.
- **The text gives the counts, not the frames.** A round with no base is every frame, which on
  the first adopter is hundreds of lines in a summary; `--json` lists them. Rejected: listing
  them in the text.

### 0.5.30: a round's feature is read alone
A question about rounds' features now reads each round's `feature.json` and nothing else
(`Galley.feature`, `StoredRound.readFeature`). Observed on the first adopter, at 900 frames a
round: a mistyped `pull --feature` took over two minutes to refuse, because finding which
features the rounds were pushed for read every round whole, every record and tree. The
canvas's search for a feature's base did the same for each round it passed over.

- **Who asks:** `pull --feature`'s filter, which asks the feature of the round each mark was
  raised on; the refusal of a name no round carries; and `featureBase`, which now takes the
  features alone, so a round is read whole only to be compared or listed from.
- **Each backend reads the one file:** a directory, the server (one file fetched, checked
  against the round's manifest, not the round's every file prefetched), and `galley serve`
  over HTTP. A round with no `feature.json` named none; one that does not read is refused in
  the round's name, as before.
- **Rejected:** keeping each round's feature in its row or in the round listing. Every backend
  would have to write and migrate it, for a file each of them already serves.
- **What it does not change:** the round shown is still read whole, and the base too, as both
  are compared frame by frame.

Proved by the read counts: `galley_test.dart` and `feature_base_test.dart` (features read, each
once, and no round read whole to find a base or to say a name is absent),
`local_galley_test.dart` (a feature read with the round's index broken),
`server_galley_test.dart` (one file fetched, a tampered one refused) and
`served_galley_test.dart` (one URL asked), and `canvas_model_test.dart`. Mutations caught (6):
each backend, the filter, the absent search and the canvas reading the round whole for its
feature.

### 0.5.31: no switch that would show the same
"Show only the frames it touched" is offered when it would show fewer frames than the round and
more than none (`FeatureCompared.narrows`). Observed on the first adopter: a feature that touched
every frame of its round was offered "Show only the N frames it touched", N the whole round, a
switch that changes nothing. Rejected: keeping it and saying it would show them all, as a line
already says how many it touched.

Tested in `canvas_widget_test.dart`: no switch when it touched every frame, beside the switch
offered for some and withheld for none.

The same release rewords the comparison, after the first adopting team found "Against round
12, which is not approved: no round before it of another feature or none is: …" hard to
parse: now "Compared with round 12, not approved (no earlier round of another feature, or of
none, is approved): …", one colon, before the counts. `galley status` says "It touched no
frame." rather than "--json lists the 0 frames it touched."

### 0.5.32: `pull --feature` says what the feature's newest round touched
`pull --feature checkout-v2` says, before the marks, what the newest round pushed for
checkout-v2 touched, in the words `galley status` uses; `--json` gives it as `feature_newest`,
the round and each frame it touched. Observed: an agent answering a feature's marks was told
what the galley's newest round touched, which is another feature's whenever a round was pushed
for one since, and was told nothing of the frames its own feature changed that nobody marked.
`touchedIn` in galley_core says it for both commands, so they cannot disagree.

- **The newest round is found newest first**, each round's `feature.json` read until one
  carries the name, and that walk also answers whether the name is absent. Rejected: the newest
  of the rounds its marks were raised on, which reads no more but misses a round pushed since,
  the one the agent has just pushed; and reading every round up front.
- **Not known, with why, when a newer round does not read.** It may be the feature's newest, so
  what an older round touched is not said as the newest's. The same when the round, or the one
  it is compared with, does not read; the marks are listed all the same. Rejected: refusing the
  pull, which would hide the marks over a comparison.
- **What it costs:** the newer rounds' `feature.json`, and the round and its base read whole,
  only with `--feature`.

Tested in `galley_test.dart` (the round when it is not the galley's newest, the same words as
`galley status`, each unknown, and nothing without a feature or for one absent) and
`cli_test.dart` (the text, and a newer round that does not read). Mutations caught (8): the
unread newer round ignored, the round never found, the walk oldest first, the JSON key
dropped, a round that does not read thrown, and each line of the text.

### 0.5.33: a reviewer chooses the round compared with
In a feature round's head, under what it touched, "Compare with" offers its base (the rule
above, as before) or any finished round before it, newest first, each said approved or not.
The count line then reads "Compared with round N, as chosen, approved: …". Observed: the rule
answers "what did the feature change against what was agreed", and a reviewer checking a fix
asks "what changed since its last round", which the rule declines by default; the only way to
ask was to read two rounds side by side.

- **`ChosenRound`, its own kind of base in galley_core**, not a flag on `BaseRound`, so every
  place that says what a round was compared with must say a person chose it: a hand-off that
  read as the rule's base when it was not would misstate what was agreed. `featureTouched`
  takes `against`, and reads no feature to find a base then.
- **A round of the feature itself may be chosen.** That is the question the rule leaves out.
- **Only a finished round before it.** Any other throws `ArgumentError`, rather than quietly
  becoming the rule's base, a comparison nobody asked for. The canvas offers only those.
- **Choosing shows every frame again.** The frames touched against another round are other
  frames; a board that changed what it hides without being asked would hide a frame from
  someone who did not ask.
- **Not offered while the verdicts are not read.** Every comparison says whether its round is
  approved; a choice that changed nothing would read as one made. It is offered when what the
  feature touched is not known for another reason: a base that does not read is a reason to
  choose another round.
- **A choice read after another is not shown.** The answer for round 2 arriving after round 1
  was chosen is dropped.
- **Not in the address, and gone on a reload.** A link opens the round as the rule compares
  it, the same for everyone who follows it. Rejected for now: `?against=` in the address and
  `--against` for the CLI, which no reviewer or agent has asked for.

Tested in `feature_base_test.dart` (the words, the JSON's `chosen`, the round of the feature
itself, the approved flag, the rule without a choice, each round refused while nothing is read),
`canvas_model_test.dart` (the rounds offered, choosing and unchoosing, a refused round changing
nothing, a reload, a stale answer) and `canvas_widget_test.dart` (the choices in order, each
said approved or not, the round chosen and the base again, the picker with an unknown base and
absent with no earlier round or no verdicts). Mutations caught (19): in core, each bound of the
round refused, never approved, the choice ignored, equality across kinds, the JSON and the words
unmarked; in the canvas, the stale answer said, the switch kept on, the choice kept on reload,
an unvalidated round, the rounds oldest first, the shown round offered, the choice dropped; in
the panel, the picker with no rounds or no verdicts, every round said approved, the picker
hidden for an unknown, and a choice that does nothing.

### 0.5.34: a change no pixel shows
A frame whose pixels are the same in two rounds is told apart by what a screen reader and a tap
find on it. Each frame records `semantics`, the SHA-256 of its semantics tree
(`semanticsDigest`, in galley): for every node a screen reader reaches, in tree order and at its
depth, its label, value, hint and tooltip, its flags, role and heading level, its actions and
link, and its rect in logical pixels to a hundredth. Observed: a feature that renames what a
screen reader says of a button, widens its hit area or adds a long press changes no pixel, so it
read as touching nothing, and the reviewer asked to check it was shown no frame.

- **Same pixels, digests that differ: changed, unseen** (`FrameChanged.unseen`). It is touched,
  counted with the changed ("3 changed (1 where no pixel shows)"), badged "changed unseen" and
  said in the list as "changed where no pixel shows: what a screen reader says, what a tap finds, or where it
  leads" (since 0.5.35);
  `--json` marks it `"unseen": true` and counts `unseen`.
- **Same pixels, either round without a digest: the same, by their pixels alone**
  (`FrameSame.pixelsAlone`, with why). An unknown is never nothing, so the count says how many
  ("12 the same (2 by their pixels alone)") and `--json` counts `pixels_alone`. Rejected:
  counting them as not compared, which would mark every frame of every round packed before
  0.5.34 as touched, against the pixels that say they are not. The since-your-visit count (D17)
  says both the same way, as it shares `changesSince` and `sinceCounts`.
- **No digest when the two renders read differently, and none on an error frame.** A label that
  differs is already an error, through the tree (D4); a value, hint or action is not kept in the
  tree, so a semantics value that changes on each build (the toy app's `/murmur`) leaves the
  frame with no digest rather than an error, as its pixels are the same.
- **Kept out, each because it moves when nothing a person meets has:** node ids, which count up
  across renders; custom action ids, which count up across a process; the identifier, which is
  for an app's tools; and the tree's widgets and source lines, which a refactor moves. A hidden
  node, such as a list's row in its cache extent, is left out, as the frame below it (D25) is
  where a change to it is seen.
- **Pixels that differ still decide.** A frame changed in its pixels is changed, whatever its
  digest says.

Tested in `semantics_digest_test.dart` (a label, a hit area and a long press each read apart
while the pixels are the same; the same after a re-render with new node ids and with wrappers
around it; a hidden cache-extent row left out; none with semantics off), `packer_test.dart`
(every frame that rendered has a digest, an error frame and `/murmur` none), `record_test.dart`,
`changes_test.dart` (each case of the two digests, the counts with and without either),
`feature_base_test.dart` (the JSON) and `canvas_widget_test.dart` (the badge, the list's words and
the counts). Mutations caught (21): in the digest, the label, the rect, the actions, a node id
added and the root's null; in the packer, each of its three guards; in core, the comparison, the
unseen flag, the pixels-alone reason for either round, each count's words and key, and the
record's validation; in the canvas, the badge and the list's words.

### 0.5.35: where a tap leads
A frame whose pixels and semantics are the same is told apart by where its taps lead
(`FrameRecord.hotspots`, which every round since 0.5.3 records): a tap both rounds followed that
now leads elsewhere makes it changed, unseen, as a semantics digest that differs does. A feature
that sends a button to another screen already in the round changes no pixel, no label and no
action, and the screen it leads to is not new: until then nothing showed that frame as touched.

- **A tap is paired by its place in the frame's list**, which is the order of its semantics, the
  same in both rounds when their digests are. Rejected: pairing by the hotspot's id, which
  carries the widget's line, and any edit above it moves.
- **Where it leads, not how it was captured.** A lead's `after`, the frame that shows the screen
  after the tap, is left out: that frame is compared on its own, and its name comes from the id.
- **Only a lead both rounds know is compared.** One Galley did not find out, as for the taps past
  the first a frame explores, neither makes a change nor rules one out. Rejected: counting such a
  frame as the same by its pixels alone, which on a frame with more taps than are explored would
  be every round, and would bury the frames whose semantics were not read at all.
- **Taps listed in another number differ**, and a round with no hotspots compares none.
- **Before the semantics are read as missing.** A frame with no semantics digest whose known
  leads differ is changed, not the same by its pixels alone.

Tested in `changes_test.dart`: a tap to another screen, another kind of lead, back for nothing,
a tap more, the same leads captured under other names, a lead known in one round only, no
hotspots in one round, and both with no semantics digest, each with every hotspot's widget two
lines lower in the round shown. The toy round packed twice (`e2e_test.dart` in galley_cli) reads
every frame of it the same, its taps to other screens, in place and back among them. Mutations
caught (7): no comparison, the count of taps, an unknown compared, `after` kept, a round with no
hotspots read as a change, the leads compared after the semantics' absence, and back read as
staying.

### 0.6.0: a change no pixel shows says how
A frame changed unseen says what changed: that what a screen reader says or a tap finds on it
differs from the round compared with, or which tap leads elsewhere, as each round has it (`a tap
on "Save": in round 3 it changes nothing Galley could see, in round 4 it goes to /`),
or that it offers another number of taps. The canvas lists it under the frame, and a feature's
JSON gives it as `how`. Observed on the first adopting app: round 15 said ten frames changed
unseen and nothing more, and its owner rendered the screen twice under each round's host to
find the one tap; Galley had the answer and did not say it.

- **`FrameChanged.how` holds the words, and `unseen` is read from it.** Rejected: a flag beside
  the words, which could say unseen with nothing to say how; an unknown is never nothing. The
  constructor takes `how` in place of `unseen`, which breaks code that builds a `FrameChanged`,
  so the release is a minor one (D8). Code that reads `unseen` is unchanged.
- **The first tap that differs is named, and the rest counted**, by its label's first line
  (`shortLabel`), or as "its unlabelled tap i of N", the place it is paired by.
- **Each round's lead in `Hotspot.does`'s own words**, both in the present. Rejected: rewriting
  the older into the past ("went to"), which would rewrite another function's words and drift
  when they change.
- **The semantics digest says only that it differs.** It is a digest: what in it changed is not
  kept, and a reviewer is told what to listen for, not which node.

Tested in `changes_test.dart`, each how word for word: a tap to another screen, another kind of
lead, a labelled tap of several, one and two more taps differing, a tap more and a tap fewer,
and the semantics. Mutations caught (9): the label dropped, the label not cut to its first line,
the last tap named for the first, the rest not counted, the count's grammar, the rounds swapped,
the how replaced, the taps counted wrong, and the semantics' words cut.

## D38 · Who may make galleys is granted on the server, with no restart (2026-12-05)

Who could sign up uninvited and make a galley was `GALLEY_OWNERS` (D15, D19): an environment
variable, read on each start. Giving one more person access meant editing the server's
environment and restarting it, which on a host is a deploy. An operator of a public server
would do that for every new maker, and the server's only other way in is an invite to a
galley, which makes a reviewer, not a maker.

- **A `grants` table, kept by the server** (`GrantTable` in galley_zonai, `Grant` and
  `ServerGrants` in galley_server). A grant is to `who`, an email or `@` and a domain, as
  `maker` or `admin`, given `by` an email, with `revoked` and `created`. A maker signs up
  uninvited and makes galleys; an admin also grants, revokes and reads the grants. Nobody else
  reads them, as the list names everyone with access.
  - **`GALLEY_OWNERS` stays, as the root admins.** An owner the operator named is an admin
    whatever the grants say, holds no grant, and is refused one (409), so no revoke locks the
    server's last admin out: the environment is the root, and only the operator edits it.
    Rejected: moving the owners into the table on the first start, which leaves a server whose
    every admin was revoked with no way back in but its database.
  - **Nothing is erased.** A grant changes once, `revoked` from false to true; nothing else of
    it changes and it is never deleted. Given again, it is a new row beside the revoked one, so
    the list says who had access, from whom, and since when. A holder has one standing grant at
    most: another is refused (409) until it is revoked. Rejected: several standing grants to
    one holder, where revoking one would leave the holder's access to the others, and
    `ungrant` would have to say which.
  - **`by` is the giver's email, checked to be the writer's.** Rejected: the giver's user id,
    which another admin cannot read, as a user reads only their own `users` row; the list
    would show ids nobody could name.
- **A revoke takes effect on the next request.** The sign-up hook and the galleys row rule
  read the grants on every sign-up and every galley made (`Access` in galley_zonai), so a maker
  revoked makes no galley from then on, and an uninvited sign-up stops. The galleys a maker made
  stay theirs, as membership, not the grant, is what reads a galley. Observed on zonai 0.16.1: a
  reader's table access and row scope are cached for 5 seconds, and a write does not clear
  them, so an admin revoked may still list the grants for up to 5 seconds. Making a galley is a
  row rule's `canCreate`, which is not cached. Rejected: caching a role in Galley, which would
  stretch a revoke's delay for every check, for reads that are one indexed query.
- **A domain grant covers that domain's own addresses.** `@corp.example` covers
  `ann@corp.example`, not `sub@mail.corp.example`, which may be another organisation's.
  Rejected: covering subdomains. An admin is one person, so a domain is granted only as maker
  (400).
- **A public mail domain is refused as a domain** (`Grants.publicDomains`, 400): a grant of
  `@gmail.com` would let anyone make galleys on a disk the operator pays for. The list is the
  20 largest providers, not every free one: it stops the mistake an operator is likely to make
  (granting a domain to reach one person), and a person there is granted by their email.
  Rejected: refusing every domain not proven an organisation's, which nothing on the server can
  prove; and a list fetched from elsewhere, which puts a network call and its failure in every
  grant.
- **One rule, once.** `Grants.whoOf`, `covering` and `roleOf` are in galley_server, used by the
  zonai hooks and rules and by every client, so the CLI refuses what the server would, in the
  same words, before asking. A `who` is stored as `whoOf` makes it, trimmed and in lower case;
  any other form is refused (400) rather than stored beside its twin.
- **The CLI acts on `--server <url>`, or the linked galley's server** (`galley grant <email|@domain>
  [--admin]`, `galley ungrant <email|@domain>`, `galley grants`). Grants are the server's, not a
  galley's, so `--server` names one from anywhere; in a linked galley it may be left out. With
  neither, the command is refused with its usage before anything is asked. `ungrant` revokes the
  holder's standing grant, and says so when there is none. Rejected: `--server` alone, which an
  operator in a linked galley types for nothing; and the server last signed in to, which acts on
  whichever that was, not the one meant.
- **The front door needs no change.** It passes `/db` reads and writes for every table, and
  zonai's rules decide (D19); its test now names a grant's create and revoke among the requests
  that pass.

Tested: served by zonai in `grants_served_test.dart` (an email declined, then granted, signing
up and making a galley; a maker refused the list, a read, a grant and a revoke; a domain's
addresses and not a subdomain's; a public domain, an admin by domain, a form not normalized, a
non-email and an unknown role refused; a grant not by its writer or created revoked refused; a
second standing grant and a grant to an owner refused; an admin reading every grant and giving
one only as themselves; a revoke changing nothing else, never undone or deleted; a revoked maker
refused the next galley and still reading theirs; a domain revoked stopping its makers and
sign-ups; a grant given again beside the revoked one; and the root still an admin with every
admin grant revoked), and in `store_served_test.dart` through `ServerGrants`; `Grants` and
`ServerGrants` in galley_server's `grants_test.dart`; the commands in `linked_test.dart`.
Mutations caught (21): served, the revoked filter on access, the domain's coverage, the
root owners, the giver checked, a write that revokes nothing, a grant created revoked, a second
standing grant, a grant to an owner, the sign-up hook, the galleys rule, an admin by domain, the
one form, and the list for an admin alone; in galley_server, the public domains, the root
owner, ungrant's standing filter, an admin by domain refused before asking, and a parent
domain's coverage; in the CLI, `--server` over the link, the revoked word, and `--admin`. A
write that revokes nothing first survived, and the test asking it was added.

### Not done
- **No grant expires.** A grant stands until revoked.
- **A grant says nothing to its holder.** The operator tells them; they then sign in as any
  invited reviewer does.
- **An invited reviewer may still sign in** without a grant, as before: an invite makes a
  reviewer of one galley, and no maker.

## D39 · A round says what wrote it and what it can show, in format 1 (2026-12-08)

`round.json` said `flutter: <version>`, which only one producer could write, and a reader
could not tell a round that has no taps from a round whose producer finds none. Step 1 of
[the open round format](proposals/open-round-format.md) § 8 puts format 1 in the core, so the
Flutter producer writes it now and a web producer can write it later.

- **`format: "1.0"`.** A reader refuses a major it does not read, and names it. Within a major
  it reads any minor, keeps the fields it does not read (`RoundProvenance.unread`) and writes
  them back, so nothing a newer minor wrote is erased. Rejected: the package version, which
  every canvas fix moves.
- **`producer {name, version, runtime, settle?}`** replaces `flutter`. The Flutter producer
  writes `flutter`, the framework version under `FLUTTER_ROOT` and `dart <version>` of the
  test's Dart. Each version is recorded or unknown with a reason, as before.
- **`capabilities`, from a registry in the core** (`Capability`). A name outside it is
  refused, not kept, because a misspelt `hotspot` kept would read as a round with no taps.
  `motion` is in the registry and refused in format 1: it is reserved (§ 7), and a claim now
  would be a promise nothing checks. The Flutter producer names `after-tap` and `scroll-pages`
  only when its host asks for them, so the canvas can tell "not captured" from "none".
- **`hotspotId: key | source | a11y`**, required with `hotspots` and only with it. Every
  Flutter round is `source`, so no frame key changes.
- **A hotspot's `site` is written**, not parsed by the core. Only the producer knows which
  part of its id an edit moves. A hotspot without one, as in every 0.6 round, gets the site
  its id gives (`Hotspot.sourceSite`).
- **The surface is `DeviceProfile`, extended**, with `Surface` as the format's name for it: a
  `kind` (phone, tablet, foldable, desktop, browser), an `input` (touch, pointer, both) and an
  optional open `platform`. A device given without a kind takes Android's line: shorter side
  600 or more is a tablet. A browser is built from its logical viewport and has no insets.
  Rejected: a second type beside `DeviceProfile`, which would give a phone two shapes and make
  every host change a line.
- **A 0.6 round is read through the mapping, never rewritten.** `flutter` becomes the
  producer's version, `runtime` and `capabilities` are unknown with the reason, and its ids are
  `source`. Rejected: filling a 0.6 round's capabilities with what the Flutter producer has
  now. Which it had depended on its version and its host, and `round.json` recorded neither.
- **A breaking minor, 0.7 (D8)**, because the files written change. No host changes a line.

## D40 · A verdict is per feature, and status reads one feature (2026-12-08)

Two features reviewed in one galley stepped on each other. Push cart, then menu, and cart's
round could no longer be approved: only the newest round of all took a verdict (D34). A gate
that asked "is cart approved?" was answered with menu's round. An orchestrator running several
features at once could not use verdicts at all.

- **A verdict is taken on the newest finished round, or on the newest finished round of the
  round's own feature** (`verdictRefusal`, with `featureOfRound` reading it). Round 1 of cart
  takes one while menu's round 2 is newer; once cart's round 3 is pushed, round 1 is refused
  as superseded, as before. A round of no feature is still only the newest of all. Rejected:
  any round, which would approve frames a later round of the same feature already replaced.
- **When a feature does not read, the verdict is refused, naming why.** A round whose
  `feature.json` is damaged may be any feature's, so whether the verdict's round is still its
  feature's newest is not known; it is refused and given on the newest of all. Rejected:
  reading the damaged round as no feature, which would let a superseded round be approved.
  A refusal for a round since superseded is a conflict; one for a round not finished, invalid.
- **On a server, the verdict's row is on its own round.** It was written on the newest round's
  id whatever round it named, which was harmless while those were always the same.
- **`status --feature <name>`** is that feature's status: its newest round, whether it is
  approved, its newest approved round, and the marks raised on its rounds by D33's rule.
  A mark whose round of raising is not recorded is listed in `feature_unknown`, in no count:
  it may be the feature's. A feature no round names is refused, as for `pull` (D35). Status,
  with or without a feature, counts marks by state in `marks`, each state present with zero.
- **`galley verdict (--approve | --ask-changes)`**, with `--round` or `--feature`, `--note`,
  `--by` and `--json`, gives a verdict without the canvas: an agent's gate can now be fed and
  read from the command line alone.

Not done:
- **The server's judge does not know features.** A hosted galley's writes are judged by the
  server's own rules (D33), and those cannot read a round's files, so on a server a verdict on
  an older round of its feature is refused as "not known", and given on the newest. Rejected:
  taking the client's word for the feature, which is the one fact the judge exists not to take
  on trust. A feature column on rounds would let the judge read it; it is a schema change, for
  when a hosted galley needs it.
- **The canvas gives a verdict on the newest round only.** A reviewer of an older feature's
  round uses `galley verdict --feature`.
- **Who may give a verdict is not checked locally.** On this machine any `--by` is a reviewer
  (D36), so an agent can approve a round. Whether agents should is the galley owner's call,
  not the format's; it is not refused here.
  *Decided in D50:* only a reviewer the galley's owner named gives one.

## D41 · `galley changes` says what happened since a token, and `.galley/changed` says when (2026-12-08)

An agent waiting on reviewers had two ways to learn that something had happened. It could read
the whole galley each time and compare it with the last read itself, or ask the reviewers to
tell it. Neither scales to an orchestrator waiting on several features. It needs the news since
it last looked, and a cheap way to know when to look.

- **`galley changes --since <token>`** reports the rounds finished, the marks raised, the
  events on marks and the verdicts given since the token, oldest first, and gives the next
  token. Without `--since` it gives only a token: where the galley is now, to start from.
  `--json` gives `{"token", "rounds", "marks", "verdicts", "damaged"}`, each list present when
  empty. A mark raised is `{"mark", "seq": 0, "event": "raised", ...}`, and its n-th event is
  `{"mark", "seq": n, ...}` with the event's own JSON. Every entry says `raised_in`, the round its mark was
  raised in, or null when that is not known. *Corrected in 0.7.2:* only the raising said it, so
  a reader filtering by feature dropped every event on a mark raised before its token. A mark that does not read is listed
  every time, in `damaged`: a change on it is not known, and is said rather than left out.
- **It is built from what a galley already keeps** (`galleyChanges`, in the core): marks with
  their histories, verdicts, and finished rounds. All are append-only, and all but rounds are
  stamped with a time. So it reads a galley here and a linked one alike. Rejected: a log of
  changes written beside the galley. A server galley has none, and a second record of each
  write could disagree with the first.
- **The token** is `g1.` and base64url JSON. It holds the newest change's time, the ids of the
  changes within ten minutes before it (`changeWindow`), and the finished rounds' numbers, as
  runs (`1-4,6`). A change is reported when its id is not in the token and it is newer than
  the token's time less the window. Observed: a write's time is taken before it is stored, so
  a write can be stored after a later-stamped one was read. On a server, two writes commit in
  either order. Here, a clock can step back. Rejected: the newest time alone, which loses that
  write. Rejected: every id ever seen, which grows the token with the galley. Rounds go by
  number, as a round's time is when it was rendered, minutes before it finished.
- **A token that does not read is refused**, naming why. It is never taken as "nothing seen",
  which would report the whole galley as new, nor as "everything seen", which would report
  nothing.
- **`.galley/changed`** is rewritten, under the galley's lock, by every write that `changes`
  reports. Those writes are a mark (raised, or with an event), a finished round's placements,
  and a verdict. It holds the time it was written, and is replaced by a rename, so its
  modification time and its contents both move. An agent's waker watches the one file and
  calls `changes --since` when it moves. A refused write does not touch it. Rejected: a counter
  read and incremented, which a damaged file would stop or reset. Rejected: a signal from the
  commands, which a write through `galley serve` or a library caller would skip.
- **A local verdict is stamped under the lock**, as marks and events already were. It was
  stamped before the lock was taken, so a verdict that waited could be stored after a
  later-stamped write.

Not done:
- **A write stamped more than ten minutes before it is stored is missed.** That needs a clock
  stepped back that far, or a server commit that slow. Rejected: a longer window, which only
  moves the edge and grows every token.
- **A linked galley has no `.galley/changed`.** Its writes are on the server, so a waker polls
  `changes --since` on it instead. A server's stream of changes is for when a hosted galley
  has an agent waiting on it.
- **There is no `--feature`.** Each round says its feature, and a mark says the round it was
  raised in, so an agent filters the changes itself. A filter would have to rule on a mark
  whose round is not known, as `status --feature` does (D40), and nobody needs that yet.

## D42 · `frames`, `tree` and `image` read a staged round where it is, with `--dir` (2026-12-08)

A producer other than Flutter writes a round to a directory and hands it to `pack --check`
(D39). Before it does, the agent driving the producer wants to look at what it wrote: whether a
frame shows what it should, and which element is under a point. `pack --check --dry-run` says
whether the round reads, not what is in it, and `frames`, `tree` and `image` read only rounds a
galley has adopted. So the agent had to adopt a round to read it. That adds a round that nobody
reviews, and nothing is erased, so it stays.

- **`--dir <staging>`** on `frames`, `tree` and `image` reads the round in that directory:
  `index.json`, the frames and their records, through the same reader `pack --check` uses
  (`GalleyDirectory.readRendered`). No galley is read, none need exist, and nothing is
  written. The output is the same as for an adopted round, with `"staged": <absolute path>`
  in place of `"round"`, and images are named as files in the staged directory.
- **The listing is one function in the core** (`roundFramesListed`, `roundTreeListed`), and
  the galley's listings (`framesListed`, `treeListed`) call it on the round they read. So a
  staged round and an adopted one are listed by the same code. Rejected: a second listing in
  the CLI for staged rounds, which would drift from the first.
- **`--dir` is refused with `--round` or `--feature`** (exit 64), as they pick a round of a
  galley and `--dir` reads none. A directory with no `index.json` is refused, saying to give
  the directory the producer wrote. A round that does not read is refused, naming the staged
  path. Neither is taken as a round with no frames.

Not done:
- **`--dir` reads what `pack --check` would adopt, not whether it would.** A round that lists
  but breaks a rule of adoption, such as a frame holding what its producer does not claim, is
  found by `pack --check --dry-run`.

## D43 · A release attaches the CLI compiled for macOS arm64, pinned by its SHA-256 (2026-12-08)

An agent that drives Galley from outside a Dart project, such as a producer's script, ran a
CLI it compiled itself from a checkout, at whatever commit the checkout was on. It could not
pin a version, or check that what it runs is what was released.

- **From 0.7.1, each release attaches `galley-<version>-macos-arm64`**: `dart compile exe` of
  `galley_cli` at the release's tag, as one file. The release notes give its SHA-256, so a
  consumer pins the version and the hash and checks the download before running it. It is the
  executable itself, not an archive, so the hash is of the file that runs. It downloads
  without its executable bit, so a consumer runs `chmod +x` on it.
- **Observed, compiled and run with no Dart on the PATH:** `--version`, `pack --check` (dry run
  and adopting), `frames`, `frames --dir`, `mark`, `pull`, `verdict`, `status` and `changes`
  work, and `serve` served the canvas, fetched by its pinned hash (D14) as under `dart run`.
- **`bundle` and `host` refuse, saying to use `dart run`**: they build a server from
  `galley_server`'s source, which a compiled executable does not carry (`GalleySource`).
  Rejected: shipping that source beside the binary, which would be a second, unversioned way to
  install Galley.

Not done:
- **No other platform yet.** Linux can be cross-compiled, as `bundle` does, but a binary nobody
  has run is not offered. One is added when a consumer runs on it.
- **The binary is not notarized.** A browser download is quarantined by macOS. `curl` does not
  quarantine it, and the SHA-256 is the check.

## D44 · A round that wrote nothing says why, by how its test exited (2026-12-09)

The README suggests keeping the galley test out of a plain `flutter test` with a tag skip in
`dart_test.yaml`. An app that did so ran `galley pack`, and pack said only that the test "exited
0 and wrote no index.json". The workaround, `galley pack -- --run-skipped`, was in the README,
but fifty lines below the advice that made it necessary.

- **Observed with `flutter test` 3.50:** a file skipped by a tag exits 0, and runs neither
  `setUpAll` nor `tearDownAll`, so the packer writes nothing at all. A `--name` that matches no
  test exits 79. So `pack` and `push` (`noRoundWhy`) say, after "wrote no index.json": on 0,
  that no frame ran, the test was skipped (passed over with `-- --run-skipped`) or does not
  call `galley(host)`; on 79, that the arguments after `--` matched no frame; otherwise, that the
  test's output says why.
- **The README gives `galley pack -- --run-skipped` beside the tag skip.**
- Rejected: `pack` always passing `--run-skipped`, as the report suggested. It would also run
  every test the app skipped inside its galley test on purpose, and `pack` cannot tell which is
  which (`FlutterTestRenderer.testArgs`). Rejected: reading `dart_test.yaml` to find the skip.
  Tags can be set in more than one place, and a guess at the runner's rules would be a second
  runner that can disagree with the first.

## D45 · A frame is a widget test render, and the README says so first (2026-12-09)

A reviewer asked to see a feature "the way it will look in production" and expected
screenshots of the running app. The first rounds showed the feature's widget alone on a plain
background, which is what its host mounted. Mounting the app's shell around it, with a fake at
every boundary, took six rounds, mostly writing fakes the app did not have.

- **The README now opens by saying what a frame is:** a render inside `flutter test`, on the
  host's fakes, showing what the host mounts. It says what a test cannot draw: colour emoji,
  platform views and native video, with network images as placeholders. A section, *Showing a
  feature inside the app*, says what mounting the shell takes.
- **Not done: capturing frames from the running app** on a device (`integration_test` or the
  VM service), with real data. Rejected for now. A frame never reaches a real backend (the
  principle above), so a review cannot leak a user's data or write to a live service, and a
  round renders the same twice (D4), which real data and a real clock do not. A capture from a
  device would also need its own anchors: the widget tree, its rects and its source locations
  are read from the test's binding (`FrameTree`). Revisit it with a reviewer's question that a
  widget-test frame cannot answer even with the shell mounted, such as emoji or a platform view.

Corrected 2026-12-23: a test can draw colour emoji. An adopting app, whose chat is full of
them, loaded the machine's emoji font in a test, and text naming it as a fallback drew in
colour. So the question above did not need the running app.

- **Galley loads the machine's emoji font** (`GalleyFonts`): `Apple Color Emoji` on macOS and
  `Noto Color Emoji` on Linux, each under its own name. It is never bundled: Apple's may not be
  redistributed, and Noto would add 10 MB to every adopting app.
- **The app names it, in its theme.** Measured on Flutter 3.50.0: the test engine draws an emoji
  only from a font the text's own style names. Loading the font is not enough, nor is adding it
  to the app's own family, and a `DefaultTextStyle` around the app does not reach a style with
  `inherit: false`. Rejected: Galley rewriting each paragraph's text before the capture, since
  the app's next build puts its own back, and the frame would no longer be what the app asked
  for. Naming the family changes nothing on a device.
- **An emoji drawn as a box is a finding** (`emoji-font`), saying what to name, or that the
  machine has no emoji font. Which fonts have emoji is asked of their pixels, not their names,
  since an app may ship its own.
- Not done: emoji in a text field being edited, which no font finding reads. Not tried on Linux.
- Tested in `fonts_test.dart`, each finding against whether the frame has colour. Mutations
  caught: how a child span inherits its fonts (4), which fonts have emoji (2), what counts as an
  emoji (2), the font not loaded, where fonts are looked for (3), and the advice.

## D46 · Taking a frame down gives teardown a bounded time to finish (2026-12-09)

An adopting app's audio controller cancels its 16 ms position ticker one tick after `dispose`.
flutter_test fails a test that ends with a timer pending, so the frame's test failed with "A
Timer is still pending even after the widget tree was disposed", and the host had to tear the
controller down by hand. Reproduced through the real packer with a zero-length timer and with
an async stop that awaits 5 ms.

- **`FrameRenderer.unmount` pumps 200 ms of fake time after the shrink** (`teardownTime`). It
  runs after the frame is captured, so it cannot change a render (D4), and fake time costs no
  real time.
- **Bounded, not `pumpAndSettle`.** A timer that is never cancelled is still pending after the
  pump, so a real leak fails as before; a periodic timer cannot make the pump wait. Tested both
  ways: next-tick and async endings pass, a never-cancelled timer still fails, and a plain
  `pump()` in its place fails the first two.
- Rejected: a host hook for app teardown. It would put the app's knowledge of its own timers
  into the host, which is the plumbing the report was about. A teardown that needs longer than
  200 ms still fails, named, and is the evidence that would justify one.

## D47 · The pointer navigates the board as Figma's does (2026-12-09)

A reviewer reached for the wheel to move along the board and zoomed instead. Measured against
the canvas before: a plain wheel zoomed, Shift and the wheel zoomed, a sideways scroll did
nothing, and Cmd or Ctrl and the wheel zoomed like a plain wheel. Trackpad pan and pinch, and a
drag with either tool, already worked.

- **The wheel pans.** Shift turns a vertical turn into a horizontal pan, and a sideways scroll
  pans across; the two add. **Cmd or Ctrl and the wheel zoom about the pointer**
  (`exp(-dy/200)` a step), as does a browser pinch and a trackpad or touch pinch, within the
  existing 0.01 to 6 limits. The + and − shortcuts use the same zoom about a point
  (`zoomedAt`, in `pointer_navigation.dart`, pure and tested alone).
- **Space held pans on drag with any tool** and shows a grab cursor; a click with Space held
  marks nothing. Space is ignored while a field has the keyboard (a space in a note is a
  space), in the preview, and with Cmd, Ctrl or Alt held. Its release is always seen by the
  canvas, wherever the focus went.
- **The viewer's own zoom is off** (`scaleEnabled: false`) and is done from its interaction
  callbacks instead. Its wheel listener runs before any parent's, so a parent `Listener`
  cannot cancel its zoom.
  - Rejected: a parent `Listener` undoing the viewer's zoom (it flickers), a huge
    `scaleFactor` (it breaks pinch inertia), and a rewritten viewer.
- Not covered by a test: a trackpad scroll in a real browser (left to the viewer, which pans
  it; Cmd or Ctrl with it pans rather than zooms), touch pinch (it shares the trackpad's code),
  and a Space release missed while the window was blurred, which leaves the hand on until the
  next release.

## D48 · A scenario sets its own after-tap depth and the subtree whose taps are captured (2026-12-09)

A host that mounted the app's shell in one scenario, so its frames looked like the real screen,
had every tab and header control tapped and captured: 89 of a round's 102 frames were
after-states, mostly of the shell, burying the 13 the reviewer had to judge. `afterTapDepth`
was one setting for every scenario, so turning it off for the shell turned it off for all.

- **`GalleyHost.afterTapDepthFor(scenario)`** defaults to `afterTapDepth`; 0 captures none of
  that scenario's taps while others keep theirs. It wins over `captureAfterTaps`, so a host
  with after-taps off can ask for them on one scenario. A negative depth is an error.
- **`GalleyHost.afterTapScopeFor(scenario)`** names a widget key; only taps built under a
  widget with that key are captured. It applies at every depth, so a dialog the feature opens
  (in the app's overlay) is captured only if the key sits above both.
- **A tap outside the scope, or deeper than the depth, is still followed.** Its hotspot says
  where it leads; only the frame after it is not planned (a change in place not captured,
  which the canvas already says). Rejected: not following it, which would say "unknown" of
  every tab a reviewer can see leads somewhere.
- **Methods on the host, not fields of the scenario.** `GalleyScenario` is core's
  `ScreenScenario`, so a producer that is not Flutter derives the same frames, and a capture
  depth or a widget `Key` is not part of what a scenario plans.
- Rejected: a predicate over the tap, which cannot see the widget tree its id is made from; a
  list of excluded keys, which grows with every control the shell gains.
- **The round claims `after-tap` when any scenario captures them.** `pack --check` refuses only
  an after-state without the claim, so a round where some scenarios capture none reads right.
- A scope key found nowhere in a frame leaves its taps uncaptured, not an error.

## D49 · A filtered run plans what it ran (2026-12-09)

`flutter test --name` filters after `galley()` has declared every frame, so a run asked for one
scenario wrote "13 of 15 planned frames" and an `index.json` with 2 missing, read as 2 frames
lost when nothing failed.

- **`planned` is the frames whose test began, plus the after-states and pages they captured**
  (`FrameTally`). A frame is selected once its test body begins; one whose body never ran was
  left out by the filter, and so were its after-states. The summary and `index.json` read the
  same tally, so they always agree.
- **Counted by start, not by record**, so a frame that began and wrote nothing is still
  missing. Counting records would make `planned` equal `rendered` and hide it.
- **The summary says what the filter left out**, in frames of the host's plan: "14 of the
  host's 16 were left out by the test filter". Absent when nothing was.
- Rejected: a new `index.json` field for the host's plan. Format 1 readers refuse unknown
  fields (D39), and nothing reads it. Rejected: keeping `planned` as the host's plan, which is
  the defect.
- Not proven load-bearing: that `started()` is called before anything in the frame's test can
  throw. A mutant moving it after the record is written survives, because the renderer catches
  nearly every throw, so no toy frame begins and writes nothing; the order is held by its
  comment.

## D50 · Only a named reviewer gives a verdict on this machine, and an agent says it gave one for them (2026-12-09)

On a server only a reviewer gives a verdict (D34, D36). On this machine any `--by` did (D40, Not
done), so an agent building a feature could approve its own round under its own name, and a gate
that waits on a human's approval before it merges would open without one. Projects adopting
Galley had each said that agents mark, answer and verify, and people give verdicts; nothing in
Galley held them to it. The galley's owner decided that only people give verdicts, and that a
person who tells their agent "approve it" must still be able to.

- **A galley on this machine keeps the reviewers its owner names** (`galley reviewers --add
  <name> --remove <name> --by <who>`, `.galley/reviewers.json`, `LocalGalley.changeReviewers`).
  It is kept as changes (`ReviewerChange`), each with who made it and when, and the reviewers are
  the names whose last change added them (`reviewersAfter`), sorted as a server's are. Rejected:
  a list rewritten in place, which would erase that a removed reviewer ever was one while their
  verdicts stay. A change that would say something it did not do is refused, and writes nothing:
  removing a name not on the list, a name both added and removed, a blank one. Adding a name
  already on it records nothing.
- **A verdict from anyone else is refused** (`verdictByRefusal`, in the core beside
  `verdictRefusal`), naming the reviewers, so a misspelt name is plain. Names match exactly, as a
  server's aliases do. Until the owner names one, the reviewers are unknown (D36's unknown, with
  how to name them as its reason), and no verdict is taken. Rejected: unknown read as everyone,
  which is the gap this closes; and an empty list on a galley that never named any, which would
  read as "named and all removed". A verdict given before the list, or by a reviewer since
  removed, stays and still counts, as a revoked reviewer's does on a server.
- **Status now names the reviewers still to speak on this machine too**, since `reviewers()` is
  known once named: D36's `every_reviewer` was always unknown here.
- **A verdict an agent gives for a reviewer says so** (`verdict --via <agent>`, or `GALLEY_VIA`;
  `RoundVerdict.via`, `"via"` in its JSON when present). It is the reviewer's verdict and counts
  as theirs: the person decided, the agent typed it. Status, `changes` and the canvas read it in
  the verdict's words: "Rae (via claude) approved round 3". Rejected: agents' verdicts kept as
  advice that never approves (the third option put to the owner). A person who works by talking
  to their agent could then approve nothing, unless the agent signed as them with nothing to say
  it had, which is worse than saying so.
- **The limit, stated:** on this machine a name is still whatever is typed. An agent that types a
  reviewer's name of its own accord is not stopped, and `--via` is its word for itself. This
  stops the ordinary case, an agent approving under its own name by accident or a bad brief, and
  leaves a trace when an agent gives one for a person. Only a server's sign-in stops a name being
  borrowed. Anyone on the machine can change the list, too, as they can edit `.galley/`; the
  change is kept with who made it.
- **Breaking, so 0.8.0** (D8): a galley on this machine that gave verdicts takes none until its
  owner runs `galley reviewers --add`. `Galley.giveVerdict` takes `via`, so another
  implementation of `Galley` must add it.

Not done:
- **A server does not store `via`.** It has no column for it, and dropping it would say the
  reviewer typed the verdict themselves, so `--via` is refused there, naming why. Adding it is a
  schema change, for when an agent gives verdicts on a hosted galley; there, an agent acting for a
  reviewer signs in as them.
- **The canvas gives no `via`.** A person on the canvas gives their own verdict.

Tested: `verdict_test.dart` (a verdict's `via` read back, blank as none, in its words; a change
read back, refused fields, an unknown change; the reviewers after changes, sorted; the refusal for
a reviewer, padded, an agent's own name, another case, none named, unknown);
`local_galley_test.dart` (unknown until named and no verdict taken; refused names; a verdict via
an agent kept and counted; a removal kept as a change and the removed reviewer's verdict kept;
each refused change writing nothing; a damaged file refused as damage);
`cli_test.dart` (`reviewers` text and JSON, `verdict --via` and `GALLEY_VIA`, status naming the
silent reviewers); `galley_server_test.dart` (`via` through `serve`, a non-reviewer refused, the
reviewers route unknown then named); `server_galley_test.dart` (`via` refused on a server, blank
taken); `linked_test.dart` (a linked galley's reviewers listed, and changing them refused).
Mutations caught: the name check, unknown taken as anyone, the refusal skipped, never-named read
as none, adding a reviewer already named, removing one not named, `GALLEY_VIA` ignored, `via`
dropped by `serve`, the sort, first change winning over last, `via` not written, a server
taking `via`, and `via` left out of the canvas's verdict line and of `galley changes`.

## D51 · A server behind Cloudflare Access signs its reviewers in as Access proved them (2026-12-15)

A hosted server signed reviewers in only by a code it mailed them (D19), so its operator needed
a mail relay, with credentials, before anybody could sign in. An operator whose server already
sits behind Cloudflare Access asked for it to sign in the person Access has proved, with no
relay. Access puts its proof on every request: a JWT in `Cf-Access-Jwt-Assertion`, signed by a
key the team publishes. The question was how to make a zonai session from that without a second
way into zonai, and without letting a request that reached the origin around Access in.

- **Settings** (`CloudflareAccess`, in `OperatorSettings`): `GALLEY_ACCESS_TEAM` (the team
  domain, `<team>.cloudflareaccess.com`) and `GALLEY_ACCESS_AUD` (the application's audience
  tag), both or neither. One without the other, a mail port without either, a port that is not
  one and a team that is not a bare domain are refused at start, naming the setting.
- **zonai's own code flow, kept inside the server** (`AccessSignIn`, `POST /access`). In Access
  mode the relay is the front door's own catcher on loopback (`GALLEY_ACCESS_MAIL_PORT`, 8025),
  which keeps no mail. The door asks zonai for a code for the verified email, as a reviewer
  typing it would, takes the code from its catcher, confirms it, and answers the session with
  the email added. So zonai's sign-up hook still decides who may sign in (an invite, or
  `GALLEY_OWNERS`), and zonai is unchanged. Rejected: a superuser token minting sessions, which
  would be a second way into zonai, with every power, held by the door; and a zonai auth
  provider for Access, which zonai does not have. A `GALLEY_SMTP_*` or `GALLEY_MAIL_*` setting
  beside Access is refused: a code mailed out would be a way in that Access never saw.
- **Every request is checked, not only a sign-in** (`AccessGate`): the canvas, `/status`,
  `/version` and zonai's routes all need the token, and a request without a good one is 403
  `access_required` before anything else is asked. The origin may be reachable around Access (a
  tunnel's address, a forgotten DNS record), which is why Cloudflare tells an origin to verify
  the token. Only `/healthz` and `/readyz` stay open, for the supervisor. A token is taken when
  it is RS256 with a `kid` the team publishes at `/cdn-cgi/access/certs`, from a key of at least
  2048 bits; its signature verifies with the whole encoded block compared, not the digest parsed
  out of it; its `aud` holds the audience and its `iss` is the team; and it is inside `exp` and
  `nbf`, give or take 30 seconds. An unknown `kid` fetches the keys again, at most once every 30
  seconds, and a fetch replaces them, so a withdrawn key stops being taken. Keys that cannot be
  fetched refuse with 503, and `/status` says so. Rejected: a JWT library, which would bring
  every other algorithm too, when `alg` is the field a forger picks.
- **Who a request is from comes from the verified token alone.** `Cf-Access-Authenticated-User-
  Email` is a header, which anyone reaching the origin directly can write, so it is never read.
- **No code is asked for or given from outside in Access mode:** `/auth` and `/auth/confirm` are
  403 `access_sign_in`, saying how to sign in. A refresh still passes. `/access` is 404 when the
  server is not behind Access, so a client can tell the two apart.
- **An email nobody invited is told so** (403 `not_invited`), unlike a code asked for by email,
  which is answered as sent whoever is asked about (D19). There the asker could be anyone; here
  Access proved who is asking, and they learn only about themselves.
- **A service token passes the gate but cannot sign in** (403 `access_no_person`): it names no
  person, and a session is one. A request it makes still writes as the session it carries, as
  every request does. Rejected: a second identity check on writes, matching the token's person
  to the session's. An agent answering marks holds its member's session, which is today's rule.
- **One sign-in per email at a time,** so each takes the code its own request made, and only a
  code mailed to that email. Each code request carries the client's address, so zonai's limit on
  codes counts every reviewer separately, behind a tunnel with `GALLEY_PROXY_HEADER`.
- **The canvas tries Access first** at a server's address with no kept sign-in, and shows the
  email form only when `/access` is 404. After signing out through Access it says so
  (`SignedOut`) rather than signing straight back in.
- **The CLI** sends `GALLEY_ACCESS_TOKEN` (what `cloudflared access token -app=<url>` prints) as
  `cf-access-token` on every request, over https only, and `galley login <url>` with no
  `--email` signs in through `/access`. Rejected: sending it over http, where it could be read on
  the way. `galley host` starts no mail catcher of its own in Access mode, and gives the door a
  free port for its own.
- **A patch, 0.8.1** (D8): `GalleyAuth` gains `throughAccess`, which another implementation must
  add, but the only implementations are Galley's own, and nothing an app or a reviewer does
  changes.

Not done:
- **Not tried against a real Cloudflare.** Access is stood in for, as the tests below describe:
  keys made for the tests, their certs served on loopback, the team setting pointed at them.
  The token's form is Cloudflare's documented one.
- **A service token cannot sign in**, so an agent with only one cannot act on a galley here; it
  signs in as a person, through Access, once.
- **The CLI sends only `cf-access-token`.** A service token's `CF-Access-Client-Id` and `-Secret`
  headers are not sent.

Tested: `operator_test.dart` (the application read, the relay as the catcher, a team as an
address, nothing changed with neither set, each refused setting); `access_gate_test.dart` (a
token taken and its person named, a service token and a blank email naming nobody, every forged
or stale token refused by name, the leeway, a refetch on a new key but not within the wait, a
withdrawn key dropped, unfetchable keys as 503); `access_door_test.dart` (a sign-in by zonai's
code with the client's address, a missing session, the forgeable header ignored, two at once,
another person's code not taken, an uninvited email, a service token asking zonai nothing, no
code, POST only, every refusal asking zonai nothing, every route gated, `/auth` closed);
`front_door_test.dart` (off Access, its headers change nothing); `zonai_connection_test.dart`
(`throughAccess`, 404 as null, refusals, the headers on every request and retry);
`server_entry_test.dart` (the canvas tries Access, refused, absent, and signed out);
`access_token_test.dart` and `linked_test.dart` (the token over https only, login with no
`--email`); `host_test.dart` (a real zonai behind a stand-in Access, from login to members, with
nothing mailed). Mutations caught: each check in the gate (no token, `alg`, an unknown key, the
signature, a short key, the signature's length, the block compared only at its end, `aud` as one
string or a list, `iss`, `exp` with and without leeway, no `exp`, `nbf`, the refetch wait and no
refetch, keys merged rather than replaced, a blank email); in the sign-in (the per-email lock,
another person's code, the uninvited refusal, the email added, the client's address); in the
door (`/auth/confirm` open, `/access` by GET, `/access` answered off Access); in the settings
(the relay beside Access, half set, a stray port, a port too large, a team with user info, the
team not read as its origin); the header not added, 404 not read as null, and signing out
straight back in. Two more (no key, no person) are refused by the compiler: the types say them.

Corrected in 0.8.2 (issue #11): `galley host` could not serve behind Access. `LocalServer`
decided Access or mail from the settings it was handed (`--owner` alone, from the CLI), while
zonai and the door also inherited the shell's environment. So `GALLEY_ACCESS_TEAM`, exported as
this document says, reached the door beside the relay that was set for want of it, and the door
refused to start. And `GALLEY_URL` was always replaced by the door's loopback address, so the
origin it granted was not the one reviewers open. Now `galley host` passes its environment, and
`LocalServer` decides from the very map the two run with, inheriting nothing beside it; a
`GALLEY_URL` that is given is kept. The tests above missed it because they handed `LocalServer`
the settings directly, which is not how the command reaches it. `host_test.dart` now runs the
command with Access's settings in its environment. Mutations caught: deciding from the given
settings alone, `GALLEY_URL` replaced by loopback, and the command not passing its environment.
