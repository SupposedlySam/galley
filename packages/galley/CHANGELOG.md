# Changelog

All notable changes to this package. It follows [semantic versioning](https://semver.org): before
1.0, a minor version is a breaking change, and every other release, new features included, is a
patch (DESIGN D8).

## 0.8.3

- Added: colour emoji (DESIGN D45). Galley loads the machine's emoji font, `Apple Color Emoji`
  on macOS or `Noto Color Emoji` on Linux, and draws emoji from it wherever the app's style
  names it in `fontFamilyFallback`, as in its theme. Frames of an app that already names one
  change.
- Added: emoji drawn as boxes are an `emoji-font` finding on their frame, saying what to name.

## 0.8.2

- No change.

## 0.8.1

- No change.

## 0.8.0

- No change.

## 0.7.3

- Fixed: taking a frame down pumps 200 ms of fake time (DESIGN D46), so a controller that
  cancels its timer on the next tick, or from an async stop, no longer fails the frame's test
  with "A Timer is still pending". A timer that is never cancelled still fails.
- Added: a host can set the after-tap depth per scenario (`afterTapDepthFor`) and name the
  subtree whose taps are captured (`afterTapScopeFor`), so a scenario that mounts the app's
  shell need not capture every tab (DESIGN D48). A tap outside the scope is still followed and
  says where it leads; only its after-state is not captured. A round claims `after-tap` when
  any scenario captures them. Both default to what a host did before.
- Fixed: a run filtered with `--name` or `--plain-name` no longer reports the frames the filter
  left out, or their after-states and pages, as missing (DESIGN D49). `planned` is the frames
  that ran plus what they captured, and the summary says how many of the host's frames were
  left out.

## 0.7.2

- No change.

## 0.7.1

- No change.

## 0.7.0

- Changed: a round's `round.json` is format 1 (DESIGN D39). It names the producer (`flutter`,
  its framework version and `dart <version>`), what the round supplied (`after-tap` and
  `scroll-pages` only when the host asks for them) and `hotspotId: source`. Every hotspot
  writes its `site`. No host changes a line.
- Changed: `GalleyScenario` is core's `ScreenScenario`, and a round's frames are planned by
  core's `planScreens`. Every frame key is what it was (a test pins them).

## 0.6.10

- Changed: supports Flutter 3.47.4 (Dart 3.13.3) and later, down from 3.50.
- Fixed: the recorder reads a widget's creation location through the widget inspector's
  serialization, which answers on every supported Flutter. `dart:developer`'s
  `CreationLocation.of` answers null for every widget on Flutter 3.47, so every tree there was
  the root alone. A recorder that can read no location still refuses, as before.

## 0.6.9

- No change.

## 0.6.8

- No change; released with 0.6.8.

## 0.6.7

- No change; released with 0.6.7.

## 0.6.6

- No change; released with 0.6.6.

## 0.6.5

- No change; released with 0.6.5.

## 0.6.4

- No change; released with 0.6.4.

## 0.6.3

- No change; released with 0.6.3.

## 0.6.2

- No change; released with 0.6.2.

## 0.6.1

- No change; released with 0.6.1.

## 0.6.0

- No change; released with 0.6.0.

## 0.5.35

- No change; released with 0.5.35.

## 0.5.34

- Each frame records a digest of its semantics tree (`semanticsDigest`): what a screen reader
  says, what a tap finds, and where. None when its two renders read differently, or on an error
  frame (DESIGN D37).

## 0.5.33

- No change; released with 0.5.33.

## 0.5.32

- No change; released with 0.5.32.

## 0.5.31

- No change; released with 0.5.31.

## 0.5.30

- No change; released with 0.5.30.

## 0.5.29

- No change; released with 0.5.29.

## 0.5.28

- No change; released with 0.5.28.

## 0.5.27

- No change; released with 0.5.27.

## 0.5.26

- No change; released with 0.5.26.

## 0.5.25

- No change; released with 0.5.25.

## 0.5.24

- No change; released with 0.5.24.

## 0.5.23

- No change; released with 0.5.23.

## 0.5.22

- No change; released with 0.5.22.

## 0.5.21

- A tap whose handler throws after an await no longer fails the frame's test outside Galley's
  capture (DESIGN D31). flutter_test's zone reported the error to a handler Galley had replaced,
  then asserted it had seen it, so the round lost the frame. Galley now runs each render and
  follow in its own guarded zone: while it is open, such an error is the follow's unknown lead
  or the frame's error, saying what threw. One thrown later, from a timer the app started,
  fails that frame's test and names what threw.

## 0.5.20

- A frame's test has no time limit (DESIGN D28). A slow cold open used to cross flutter_test's
  ten-minute default, and every frame after it was lost. A capture that throws is now an error
  frame that says what threw, and the frames after it are still captured.
- A followed tap compares the screen's raw pixels instead of encoding a PNG and hashing it
  (DESIGN D29): about 4.6 ms a look instead of about 112 ms on a 1080x2400 screen. The results
  are the same. Kept frames still write their PNG and hash.
- On a page below the fold, a tap's lead is kept for each device, text scale and language
  (DESIGN D30). A target's id numbers the targets in view, and a page shows other rows on another
  view, so a lead found on one device was another row's on the next. A frame after a tap on a
  page then landed somewhere other than where its lead said, and was an error.

## 0.5.19

- What each frame cost is written to `costs.json` beside the round (DESIGN D27): its wall time,
  renders and taps followed, and the time in mounts, settles, freezes (settles that ran out the
  10 s budget) and captures, with rendering it twice kept apart from following its taps. The
  summary says the round's total, the share spent waiting out screens that never settled, and the
  five costliest frames. The records do not change.

## 0.5.18

- `GalleyHost.opensByTapOnly(Uri)`, false by default, names a screen that shows state the
  screen before it built in memory, which no uri carries (DESIGN D26). Within `afterTapDepth`,
  a tap to it is captured: the screen after the tap, landing at the tap's uri, rendered twice,
  with its own taps followed. The record's `uri` is that screen's, and `FrameRenderer.render`
  takes the uri it is to land at (`landsAt`).
- A tap that lands back at the uri of the screen before the last tap, showing what it showed,
  is a `GoesBack`, as within one screen; landing there showing anything else, it leads there.

## 0.5.17

- What is below the fold is captured as pages (DESIGN D25). Every frame records how far its
  screen's main scroll view goes on (`FrameRecord.below`), and a host that overrides
  `GalleyHost.scrollPages` gets that many pages of each screen, each scrolled down seven eighths
  of the view from the one before, rendered twice and with its taps followed. It defaults to 0,
  so a round is as it was in 0.5.16 but for `below`.

## 0.5.16

- The screen after a chain of taps is captured, to a depth the host sets
  (`GalleyHost.afterTapDepth`, DESIGN D23). It defaults to 1 while `captureAfterTaps` is on, so
  a round is as it was in 0.5.15; 2 captures a sheet opened from a menu, and so on. A tap that
  goes back is judged against the screen one tap back.

## 0.5.15

- The taps of a screen after a tap are followed, one level (DESIGN D23), once per screen after
  that tap. Each leads to another uri, back to the screen before the tap (`GoesBack`), to
  nothing, or to a change in place that is not captured. Until now each was `LeadUnknown("not
  followed: …")`. On the first adopting app's round, a round follows about 2.9 times as many
  taps.
- A target is tapped where a hit test reaches what carries its tap (`TapTarget.at`), not
  always its middle: a dialog's barrier is tapped outside the dialog, and closes it.

## 0.5.14

- The recorder records the part of each widget its ancestors' clips leave, from the render
  tree's `describeApproximatePaintClip` (DESIGN D6). `Clip.none` clips nothing.

## 0.5.13

No change; released with 0.5.13.

## 0.5.12

No change; released with 0.5.12.

## 0.5.11

- After-states (DESIGN D23): for every tap that changes the screen in place (a dialog, a sheet,
  a menu, its own state), the packer captures the screen once it has settled and renders it as
  its own frame. Its taps are not followed; they say so.
- `GalleyHost.captureAfterTaps` (default true) turns this off. The manifest's planned count
  includes the after-frames.

## 0.5.10

No change; released with 0.5.10.

## 0.5.9

No change; released with 0.5.9.

## 0.5.8

No change; released with 0.5.8.

## 0.5.7

No change; released with 0.5.7.

## 0.5.6

- **A tap that changes only what is out of view reads "changes here"**, not "stays here". A
  row at the foot of the view that opens a part below it changes no pixel in view; the
  preview now compares the app's recorded widgets as well as the pixels (DESIGN D21).

## 0.5.5

No change; released with 0.5.5.

## 0.5.4

- A frame whose two renders find different things to tap (one only in one render, or a label
  or a place that changed) is an error naming the target, as a pixel difference is (DESIGN
  D21).
- A frame whose screen throws as it is taken down (a `dispose` that throws) is an error saying
  so, and a tap whose destination throws that way is unknown, saying where it went. Before,
  Flutter reported it after the frame's record was written as rendered: its test failed, and
  the round counted 0 errors (DESIGN D21).
- A button inside a card that merges it into one semantics node is tapped, and shown as a
  hotspot, where the button is. Before, the card's middle was tapped, which missed a button
  low in the card, and the tap was recorded as staying on the screen (DESIGN D21).

## 0.5.3

- A frame's record lists its **hotspots**: each place the app's semantics offer a tap, with its
  rect, its label and where tapping it went (another uri, a change in place, nothing visible, or
  unknown and why). Each is tapped in a fresh mount of its frame, once per screen and platform,
  and at most 40 per frame; the rest are recorded as not explored (DESIGN D21). A pack takes
  longer by one mount for each tap it follows.

## 0.5.2

- No changes. Released with `galley_server` 0.5.2, whose push survives the server's rate limit.

## 0.5.1

- No changes. Released with `galley_front` 0.5.1, which says which release is running
  (`GET /version`).

## 0.5.0

- No changes. Released with `galley_zonai` 0.5.0, which lets only an owner make a galley
  (DESIGN D8, D19).

## 0.4.0

- No changes. Released with `galley_cli` 0.4.0, which moves Galley's server to zonai (DESIGN D8).

## 0.3.12

- `GalleyHost.screenNames`: what reviewers call the app's screens, by the uri a scenario lists,
  such as `{Uri.parse('/bloom'): 'The Batch'}`. The packer records each in its frames'
  `screen_name`; frame keys do not change. A uri no scenario lists, or a blank name, refuses
  the round, naming the uri. `GalleyFrame.screenName` carries it to `mount`.

## 0.3.11

- No changes. Released with `galley_cli` 0.3.11 (DESIGN D8).

## 0.3.10

- The packer records each frame's `pixels`, a SHA-256 of its width, height and RGBA bytes, from
  the render it checked twice (`FramePixels.digest`), so a later round can say which frames
  changed (DESIGN D17). It depends on `crypto`. The round's files are otherwise the same.

## 0.3.9

- A widget's source location is recorded as a path inside the app's package
  (`lib/screens/home.dart`), not the absolute `file://` URI the compiler records. A round no
  longer carries the machine's paths to its reviewers, and two checkouts of an app record the
  same location (DESIGN D6). `pull --json` lists it the same way: relative to the app's root.

## 0.3.8

- No changes. Released with `galley_core` and `galley_cli` 0.3.8, and the canvas (DESIGN D8).

## 0.3.7

- No changes. Released with `galley_core` and `galley_cli` 0.3.7 (DESIGN D8).

## 0.3.6

- No changes. Released with `galley_cli` 0.3.6 (DESIGN D8).

## 0.3.5

- No changes. Released with `galley_cli` 0.3.5 (DESIGN D8).

## 0.3.4

- No changes. Released with `galley_cli` 0.3.4 (DESIGN D8).

## 0.3.3

- No change to the renderer. Released with `galley_cli` 0.3.3, which runs this package's galley
  test to pack a round (DESIGN D12).

## 0.3.2

- The round now has a `round.json`: the commit the app was rendered from, whether its tree had
  uncommitted changes, the Flutter version and the time. Outside git, the commit and tree state
  are written as unknown with git's reason, and the round still packs.

## 0.3.1

- The round's `index.json` is written through galley_core's `RoundManifest`. Its content is
  unchanged.

## 0.3.0

- New finding, `broken-word-unseen`: a word broken across lines in text that was laid out but is
  not in the picture, such as a lazy list's rows below the fold or text under a clip. Those
  breaks were reported as `broken-word` before, so a card could list a word its frame did not
  show. A frame's `broken-word` count can therefore fall, and `broken-word-unseen` is new.

## 0.2.1

- Fix: `broken-word` found no breaks in a face whose glyph boxes are taller than its line, which
  is common for display faces at a large text scale. Galley now places the two carets at each
  offset, one on each side of a possible break, and compares their x. Text that is centered,
  right-aligned or right-to-left, and lines that mix font sizes, are tested.

## 0.2.0

- New finding, `broken-word`: a line break that falls inside a word, such as a label too wide
  for a small phone at a large text scale. It lists the words with `|` where they broke. A
  round that had no findings may now have some; nothing that passed now fails.
- The README shows how to keep a round out of a plain `flutter test` with a tag.

## 0.1.3

- A round ends with one line saying how many frames rendered and where they went. Without
  `GALLEY_OUT` the line says nothing was written and how to keep the round. Before, such a run
  passed with no files and no word about why.
- `GalleyHost.mount` says that a test of the app's own, pumping one mounted app after another,
  needs a new key above each, as Galley uses.

## 0.1.2

- Fixed: a `mount` that awaited real work (a file write, a database a fake opens) hung the
  run with no output. `mount` now runs on the real clock, in `tester.runAsync`.
- A mount that does not finish within 30 s of real time is an error card naming the frame,
  not a stalled run. `FrameRenderer.mountBudget` sets the budget.

## 0.1.1

- Licensed under the MIT License.

## 0.1.0

First release: the renderer.

- `GalleyHost`, `GalleyScenario` and `GalleyFrame`: an app's whole integration.
- `GalleyAxes`: devices, text scales, brightness, platforms and locales, applied through
  Flutter's test hooks and reset after every frame.
- `galley(host)`: one test per planned frame, each rendered twice. A difference is an error
  that names the widget that changed. With `GALLEY_OUT`, writes `index.json` and a PNG, tree
  and record per frame.
- The landing is read from the app's `Router` and checked against the frame's uri.
- The app's fonts and Roboto are loaded, network images are drawn as placeholders, and
  animations that never settle are frozen after 10 s. Each workaround is a finding on the frame,
  as are pixels the app never paints.
