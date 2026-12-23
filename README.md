# <img src="docs/brand/galley-mark.svg" width="40" alt="" align="top"> Galley

A design-review canvas for Flutter apps. Every screen × state × device of an app is rendered as
a **frame**. Reviewers pin marks to widgets, the marks are answered, and the reviewers verify
the answers. Rounds stack, and nothing is erased.

**A frame is a widget test render, not a screenshot of the running app.** Galley renders each
frame inside the app's own `flutter test`, on the fakes its host gives it, never a real backend.
So a frame shows what the host mounts: a widget alone on a plain background if that is all it
mounts, the real screen if it mounts the app's shell. It shows the fakes' data, not a user's.
Some things a test cannot draw: platform views and native video. Emoji are boxes until the app's
theme names an emoji font. Network images are placeholders. A frame says what it had to fake
([below](#what-a-round-contains)). For emoji, and to review a feature as it sits in the app, see
[Showing a feature inside the app](#showing-a-feature-inside-the-app).

**Status: 0.8.3, the local loop, its canvas, and a server on zonai.** Galley renders and records a round of
frames from inside an app's own `flutter test`, and `galley_cli` keeps rounds and marks in a local
galley: pack, mark, pull, answer, verify, with every mark carried into the next round. `galley
serve` serves that galley on this machine, with the canvas, where its owner marks the round in a
browser. A galley can also live on a Galley server, where reviewers sign in by a mailed code and
mark it on the same canvas; `galley host` runs one on this machine, and `galley bundle` writes one
out for a host ([docs/HOSTING.md](docs/HOSTING.md)). What is left: [the plan](docs/ROADMAP.md).

| Package | What it is |
|---|---|
| [`galley`](packages/galley) | Flutter, test-time. The `GalleyHost` an app implements, the built-in axes, the renderer and the packer. |
| [`galley_core`](packages/galley_core) | Pure Dart. Frame keys, frame trees, anchors and re-anchoring, marks, the round planner, frame records and the stored round. |
| [`galley_cli`](packages/galley_cli) | Dart. The `galley` command: a local galley of rounds and marks. |
| [`galley_web`](packages/galley_web) | Flutter web. The canvas `galley serve` serves. Not a dependency: it ships built, with each release that changes it. |
| [`galley_server`](packages/galley_server) | Pure Dart. The judge a server's hooks call before every write, its rows, and the client the CLI and the canvas share. |
| [`galley_zonai`](packages/galley_zonai) | Galley's server as a zonai project: its tables, member-scoped views, rules and hooks. Run by `galley host`, written out by `galley bundle`. |
| [`galley_front`](packages/galley_front) | Dart. The server's front door: the canvas, the zonai requests Galley makes, and the frames' files, on one origin. |

## Adopting it

Add Galley as a dev dependency, pinned to a release tag:

```yaml
dev_dependencies:
  galley:
    git:
      url: https://github.com/SupposedlySam/galley
      path: packages/galley
      ref: v0.8.3
```

Write one host in `test/`. It is the app's only Galley code:

```dart
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';

void main() => galley(MyAppHost());

class MyAppHost extends GalleyHost {
  @override
  List<GalleyScenario> get scenarios => [
    GalleyScenario('signed-in', screens: [Uri.parse('/home'), Uri.parse('/settings')]),
    GalleyScenario('empty', screens: [Uri.parse('/home')]),
  ];

  // Optional: the defaults are two phones, text at 1.0× and 2.0×, light and dark.
  @override
  GalleyAxes get axes => GalleyAxes(brightness: [Brightness.dark]);

  // Optional: where the app's widgets are, relative to the package root. Default: lib.
  @override
  List<String> get sourceRoots => const ['lib', 'packages/ui'];

  // Called for every render, on the real clock. Build fresh fakes each time.
  @override
  Future<Widget> mount(GalleyFrame frame) async =>
      MyApp(fakes: Fakes.forScenario(frame.scenario.name), opening: frame.uri);

  // Optional: only for screens no uri reaches.
  @override
  Future<void> arrive(WidgetTester tester, GalleyFrame frame) async {}
}
```

Render a round:

```sh
flutter test test/galley_test.dart --dart-define=GALLEY_OUT=build/galley/round-1
```

Without `GALLEY_OUT` the same file is a CI check: every frame is its own test, and a frame
that errs fails it. Either way, the run ends with one line saying how many frames rendered and
where they went.

A round takes a while, so an app may keep it out of a plain `flutter test`. Tag the file and
skip the tag in `dart_test.yaml`:

```dart
@Tags(['galley'])
library;
```

```yaml
# dart_test.yaml
tags:
  galley:
    skip: "a Galley round; run with --run-skipped"
```

Then `flutter test --run-skipped test/galley_test.dart` runs it, and so does
`galley pack -- --run-skipped`: without it, `pack` finds every frame skipped, writes no round,
and says so. Galley does not skip itself when `GALLEY_OUT` is unset, because that is how it
runs as a CI check, and an unset value must not quietly turn the check off.

### Showing a feature inside the app

A reviewer judging whether a feature can ship wants it where it will be: in the app's header,
tabs and navigation, not alone on a blank page. For that, `mount` returns the app itself, as in
the host above, opened at the feature's screen (`frame.uri`), with a fake at every boundary the
app reaches: its API, feature flags, storage, audio, images, the clock. Any boundary left real
either fails the frame or reaches a real backend, which a frame must not. Plan for the fakes:
an app tested only one widget at a time often lacks some of them, and they are most of the work.

- **Build the fakes per scenario** (`Fakes.forScenario(frame.scenario.name)` above), so one
  scenario is "a new user" and another "a full feed", each with data a reviewer can judge.
- **A tap on the app's chrome is followed too**, when after-taps are on: every tab and menu
  would become a frame of its own. Key the feature's body and capture only its taps, or set
  the depth for that scenario alone (DESIGN D48). A tap outside the scope still says where it
  leads; only its after-state is not captured:

  ```dart
  static const feature = ValueKey('feature'); // on the feature's body, inside the shell

  @override
  Key? afterTapScopeFor(GalleyScenario s) => s.name == 'shell' ? feature : null;

  @override
  int afterTapDepthFor(GalleyScenario s) => s.name == 'settings' ? 0 : afterTapDepth;
  ```
- **A controller that keeps a timer** must cancel it when its widget goes. Galley takes every
  frame down before its test ends and gives teardown 200 ms of fake time to finish (D46), so a
  cancel on the next tick is fine; a timer never cancelled fails the test, as `flutter test`
  fails any test that leaves one pending.
- **Emoji** are drawn in colour once the app's styles name an emoji font, which a test, unlike a
  device, never falls back to by itself. Name both in the theme; on a device it changes nothing:

  ```dart
  ThemeData(fontFamilyFallback: const ['Apple Color Emoji', 'Noto Color Emoji'])
  ```

  Galley loads whichever is installed on the machine that packs: Apple's on macOS, Noto on Linux
  (Debian's `fonts-noto-color-emoji`). A style that does not inherit the theme's, or a span that
  names its own `fontFamily`, needs the fallback too. Emoji still drawn as boxes are a finding on
  their frame. Pack on one kind of machine, or every frame with emoji differs between rounds.
- **What the test cannot draw** (platform views, native video) is missing in every frame,
  however the app is mounted. Judge those on a device.

## Running rounds: `galley_cli`

`galley_cli` keeps a galley in `.galley/` and runs the round for you (DESIGN D12). Add it next
to `galley`, at the same tag:

```yaml
dev_dependencies:
  galley_cli:
    git:
      url: https://github.com/SupposedlySam/galley
      path: packages/galley_cli
      ref: v0.8.3
```

Add `.galley/` to `.gitignore`. Otherwise the earlier rounds make every later round look as if
the tree had uncommitted changes.

```sh
dart run galley_cli:galley pack                    # renders round n+1, carries every mark into it
dart run galley_cli:galley mark --frame '<key>' --node 0.2 --note 'too tight' --by me
dart run galley_cli:galley pull --json             # open marks, where each is now, with its PNG
dart run galley_cli:galley tried                   # where reviewers tapped and the preview could not go
dart run galley_cli:galley rounds --json           # every round, its feature, whether it is approved
dart run galley_cli:galley frames --json           # a round's frames, each with its PNG and record
dart run galley_cli:galley tree --frame '<key>' --at 120,40 --json   # the widgets under a point
dart run galley_cli:galley image --frame '<key>'   # the frame's PNG, as a path to open
dart run galley_cli:galley answer <mark> fixed --commit <sha> --by me
dart run galley_cli:galley verify <mark> --by me   # or: reopen <mark> --note '...' --by me
dart run galley_cli:galley withdraw <mark> --note 'a duplicate of m3' --by me   # yours only
dart run galley_cli:galley reviewers --add Rae --by me   # who may give a verdict here
dart run galley_cli:galley verdict --approve --feature cart --by Rae   # or --ask-changes --note '...'
dart run galley_cli:galley verdict --approve --by Rae --via claude   # an agent, for Rae
dart run galley_cli:galley status --feature cart --json   # is cart's newest round approved?
dart run galley_cli:galley changes --since <token> --json   # what happened since; and the next token
```

Each release from 0.7.1 on also attaches the CLI compiled for macOS on Apple silicon,
`galley-<version>-macos-arm64`, with its SHA-256 in the release notes. It runs every command
above with no Dart SDK; `bundle` and `host` build a server from Galley's source, so they need
`dart run` (DESIGN D43). Download it, check the SHA-256, then `chmod +x` it.

`pack` runs `flutter test test/galley_test.dart` (`--test` to change it) and prints how many
frames rendered, the commit, and where every mark landed: exact, moved, lost, unplaced or
retired. Whatever follows `--` goes to `flutter test`, so a galley test skipped by its tag (above)
is packed with `galley pack -- --run-skipped`. `--flutter` names one executable, not a command:
under fvm, give the absolute path of its `flutter`. `pull` lists what waits on an answer;
`pull --all` adds the answered marks waiting on a reviewer, and the closed ones. `--by` defaults
to `GALLEY_BY`. A round can name the feature it is for: `pack --feature checkout-v2 --pr '#12'`
(and `--ticket`, `--branch`) writes its `feature.json`, the canvas shows it under the round's
number with what it touched against the newest approved round, or a round the reviewer
chooses, a frame counted as touched when what a screen reader or a tap finds on it, or where a
tap leads, changed and no pixel did, saying which tap and where, and can show only those frames (DESIGN D37), and `pull --feature checkout-v2` lists only the marks raised on that feature's rounds
(DESIGN D33), says first what that feature's newest round touched (D37), and refuses a name no
round was pushed for (D35). `push` takes the same options. Reviewers will mark on the canvas; `mark` is for the
app's owner and for tests. A mark is never deleted: whoever raised one takes it back with
`withdraw`, and it is kept, with its history, waiting on no one. Do not delete files under
`.galley/`; a galley that does not hold together is refused, naming the file.

An agent can review without the canvas. `rounds`, `frames`, `tree` and `image` list what a
galley holds, and `--round <n>` or `--feature <name>` (its newest round) picks the round; the
newest is the default. `frames` lists a round's frames with each one's status, image and
record. `tree --frame <key>` lists the frame's widgets by the index path `mark --node` takes,
and `--at x,y` lists only those under a point, deepest first. Rects are in logical pixels, and
`pixel_ratio` says how many of the image's pixels make one. So a point found in the image is
divided by it before it is given to `--at`. `image` prints the frame's PNG as a path. On a
linked galley, it is fetched into the cache (`images/<sha256>.png`) first, as are the images
`tree` and `pull` name, since a server's URL needs the user's token. `frames` on a linked
galley names no images, and says why: it would fetch every frame's. `mark`, `answer`,
`verify`, `reopen` and `withdraw` take `--json` too, and print the mark as it is after the
write, as `pull --json` prints it; `mark --json` adds the round it was raised in and the
widget it was pinned to.

Commands may run at once against one galley, from several processes and from beside `galley
serve`: several agents, each in its own git worktree, can share the main checkout's galley with
`--galley <checkout>/.galley`. Every write that reads a file, changes it and writes it back holds
`.galley/.lock`. A `pack` holds `.galley/.pack.lock` from taking its round's number until its
marks are carried, so a second `pack` waits for it, and a mark raised while a round is being
carried waits for the carry and goes into that round.

`galley serve` serves the galley on `http://localhost:7340/` (`--port` to change it) until
Ctrl-C: the rounds' files, every mark, and new marks and events through the same checks as the
commands (DESIGN D13). It listens on loopback only. At `/` is the canvas: open
`http://localhost:7340/?by=<your name>`. Zoomed out, each frame is named across its top, and
a click opens it; on an open frame, click a widget to mark it (widgets filling one box are
offered as one, by what is on screen), and answer, verify or reopen in its thread. Screens are
shown by the names the host gives them (`GalleyHost.screenNames`), `/` as `home`. Above the marks, the answers waiting on you are listed, the
oldest first. Each one's thread shows the widget as you marked it beside the same widget now,
and "Looks right" or "Not yet" moves on to the next (DESIGN D16). Above those, the frames new
or changed since the round you opened before are listed and marked on the board (DESIGN D17);
`serve` keeps each reviewer's last visit in `.galley/visits.json`. Above everything, the panel
says whether the round shown is approved, and a reviewer approves it or asks for changes there:
a round is approved when someone approves it and nobody asks for changes, and `galley status`
(`--json` for an agent) says which round is approved and what each reviewer last said
(DESIGN D34), names each reviewer who has not yet given a verdict on the newest round
(DESIGN D36), and says what the newest round's feature touched (D37). A verdict is
taken on the newest round, or on the newest round of its feature while another feature's is
newer: `galley verdict --approve --feature cart` gives one without the canvas, and
`galley status --feature cart` is cart's status alone, its marks counted by state (D40).
Only a reviewer gives a verdict. On a server that is a member invited as one; on this machine,
a name given to `galley reviewers --add`, and until one is, no verdict is taken (D50). An agent
working on a feature cannot approve it under its own name. An agent you ask to approve gives the
verdict as you, with `--via <agent>` (or `GALLEY_VIA`) to say it typed it.

An agent waiting on reviewers starts from `galley changes`, which prints a token. Then
`galley changes --since <token>` reports the rounds finished, marks raised, events on marks
and verdicts given since then, and the next token. Every write rewrites `.galley/changed`, so
a waker can watch that one file and call `changes` when it moves (DESIGN D41). A linked galley
has no such file: poll `changes` instead.

Each frame's caption has a play button, and `P` opens the frame in view: the **preview**, where
the round is clicked through as the app. A tap goes where it went when the round was rendered.
The panel switches the screen's own state and variant, and the settings that stay on through
every tap: device, platform, text size, theme and language. A combination that was not rendered
is shown with the nearest frame, and a banner says what differs. `C` comments from the preview,
and "Board" or `Esc` goes back to the board at the frame shown (DESIGN D21). The preview is in the page's
address (`?preview=<frame key>&round=<n>`), so a copied link opens the same frame. Frames do not
scroll in the preview yet.

The canvas is a build
attached to the release, fetched once
into a cache outside the app (`GALLEY_CACHE`, else the user cache directory) and checked
against the hash this release pins before it is unpacked (DESIGN D14). With no network on the
first start, `serve` says there is no canvas and serves the API. `--web <dir>` serves another
build.

The canvas draws with WebGL. Headless Chrome, as a script checking it runs, has none unless it
is started with `--enable-unsafe-swiftshader` (software WebGL); without it the page stays
blank.

### A galley on a server

For reviewers who are not at the owner's machine, a galley lives on a Galley server: zonai,
behind Galley's front door (DESIGN D15, D19). `galley host` runs one on this machine, writing sign-in codes to a directory rather than
mailing them, and serves the canvas at its root (the pinned release's, or `--web <dir>`). A
port another server already holds is refused before anything starts, naming what holds it: a
Galley server by its release, which both servers say at `/version`.
`galley bundle <dir>` writes the same server out for a Linux host, set by its environment, with
its codes mailed through your relay: [docs/HOSTING.md](docs/HOSTING.md) hosts it on Fly.io.

```sh
dart run galley_cli:galley login <url> --email you@example.com   # asks for the mailed code
dart run galley_cli:galley link <url> --create 'My app' --alias Sam
dart run galley_cli:galley push                    # renders a round and pushes it
dart run galley_cli:galley invite reviewer@example.com
dart run galley_cli:galley members                 # or: revoke <alias> [--restore]
dart run galley_cli:galley grant maker@example.com  # an admin: who else may make galleys
```

Who may make galleys on a server is granted there, with no restart (DESIGN D38). The emails in
the server's `GALLEY_OWNERS` are its root admins. An admin runs `galley grant <email|@domain>`
to let an email, or everyone at an organisation's domain, sign up uninvited and make galleys
(`--admin` lets one person grant too), `galley ungrant <email|@domain>` to take it back from
the next request, and `galley grants` to list every grant, revoked ones too, with who gave each
and when. Each acts on `--server <url>`, or the linked galley's server. A public mail domain,
such as `@gmail.com`, is refused as a domain: grant the person by their email. The galleys a
maker made stay theirs when their grant is revoked, and a reviewer needs no grant, only an
invite.

`login` asks for the code in a terminal. Where nobody can type, as when an agent or a pane with
no keyboard runs it, it mails the code and stops, as `--send` does, and says to finish with
`galley login <url> --email you@example.com --code <code>`, which asks for no other code. The
CLI needs Dart 3.13.3 or later: an older `dart` on the PATH refuses to resolve it. `serve` and
`bundle` build a server with the pinned zonai, which needs the Dart it was built with (3.14.0
for zonai 0.16.1), and they say so when the `dart` running them is another.

A server behind Cloudflare Access mails no code (DESIGN D51): it signs in the person Access
proved. There, `galley login <url>` takes no `--email`, and every command sends the token in
`GALLEY_ACCESS_TOKEN` (`cloudflared access token -app=<url>` prints it); a browser signs in with
nothing typed. [docs/HOSTING.md](docs/HOSTING.md#behind-cloudflare-access) sets one up.

`link` and `invite` print the galley's canvas, `<url>/?galley=<id>`. A reviewer opens it, signs
in with the email they were invited by and the code mailed to it, and says the alias to sign
their marks with; the browser keeps the sign-in. The server's bare address, `<url>/`, signs in
the same way, then opens the one galley the reviewer is in, or lists them when there are
several. One who would rather use the CLI runs `login`,
then `link <url> --galley <id> --alias <name>`. While `.galley/` is linked, `mark`, `pull`,
`answer`, `verify`, `reopen` and `withdraw` act on the server as your alias there: `--by` is
refused and `GALLEY_BY` ignored. `pack` and `serve` are refused, and `serve` names the canvas
on the server. A push that stops keeps its render in `.galley/push/`, and
`galley push --resume` sends it. `.galley/server.json` names only the server and galley; the
sign-in is kept in the user cache, readable by you alone, and so are the round files a command
read: each is named by its SHA-256 and checked against it, so the next command reads it from
there and asks the server only for what is new. `galley unlink` goes back to the
local galley, whose marks are not imported.

## What a round contains

`GALLEY_OUT` gets `index.json`, `round.json` (in format 1: the commit, whether the tree had
uncommitted changes, what rendered it (Flutter's version and Dart's), what the round supplied,
and the time; DESIGN D39) and, per frame, a PNG, a JSON tree of the app's widgets (type,
key, rect, source location, semantics label) and a JSON record. The record lists the frame's
**hotspots**: each place the semantics offer a tap, and where tapping it went, found by tapping
it in a fresh mount of the frame. A tap is followed once per screen and platform, and at most 40
per frame; the rest are recorded as not explored (DESIGN D21). A round packed before 0.5.3 has
no hotspots, and the preview says so. Each tap that changes the screen in place (a dialog, a
sheet, a menu) is captured as a frame of its own: the screen after it, settled, on the same
device and axes (DESIGN D23). Its own taps are followed, and by default one more that changes
it is said and not captured; a host that wants a chain of taps captured, a sheet opened from a
menu, overrides `afterTapDepth` (2 captures two taps deep). A host that wants fewer frames
overrides `captureAfterTaps` to false, and the canvas then says what such a tap shows was not
captured.

Every frame records how far its screen's main scroll view goes on below the view. A host that
wants it captured overrides `scrollPages` (0 by default): each page is the screen scrolled down
seven eighths of its height again, captured as a frame of its own, with its taps followed
(DESIGN D25). The canvas draws "More below" at a frame's foot and moves to the next page with it,
the mouse wheel or Page Down; where no page was captured, it says how much was not.

A screen that shows state the screen before it built in memory (a draft to review) has nothing
to show when mounted at its uri. A host names it with `opensByTapOnly` and leaves its uri out of
every scenario: each tap that goes there, within `afterTapDepth`, is captured as the screen after
the tap, landing at that uri, with its own taps followed (DESIGN D26).

`GALLEY_OUT` also gets `costs.json`: what each frame cost in wall time, rendering it twice apart
from following its taps, split into the app's mounts, settles, screens that never settled and
were waited out to the 10 s budget, and captures. The summary says the round's total, the share
spent waiting out screens that never settled, and the five costliest frames (DESIGN D27). Nothing
compares it, so it never makes a frame read as changed.

A frame may take as long as it takes: its test has no time limit. A frame whose capture throws is
kept as an error frame that says what threw, and the frames after it are still captured (DESIGN
D28). So is a tap's handler that throws after an await. One that throws after Galley has moved
on, from a timer it started, fails its frame's test naming what threw (DESIGN D31).

Galley picks the frames itself. Each screen is shown on the reference value of every axis, and
then pairwise cover adds frames until every pair of values from two axes meets somewhere, with
the screen counted as an axis (DESIGN D9).

Every frame is rendered twice. If the two renders differ, the frame is an error naming the
widget that changed. A frame is also an error if anything throws, or if the app lands on a
different uri than the frame asked for. Galley reads that uri from the app's `Router`.

What a frame had to fake is listed on it as a **finding**: an unknown landing, an animation
frozen after 10 s, a font that was not loaded, a network image drawn as a placeholder, pixels
the app never painted, a word broken across lines, inside the picture or out of it (DESIGN D10).

### A round written by something other than Flutter

A round is files, so another producer, such as a script driving a browser, can write one
([the open round format](docs/proposals/open-round-format.md)). It plans its frames through
Galley, writes them, and hands them to Galley to check and adopt:

```sh
dart run galley_cli:galley --version --json           # the round formats it reads and writes
dart run galley_cli:galley plan --axes axes.json      # the frames to render, as JSON
dart run galley_cli:galley pack --check out --dry-run # checks out/, adopts nothing
dart run galley_cli:galley frames --dir out --json    # reads out/ as it is; adopts nothing
dart run galley_cli:galley pack --check out           # checks it, adopts it as the next round
```

`axes.json` names the format, the scenarios with the screens each shows, the axes and the
variants: `{"format": "1.0", "scenarios": [{"name": "visitor", "screens": ["/", "/pricing"]}],
"axes": [{"id": "device", "values": ["desktop-1440", "phone-390"]}]}`. The plan is the same one
`pack` derives for a Flutter app, so its frame keys are too. `round.json` must say the format,
the producer, its settle rule and the capabilities it supplied; a frame holding what a
capability it does not claim would supply is refused, as is a field Galley does not read (a
misspelt name), and every problem is printed before the refusal. A planned frame not written is counted as missing and refuses nothing. Marks carry
into an adopted round as into a packed one. A linked galley cannot adopt one yet.
[`packages/galley_core/test/fixtures/rounds/web`](packages/galley_core/test/fixtures/rounds/web)
is such a round, with an error frame.

Before adopting a round, an agent can read it where it is: `frames`, `tree` and `image` take
`--dir <directory>` in place of `--round`, read the staged round with no galley, and write nothing
(DESIGN D42). `tree --dir out --frame <key> --at x,y` names the element under a point.

## Docs

- [docs/DESIGN.md](docs/DESIGN.md): the principles, every decision, and what each rejected.
- [docs/BOUNDARY.md](docs/BOUNDARY.md): what Galley assumes about Flutter, with citations.
- [docs/ROADMAP.md](docs/ROADMAP.md): the steps to the first reviewed round, each one checkable.
- [docs/HOSTING.md](docs/HOSTING.md): hosting a Galley server for reviewers, on Fly.io.
- [docs/RELEASING.md](docs/RELEASING.md): cutting a release, and building and pinning the canvas.
- [llms.txt](llms.txt): the same, for an agent.

## Developing

Flutter 3.50.0 (`.fvmrc`). The packages are a pub workspace. Galley supports Flutter 3.47.4
(Dart 3.13.3) and later, so `galley` and the CLI's end-to-end test are also run on 3.47.4.

```sh
flutter pub get
dart format -l 100 packages
(cd packages/galley_core && dart analyze && dart test)
(cd packages/galley && flutter analyze && flutter test)
(cd packages/galley_cli && dart analyze && dart test)
(cd packages/galley_server && dart analyze && dart test)
# These serve the zonai project for real: zonai on the PATH, or ZONAI naming it.
(cd packages/galley_zonai && dart analyze && dart test)
(cd packages/galley_front && dart analyze && dart test)
(cd packages/galley_web && flutter analyze && flutter test)
# Again on the oldest Flutter supported: the recorder, and a pack end to end.
export PATH=~/fvm/versions/3.47.4/bin:$PATH FLUTTER_ROOT=~/fvm/versions/3.47.4
flutter pub get
(cd packages/galley && flutter test)
(cd packages/galley_cli && dart test test/e2e_test.dart)
```

Then `flutter pub get` on 3.50.0 again: each Flutter pins its own test packages, so the
lockfile 3.47.4 writes is not the one committed.

## License

MIT. See [LICENSE](LICENSE).
