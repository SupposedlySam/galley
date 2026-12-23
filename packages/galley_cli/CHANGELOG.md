# Changelog

All notable changes to this package. It follows [semantic versioning](https://semver.org): before
1.0, a minor version is a breaking change, and every other release, new features included, is a
patch (DESIGN D8).

## 0.8.3

- Unchanged: `galley serve` serves the canvas built in 0.8.1.

## 0.8.2

- Unchanged: `galley serve` serves the canvas built in 0.8.1.
- Fixed: `galley host` serves behind Cloudflare Access. It now passes the operator's settings
  from its environment (`GALLEY_ACCESS_TEAM`, `GALLEY_ACCESS_AUD`, `GALLEY_PROXY_HEADER` and the
  rest) to the server it starts, which decides Access or mail from exactly what its programs
  run with. Before, a `GALLEY_ACCESS_TEAM` exported in the shell made the front door refuse to
  start (issue #11).
- Fixed: `galley host` keeps a `GALLEY_URL` that is set, rather than replacing it with its
  loopback address.
- Changed: `galley host` says how reviewers sign in: through Access, by a relay, or by the codes
  it writes.

## 0.8.1

- Changed: `galley serve` serves the canvas built in 0.8.1.
- Added: `galley login <url>` with no `--email` signs in through Cloudflare Access (DESIGN D51).
- Added: `GALLEY_ACCESS_TOKEN` is sent as `cf-access-token` on every request to an `https`
  server.
- Added: `galley host` with `GALLEY_ACCESS_TEAM` set starts no mail catcher of its own, and
  gives the front door a free port for its.

## 0.8.0

- Changed: `galley serve` serves the canvas built in 0.8.0.
- Breaking: a galley on this machine takes a verdict only from a reviewer its owner named with
  `galley reviewers --add <name>`, and none until one is (DESIGN D50). An agent can no longer
  approve a round under its own name. Name your reviewers once to keep giving verdicts.
- Added: `galley reviewers` lists who may give a verdict, and `--add` and `--remove` change it,
  kept in `.galley/reviewers.json` as changes. In a linked galley it lists the server's reviewers.
- Added: `galley verdict --via <agent>` (or `GALLEY_VIA`) says which agent gave a verdict for its
  reviewer. It counts as the reviewer's. `galley serve` takes `"via"` too.
- Changed: `galley status` names the reviewers still to speak on this machine too, once named.

## 0.7.3

- Changed: `galley serve` serves the canvas built in 0.7.3.
- Fixed: `pack` and `push` say why a galley test wrote no round (DESIGN D44). On exit 0 no frame
  ran: the test was skipped, as by the tag skip the README suggests, so pack it with
  `galley pack -- --run-skipped`, or it does not call `galley(host)`. On exit 79 the arguments
  after `--` matched no frame.
- Fixed: the canvas navigates the board as Figma's does (DESIGN D47). The wheel pans, Shift and
  the wheel or a sideways scroll pan across, Cmd or Ctrl and the wheel or a pinch zoom about the
  pointer, and Space held pans on drag with any tool, so a click with Space held marks nothing.

## 0.7.2

- Fixed: in `galley changes --json`, every entry in `marks` says `raised_in`, an event as well as
  the mark raised (DESIGN D41), so a filter by feature keeps an answer to an older mark.

## 0.7.1

- Added: each release attaches the CLI compiled for macOS arm64, `galley-<version>-macos-arm64`,
  with its SHA-256 in the release notes (DESIGN D43). Every command but `bundle` and `host` runs
  compiled; those two say to use `dart run`.
- Added: `frames`, `tree` and `image` take `--dir <directory>`, which reads a staged round where
  it is, before `pack --check` adopts it (DESIGN D42). No galley is read and nothing is written.
  The JSON says `"staged": <absolute path>` in place of `"round"`. `--dir` with `--round` or
  `--feature` is a usage error, and a directory with no `index.json` is refused.

## 0.7.0

- Changed: `galley serve` serves the canvas built in 0.7.0, which reads rounds in format 1.
- Added: `galley changes [--since <token>] [--json]` reports what changed since a token, and
  gives the next one (DESIGN D41). Every write to a galley here (a mark, a finished round, a
  verdict) rewrites `.galley/changed`, for a waker to watch.
- Fixed: a verdict given here is stamped under the galley's lock, as marks are, so its time
  orders it among the other writes.
- Added: `galley verdict (--approve | --ask-changes)` gives a verdict without the canvas, on the
  newest round, `--round <n>`, or the newest of `--feature <name>` (DESIGN D40), with `--note`,
  `--by` and `--json`.
- Added: `galley status --feature <name>`, that feature's status; and `status` counts marks by
  state, in its line and in `marks` in `--json`.
- Changed: a verdict on the newest round of its feature is taken while another feature's round
  is newer; it was refused.
- Changed: `pack` says what rendered a round as its producer, for example "by flutter 3.50.0
  on dart 3.13.3", in place of "on Flutter 3.50.0".
- Added: `galley plan --axes <file>` prints, as JSON, the frames a producer that is not Flutter
  renders: each frame's key, values, scenario, uri and whether it is essential. It plans through
  the same code as `galley pack`.
- Added: `galley pack --check <dir>` adopts a round another producer wrote in `<dir>` as the
  next round, after `RoundCheck` passes it, and carries marks into it as `pack` does. Every
  problem is printed before it refuses. `--dry-run` checks and adopts nothing. The round is
  copied, and only renamed into place once whole. Not yet for a linked galley: `push --check`
  does not exist.
- Added: `galley --version`, and `galley --version --json` for a producer to check before it
  plans: `{"galley": "<release>", "format": {"read": [1], "write": "1.0"}}`. `read` lists the
  majors read, at any minor.
- Fixed: commands running at once against one galley no longer lose or damage each other's
  writes. Before, two processes raising marks at once could leave a mark that no round placed,
  or a galley refused as not holding together, and two `pack`s could take the same round number.
  Writes now hold `.galley/.lock`, and `pack` holds `.galley/.pack.lock` until its marks are
  carried. A second `pack` waits, and a mark raised during a carry waits for it. So agents in
  several worktrees can share one galley with `--galley`.
- Added: `galley rounds`, `galley frames`, `galley tree` and `galley image`, each with `--json`
  (except `image`, which prints a path), for an agent reviewing without the canvas. `frames`
  and `tree` take `--round <n>` or `--feature <name>` (its newest round). `tree --frame <key>`
  lists the widgets by the index path `mark --node` takes, with `pixel_ratio`, and `--at x,y`
  lists those under a point, deepest first. A frame, round or feature that is not there is
  refused.
- Changed: on a linked galley, `pull --json`, `tree` and `image` name a frame's image as a file
  in the user cache (`images/<sha256>.png`), fetched and checked against its hash, in place of
  the server's URL, which an agent could not open without the user's token.
- Added: `--json` on `mark`, `answer`, `verify`, `reopen` and `withdraw`: `{"mark": …}`, the mark
  as it is after the write, and for `mark` also `round` and `node`, the widget pinned to, with
  its index path.

## 0.6.10

- Changed: runs on Dart 3.13.3 and later, down from 3.14.
- Changed: `serve` and `bundle`, which build a server with the pinned zonai, say when the Dart
  running them is not the one zonai was built with, and that every other command works on it.

## 0.6.9

- New: `galley grant <email|@domain> [--admin]`, `galley ungrant <email|@domain>` and
  `galley grants`, an admin's grants on a server (DESIGN D38): who may sign up uninvited and
  make galleys, given and revoked with no restart. Each acts on `--server <url>`, or the linked
  galley's server, and is refused with its usage when there is neither. A public mail domain,
  an admin by domain and what is not an email are refused before the server is asked.
- Added: `login` in two steps. `--send` mails the code and stops, and `--code <code>` signs in
  with it, asking for no other. Where input is not a terminal, a login with neither is a
  `--send` and says how to finish: run by an agent or a pane with no keyboard, it had mailed
  the code and waited at the prompt for good.

## 0.6.8

- Fixed: a linked galley's commands keep the round files they read in the user cache
  (`files`, beside the sign-ins, readable by the user alone), so `status` run again fetches
  only what is new. Each run had fetched every record and widget tree of the two rounds it
  compares, about 1,660 files on the first adopting app, and two runs within a minute met the
  server's limit on file reads and waited a minute.

## 0.6.7

- The canvas: the board is fitted centred in the view, so + zooms about the middle of the
  board. Fitted to the top left, a board wider than the view is tall went out of view after a
  few presses of +.

## 0.6.6

- The canvas: frame images are fetched six at a time for the whole board, each sent again
  when a busy server says it did not serve it. A board zoomed out to fit asked for all of a
  round's ~900 images at once; the server refused most as busy, a tile whose image failed
  stayed blank for good, and other reads sent meanwhile failed too.

## 0.6.5

- Fixed: `galley status` on a served galley no longer fetches the files two rounds share
  twice, or reads one round twice (galley_core, galley_server 0.6.5).
- The canvas: a read the server answers 500, 502 or 504 while busy is sent again, so the
  verdict bar names the reviewers rather than saying who reviews is not known; and comparing
  a feature with its base fetches only the files the two rounds do not share.

## 0.6.4

- The canvas names the reviewers still to speak on the round shown, or says a galley has none
  or that who reviews it is not known (DESIGN D36). Its verdict bar scrolls past half the panel
  rather than overflow a short window.

## 0.6.3

- No change; released with 0.6.3.

## 0.6.2

- No change; released with 0.6.2.

## 0.6.1

- No change; released with 0.6.1.

## 0.6.0

- The canvas, and `--json` as `how`, say how a frame changed where no pixel shows: which tap
  leads elsewhere and where, or that what a screen reader and a tap find differs (DESIGN D37).

## 0.5.35

- `galley status`, `pull --feature` and the canvas count a frame where a tap now leads
  elsewhere as changed where no pixel shows; the canvas says so (DESIGN D37).

## 0.5.34

- `galley status`, `pull --feature` and their `--json` count a frame changed where no pixel shows,
  and the frames the same by their pixels alone (DESIGN D37).
- The canvas: a frame changed where no pixel shows is badged "changed unseen" and said so in the
  list, and the counts say how many, and how many are the same by their pixels alone.

## 0.5.33

- The canvas: in a feature round's head, "Compare with" its base or any earlier round, each
  said approved or not (DESIGN D37).
- The canvas on a phone: a tap on the pin of the comment already open, as after "Show on
  board", opens it again; and a frame's count of comments opens its first still waiting
  (DESIGN D35).

## 0.5.32

- The preview's panel on a phone says tap, and names the comment button without the C key a
  phone does not have; its switches for the outlines and the comments are headed "On the
  frame" (DESIGN D35).
- `pull --feature` says first what the feature's newest round touched, as `galley status` says
  it of the galley's newest; `--json` gives it as `feature_newest` (DESIGN D37).

## 0.5.31

- The canvas is pinned at 0.5.31. On a phone every toolbar control is in view: the zoom
  readout and the rules between the tools are left out, so Preview is no longer under the
  panel switch. The preview is laid out for a phone: the frame and the panel are shown in
  turn, switched from its bar, which keeps the screen's name (DESIGN D35).
- "Show only the frames it touched" is no longer offered when the feature touched every frame
  of its round, as it would show the same (DESIGN D37).
- `galley host` refuses a port another server holds before it builds or starts anything, and
  says what holds it: a Galley with its release, or something that is not one. `galley serve`
  says the same when it cannot listen, and answers `/version` as the front door does (DESIGN
  D19).

## 0.5.30

- `pull --feature` refuses a mistyped name without reading every round whole, and filters
  marks by the feature of the round each was raised on the same way (DESIGN D37).
- `galley status` says "It touched no frame." for a feature that touched none, and the
  comparison is reworded, one colon before the counts.
- The canvas is pinned at 0.5.30: it finds a feature's base from the rounds' features alone,
  and says the comparison in the new words.

## 0.5.29

- `galley status` says what the newest round's feature touched, against which round, with
  every count; `--json` gives each frame it touched (`newest_feature`, DESIGN D37).
- The canvas is pinned at 0.5.29. It reads what a feature touched through galley_core's
  `FeatureTouched`, the rule `galley status` uses; what it shows is unchanged.
  The galley's owner is told, in the verdict bar, that they give no verdict, instead of being
  offered *Approve* and *Ask for changes* that the server refuses (DESIGN D34).

## 0.5.28

- The canvas is pinned at 0.5.28: a feature's round says, at the head of the panel, what it
  touched against the newest approved round of another feature or none, and a switch shows only
  those frames (DESIGN D37).

## 0.5.27

- `galley status` names each reviewer who has given no verdict on the newest round, or says who
  else reviews it is not known, and `--json` has `every_reviewer` (DESIGN D36). A galley on this
  machine does not know its reviewers, and says so.
- `galley serve` answers `GET /api/reviewers`.

## 0.5.26

- A session kept by `login` is renewed when it is an hour old, as the CLI next uses it, and the
  renewal is kept: a session lasts a day, and nothing renewed it (DESIGN D35). One the server no
  longer takes says to sign in again.
- `pull --feature <name>` refuses a name no round was pushed for, saying what the rounds were
  pushed for and which did not read; `--json` too. It says how many marks of other features, or
  of none, it left out, and `--json` has `of_other_features`.
- The canvas is pinned at 0.5.26: the round and its feature at the head of the panel, the pull
  request linked; a phone's layout, the board and the panel in turn; `<1%` for a zoom under
  half a percent; and a verdict given shown as given.

## 0.5.25

- `POST` and `GET /api/verdicts` on the local server, kept in `verdicts.json` (DESIGN D34). A
  verdict on a round that is no longer the newest is a conflict (409).
- `galley status` says the newest round, whether it is approved, each reviewer's newest verdict
  and how many marks are unresolved; `--json` prints it for an agent.
- The canvas is pinned at 0.5.25: above its panel's tabs, whether the round shown is approved,
  and Approve and Ask for changes.

## 0.5.24

- `pack` and `push` take `--feature`, with `--pr`, `--ticket` and `--branch`, and write the
  round's `feature.json` (DESIGN D33). A link without `--feature`, or a blank value, is refused
  before the galley test runs, and `push --resume` refuses them.
- `pull --feature <name>` lists only the marks raised on that feature's rounds, and names apart
  a mark whose round of raising is not recorded.
- The canvas is pinned at 0.5.24: its round summary names the round's feature.

## 0.5.23

- No change; released with 0.5.23.

## 0.5.22

- `galley push` lands a round whose rows were written under it, as when a request outlasted the
  front door's wait and landed after it: it lists the rows again and sends the rest (DESIGN D32, in
  galley_server).

## 0.5.21

- No change; released with 0.5.21.

## 0.5.20

- No change; released with 0.5.20.

## 0.5.19

- No change; released with 0.5.19.

## 0.5.18

- The canvas is pinned to 0.5.18's build. A tap whose screen after was captured moves to that
  frame whatever the tap did, a tap to a screen only a tap opens among them (DESIGN D26), and
  a tap there that goes back moves to the frame it was tapped on.

## 0.5.17

- The canvas is pinned to 0.5.17's build. A frame with more below it shows “More below” at its
  foot, and a page shows “Back up” at its head, both outside the phone; the mouse wheel, Page
  Down and Page Up move a page. Where no page was captured the strip says how much was not. On
  the board a page is a column, “scrolled down 1 page”.

## 0.5.16

- The canvas is pinned to 0.5.16's build. A frame after a chain of taps is named with every
  tap, “Menu” then “Oat”, on the board and in the preview, and a tap that goes back from it
  goes one tap back. A tap the app gave no label is named by its id in the preview's note, not
  "this".

## 0.5.15

- The canvas is pinned to 0.5.15's build. In the preview, a tap that goes back moves to the
  frame the screen was captured from, and Back returns to the screen after the tap. On a screen
  as the app opens it, which no tap came before, the preview says so.
- Reads rounds whose taps go back (`GoesBack`, from galley_core).

## 0.5.14

- `galley tried` lists each tap on one line, a long or many-line label by its first line.
- The canvas is pinned to 0.5.14's build. A click finds the widget the reader sees, not one
  clipped under it. P opens the preview on the start frame when no frame is looked at. A hotspot's
  tooltip is two lines and at most 320 px wide. A tap that did not move the preview is said in a
  band above the frame, not in a snackbar over it (DESIGN D21).

## 0.5.13

- A mark pinned again through `galley serve` is judged against the directory's rounds, listed
  by `pull` where it was pinned, and carried from there by the next `pack` (DESIGN D24).
- The canvas is pinned to 0.5.13's build: a comment off the board offers Pin again.

## 0.5.12

- `pack` and `push` carry a mark on the screen after a tap to that tap's new screen when its
  line moved (DESIGN D23), and list each mark in the frame it is in now.
- The canvas is pinned to 0.5.12's build: a mark is drawn, named and compared in the frame it
  is in now.
- A test that a push whose galley test ran nothing is refused with exit 1 and begins no round.
  The behaviour is not new.

## 0.5.11

- The canvas is pinned to 0.5.11's build. In the preview, a tap that changes the screen in
  place shows the screen after it, with a note that Galley captured it once it settled; Back
  returns. Messages name the tap ("Tapping “Size guide” changed nothing Galley could
  see"). The board shows each after-frame as its own column, "after tapping X".

## 0.5.10

- The canvas is pinned to 0.5.10's build. In the preview, a tap from a screen in one state to
  a screen rendered only in others shows the state that has the reviewer's device and other
  settings (it showed the screen's first state, which could be another device), and a banner
  says so: "This screen has no state X: shown in state Y."

## 0.5.9

- **`galley tried`** lists the places reviewers tapped in the preview that it could not go to,
  by round and screen, each once per reviewer (`--json` for the rows). The local galley keeps
  them in its directory, and `galley serve` takes them at `POST /api/tried` and gives them at
  `GET /api/tried`.
- The canvas is pinned to 0.5.9's build: Galley's brand and favicon, and the places tried.

## 0.5.8

- The canvas is pinned to 0.5.8's build, which draws a mark's pin whole, over every frame, at
  every zoom. Zoomed out to the overview, a pin overhangs its frame, and it was clipped to the
  frame and covered by the next one: it showed as a half circle.

## 0.5.7

- The canvas is pinned to 0.5.7's build, which signs in at a server's bare address and opens
  the reviewer's galleys.

## 0.5.6

No change; released with 0.5.6. The canvas is still 0.5.5's build.

## 0.5.5

- The canvas is pinned to 0.5.5's build, which shows a server's refusal in its own words.

## 0.5.4

- The preview is in the page's address, so it can be copied as a link: `?preview=<frame
  key>&round=<n>`, kept as the preview moves and removed when it closes. A link opens the
  preview on its frame. A link made in an earlier round opens the same frame in the latest one
  and says so. A frame the round does not have, or a link that cannot be read, stays on the
  board and says why (DESIGN D21).
- `pack` and `push` no longer say "each error frame failed its test" of a round with no error
  frame. When the galley test fails and no frame is an error, they say a test failed that the
  round does not record, and that its output says which.

## 0.5.3

- The canvas has a **preview**: a round clicked through as the app, from a frame's play button,
  `P`, or a comment's thread. A tap goes where it went at render time. The screen's state and
  variant, and the settings that stay on through every tap (device, platform, text size, theme,
  language), are switched in the panel. A combination not rendered is shown with the nearest
  frame, and says what differs. Comments are made from it with `C`, and `Esc` returns to the
  board at the frame shown (DESIGN D21). The pinned canvas is 0.5.3's.

## 0.5.2

- Fixed: `galley push` of more than about 120 files stopped at the server's rate limit, and
  needed `--resume`. It writes the rows a hundred to a request, and waits out a limit's whole
  minute (`galley_server` 0.5.2). Push to a server of 0.5.2: one of 0.5.1 refuses the rows
  (`nothing is here`). A push of 0.5.1 still works against a server of 0.5.2.
- `galley bundle`'s `run` names `GALLEY_ZONAI_PORT` in its header.

## 0.5.1

- `galley bundle` records Galley's release in `bundle.json` (`"galley"`).
- Fixed: the test of a bundle with no canvas passed only on a machine that had never cached
  the released canvas.
- Fixed: the README and docs/HOSTING.md named `bundle`'s platforms `linux_amd64` and
  `linux_arm64`, which it refuses. They are `linux-x64` and `linux-arm64`.

## 0.5.0

- No changes. Released with `galley_zonai` 0.5.0, which lets only an owner make a galley
  (DESIGN D8, D19).

## 0.4.0

The release that moves Galley's server to zonai (DESIGN D19).

- `galley host` runs Galley's zonai project, built from the source this CLI was resolved with
  and served by the pinned zonai, behind the front door. Its secrets are made on the first start
  and kept in its data, readable by its owner only, so a session outlives a restart. Without
  GALLEY_SMTP_HOST, each sign-in code is written to `<data>/otp/<email>`.
- `galley bundle` writes that server for Linux (`--platform linux-x64` by default, or
  `linux-arm64`) or for this machine: zonai's build with its pinned native libraries, the front
  door, the canvas, a `run` script that keeps the two running together, and a Dockerfile.
- PocketBase, its validator and their pins are gone from the CLI.
- The canvas signs in to a galley on a server through zonai: the code is asked for by the
  address it was mailed to.

The canvas (galley_web) works the way designers' review tools do (DESIGN D20):
- A toolbar with a Move tool (V) and a Comment tool (C). With Move, a click looks and leaves
  nothing; with Comment, the widget under the cursor is outlined, its name above it, and a click
  opens the composer beside the pin, not a dialog. Enter posts, Shift+Enter starts a line, Esc
  steps back: the comment, then the thread, then the tool. Every control names its key.
- The zoom is shown and set from the toolbar: +, −, Shift+1 to fit, Shift+0 for 100%.
- Pins show their author's initial in their status's colour. Shift+C hides them all, and
  resolved ones are hidden until asked for. Their comments stay listed either way.
- The panel has Comments and Changes tabs. Comments are filtered For you, Open, Resolved and
  All, each counted. Changes counts the frames to look at again. A reviewer is named in the
  composer, the first time they comment, or in the toolbar.
- The words are a designer's: "Resolve" for verify, "comment" for mark. The events recorded are
  the same.
- Withdrawing one's own comment asks why only once it is chosen, and "Keep it" backs out.
- The canvas is light, as the tools designers review in are.


## 0.3.12

The canvas (galley_web), from the first adopter's first look:
- Zoomed out, a click on a frame opens it at full size, as "Show on board" does; only a click on
  an open frame raises a mark. A frame too small to mark outlines no widget, and shows a zoom
  cursor.
- Zoomed out, each frame is named across its top (its screen, state and what else sets it
  apart), and whole on hover.
- The widgets under a click that fill one box are offered as one choice, led by what is on
  screen (its label, or else its key, and a kind such as "text field" or "button"), with their
  types and size below. A mark on it is pinned to the deepest of them, as before.
- Screens are shown by the names the host gives them (`GalleyHost.screenNames`), and `/` as
  `home`, in flow headings, column labels and the list of frames since your last visit. Frames
  are still grouped by screen id, so two screens of one name stay apart.
- The canvas pinned is 0.3.12's.

Hosting:
- A bundle's Dockerfile names its Debian base by digest, not by the tag alone, so a server
  rebuilt from the same bundle runs on the same system (DESIGN D18).
- `galley bundle` says to deploy as docs/HOSTING.md does: a fly.toml in the bundle, and
  `fly deploy` run from there.

## 0.3.11

Hosting (ROADMAP step 8, DESIGN D18, docs/HOSTING.md):
- `galley bundle <dir>` writes a Galley server for a Linux host (`--platform linux_amd64`, the
  default, or `linux_arm64`): the pinned PocketBase for it, the validator cross-compiled for it
  from the source this CLI judges by, the schema and hooks, the canvas as `public/` (the pinned
  one, or `--web <dir>`), a `run` script, a `Dockerfile` and `bundle.json`. It refuses a
  directory that is not empty, and a bundle with no canvas.
- `galley host --owner` is passed to the server as `GALLEY_OWNERS`: the owner's user is made
  when they first ask for a code, not when the server starts.
- `galley host` and a bundle's `run` start PocketBase with the same flags, said once.
- The canvas pinned is still 0.3.10's: it has not changed.

## 0.3.10

- `galley pull --json` gives each mark's `raised_in`, the round it was raised on, beside
  `round`, where it was last placed. On this machine it is the first round whose placements
  record the mark as raised; a mark no round records is `null`.
- A mark on the server that does not read is listed apart, not a refusal of every mark
  (DESIGN D15): `galley pull` prints `<id>  does not read: <why>` after the others, and
  `pull --json` and `GET /api/marks` give `damaged: [{id, why}]` beside `items` (always
  present; empty on this machine, where a galley that does not read is refused whole, D12).
  `galley push` refuses while one is damaged, before it renders.
- The canvas lists the marks that do not read, with why, after what waits on you, and its
  count says how many. "1 frames" reads "1 frame".

The reviewer's side of the canvas (ROADMAP step 7):
- What waits on you: above every mark, the marks you raised that were answered, the one
  answered longest ago first, each with its answer. Saying "Looks right" or "Not yet" on one
  opens the next; the last opens the list.
- An answered mark's thread shows the widget as you marked it, cropped from the frame of the
  round it was raised on, beside the same widget in the round shown. Each round is read once.
  What cannot be shown is said: the round raised on is not recorded, the frame is not in it,
  or no image was captured.
- Verify and reopen read "Looks right" and "Not yet".
- The queue names a fixing commit by its first 7 characters, as `git log --oneline` does, so
  the answer's note is not cut off; the thread names it whole.

What changed since your last visit (DESIGN D17):
- The canvas lists the frames new, changed, gone and not compared since the round you opened
  before, each a tap from the board, counts the ones that are the same, and marks the frames
  on the board too. A first visit says so; one that is not known says why.
- `galley serve` keeps each reviewer's visit in `visits.json`, by name: `POST /api/visits
  {"round", "by"}` records one and gives the round opened before. The canvas records it when
  the round is shown and you are named (`?by=`, or the name field on Enter).

## 0.3.9

A Galley server on this machine (DESIGN D15):
- `galley host` runs PocketBase 0.40.6 with `galley_server`'s schema and hooks, on loopback.
  PocketBase is pinned by each platform's archive SHA-256 (`PinnedPocketBase`) and fetched once
  into the galley cache, like the canvas. The validator the hooks call is compiled from the
  source this CLI resolved, into the cache, keyed by a hash of that source and of the Dart that
  compiled it. Its data is kept under `galley/host` in the platform's user data directory
  (`dataDirectory`), or `--data`, readable by its owner only. Sign-in codes are written to its
  `otp` directory, not mailed. `--owner <email>` makes the user who makes a galley.
- `LocalServer` is that server, for tests and tools: `start`, `ensureUser`, `close`.
- The canvas cache is now a cache of any pinned archive: `ArchiveCache` and `PinnedArchive`.
  `CanvasCache` is a thin adapter over it. Zips are read by `readZip`, which unpacks files and
  directories only, and keeps the owner execute bit.
- The server's rules are tested here, through `LocalServer`: one galley's members never see or
  write another's, an invite lets its invitee in once as a reviewer, a revoked reviewer loses
  access and keeps their membership, nothing is deleted, every write is judged (a manifest past
  128 KiB included), and sign-in attempts are rate limited. A round takes only the files its
  manifest lists, at their sizes, once, and finishes only with every file and every earlier
  mark placed; a reviewer sees it only then. A mark is raised by a member, as themselves, on the
  newest finished round. Only the owner answers, the server numbers events, and five verifies
  sent at once land once. The first run fetches PocketBase.
- The superuser's password is passed after `--`, so one that starts with `-` (1 in 32 of them)
  is not read as a flag.
- `galley_server`'s `ServerGalley` is tested against that server: a reviewer signed in by a
  code reads a pushed round and its image, raises a mark, is refused a verify before an answer,
  and verifies once the owner has answered; the next round carries the mark, and its history is
  the owner's answer and the reviewer's verify.

A galley on a server (DESIGN D15, "The commands follow the galley"):
- `galley login <url> --email <you>` signs in by the code the server mails (or `galley host`
  writes). The session is kept in the user cache, one file per server, readable by the user
  alone, never in `.galley/`.
- `galley link <url> --create <name> --alias <you>` makes a galley you own; `--galley <id>`
  links one you are a member of, or joins one you are invited to (with `--alias`). The link is
  `.galley/server.json`, which names the server and galley only. `galley unlink` removes it.
- While linked, `mark`, `pull`, `answer`, `verify`, `reopen` and `withdraw` act on the server
  as your alias there. `--by` is refused and `GALLEY_BY` ignored. `pack` and `serve` are
  refused: `galley push` renders a round and pushes it, and `serve` names the galley's canvas
  on the server. One invited and not yet joined, with a link from a teammate's checkout, is
  told how to join.
- `galley push` renders into `.galley/push/` and pushes it. A push that stops keeps the render,
  and `galley push --resume` sends it without rendering again.
- `galley invite <email>`, `galley members` and `galley revoke <alias> [--restore]`.
- `package:http` is now a dependency.

The canvas on a server (DESIGN D15, "The canvas is served by the server"):
- `galley host` serves the canvas at its root, from the same origin as the API: the pinned
  release's, from the cache, or `--web <dir>`. Without one it says why and serves the API.
- `galley link` and `galley invite` print the galley's canvas, `<server>/?galley=<id>`.
- The canvas (galley_web) at that address signs a reviewer in by the code the server mails,
  joins an invited one under the alias they give, and opens the galley as them, their alias
  shown and fixed, with a way to sign out. A revoked reviewer, or someone neither a member nor
  invited, is told so. The sign-in is kept in the browser's `localStorage` and renewed on each
  visit; a renewal the server refuses is said, and the kept sign-in is not cleared.
- Two starts of `galley host` at once, in one process or two, each compile the validator in a
  directory of their own; a name made of the pid alone was shared, and one start failed.

## 0.3.8

The canvas, served:
- `galley serve` serves the canvas at `/` with no `--web`: the build attached to the release
  `pinnedCanvas` names, fetched once into `$GALLEY_CACHE` (else the platform's user cache
  directory, under `galley/`), checked against its SHA-256 before anything is unpacked, and
  unpacked whole or not at all (DESIGN D14). After that it starts with no network. When there
  is no canvas, the API is still served, and `serve` says why at start and at `/`. `--web
  <dir>` serves another build.
- The archive is read by `readTarGz`: ustar, with pax headers for long names, of files and
  directories only. A link, a device, or a path that would leave its directory is refused.
- `GalleyServer.start` takes a `CanvasSource` in place of `web`. `placementName` is now
  `Placement.name`, in `galley_core`.
- A round's placements naming a mark that is not there is refused naming both files: the
  placements, and the mark's file to put back.
- `POST /api/marks` with `at` given as a pin's `{"dx", "dy"}` is 400, saying to give `[x, y]`.
- A new dependency, `crypto`, for the SHA-256.

## 0.3.7

From the first app to call `galley serve`, and for the canvas:
- `galley withdraw <mark> --note --by`, and `POST /api/marks/<id>/events` with
  `{"event": "withdrawn"}`: the supported way to take back a test mark or a duplicate, in
  place of deleting its file. Only whoever raised the mark may.
- A galley that does not hold together (a placement naming a deleted mark, a mark or record
  that does not read) is `Refused.damaged`, naming the file: 500 from the server, not a 400
  that blames the request, and refused when `galley serve` starts. `Refused` and
  `RefusalKind` moved to `refused.dart`, still exported.
- `POST /api/marks` takes `node` and `at` together: that widget, pinned where it was clicked.
  A point outside it is 422. `AtNode` has an optional `at`.
- A refused event says the core's reason, which for a withdrawal by someone else names who
  raised the mark.

## 0.3.6

Fixes from the first app to call `galley serve`:
- A refusal says what kind it is, and the server answers it as such: 422 for a well-formed
  request that cannot be (a blank note, a frame the round lacks, a commit that is not one),
  404 for a mark that is not there, and 409 only for an event the mark's status does not allow.
  0.3.5 answered all of them 409. `Refused` now has four constructors, one per `RefusalKind`.
- `POST /api/marks` takes the frame as its key string, the form a mark's JSON carries, as well
  as an object of axes.
- The server answers on `::1` as well as `127.0.0.1`, at the same port.

## 0.3.5

- `galley serve`: the galley over HTTP on loopback, for the canvas (DESIGN D13). It serves the
  rounds' files, every mark as a work item, a new mark, and an event on a mark, all through the
  same `LocalGalley` as the commands. A request whose Host is not loopback is refused, as is a
  POST that is not JSON. Event times are the server's, and a fix's commit is stored in full.
- `GalleyServer` is public, and `LocalGalley.workItems` takes `imageAt` to name an image.
- `LocalGalley` takes the app's `repository`, and `fullCommit` is the check `answer fixed`
  makes.

## 0.3.4

Fixes from the first app to run `pack`:

- `galley pack -- <args>` passes the args to `flutter test`, so a galley test skipped by its
  tag runs with `-- --run-skipped`. Before, `pack` could not run it at all.
- A `--flutter` that is not an executable (`"fvm flutter"`) is refused with exit 1 and says to
  give one executable, instead of crashing with exit 255.
- A refused event says the verb: "cannot be answered now", not "cannot be answer now".
- `pull --json` image paths are normalized: no `/./` when `--app` is `.`.
- `LocalGalley`, the service under the commands (raise, record, work items), is public, for
  `galley serve` to share. A blank note given to `mark` is now refused with exit 1, as the
  service refuses it, not 64.

## 0.3.3

- First release. The `galley` command keeps a galley in `.galley/` (DESIGN D12): `pack` runs
  the app's galley test into a new round and carries every mark into it; `mark` pins a note to
  a widget of the latest round; `pull` (and `pull --json`) lists the open marks and where each
  one is now; `answer` (fixed with a commit, wont-fix or question), `verify` and `reopen`
  append to a mark's history, which is never rewritten.
