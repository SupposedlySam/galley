# Proposal: an open round format, so Galley reviews more than Flutter apps

**Status: accepted 2026-12-08 for Flutter and the web; React Native is not in v1.** Success is
one format that the Flutter producer and a web producer both write, reviewed in one canvas. A
React Native producer is kept below as a sketch, so v1 does not rule it out. Drafted 2026-12-08
by Galley's owner, with sections 3 and 5 (web, React Native)
contributed by the owner of a web app that would adopt it.

## 1. Goals and non-goals

**Goal.** A reviewer reviews a web app (React or Next.js) the way they review a Flutter app
today: every screen × state × surface as a frame, marks pinned to elements, answers, verdicts,
and marks that carry forward across rounds. Everything after the capture is shared: the core,
the CLI, the server and the canvas.

**The bet.** The seam is the **round**, which is already a directory of JSON and PNGs read by
code that does not import Flutter. Make that directory a versioned, documented format. Make each
platform's capture a **producer** that writes it.

**Non-goals.**
- A second implementation of the core in another language. Planning, frame keys, anchors and
  re-anchoring stay in Dart, once (DESIGN D1).
- A producer that renders in Galley's own runtime. Each producer runs where its app runs:
  `flutter test`, a browser driven by Playwright, a simulator.
- Designing motion review. Section 7 reserves room for it and no more.

## 2. The round format

### What is already neutral
Read from `galley_core` (2026-12-08):
- **The element tree** (`frame_tree.dart`). A node has `type`, `indexPath` and `rect`, and
  optionally `key`, `semanticsLabel` and `location`. Nothing requires a source location.
- **Anchors and re-anchoring** (`anchor.dart`, `reanchor.dart`, DESIGN D6). This is a ladder of
  evidence matchers: key, then source location, then label, then type path, then rect. Each
  matcher says whether it *applies* to an anchor. An anchor captured without a key is not
  matched by key, which is different from "no node has its key". A producer that cannot give a
  rung leaves it out, and the confidence reported says so.
- **Frame keys** (`frame_key.dart`, D5) are axis values, never pixels. **Planning**
  (`plan.dart`, D9) is pairwise cover over axes, with the subject counted as a factor.
- **Landings** are URIs, or unknown with a reason. **Findings** are open `kind` strings with a
  message and an optional rect (`record.dart`).

### What is Flutter's, and what replaces it
| Today | Where | In the open format |
|---|---|---|
| `round.json` `flutter: <version>` | `provenance.dart:107` | `producer: {name, version, runtime}`, each one recorded or unknown with a reason, as today |
| Hotspot id is the creation site, `lib/home.dart:40:12#0` | `hotspot.dart:36` | An id from one rung the producer declares (source location, key or test id, accessibility path), fixed within a format major, because it is part of frame keys (3.4) |
| `DeviceProfile`: physical pixels, ratio, padding, gesture insets | `device.dart:55` | A **surface**: a viewport in logical pixels, a pixel ratio, optional insets, and where the figures came from. A phone is a surface with insets; a browser width is one without |
| `platform` axis values (android, ios) | frame keys | Open values, declared by the producer (android, ios, chromium, webkit…) |
| `record.semantics`, a digest of Flutter's semantics tree | `record.dart:301`, D37 | A digest of the producer's accessibility tree, with the tree it came from named |
| Finding kinds (`frozen`, `missing-font`, `network-image`, `broken-word`, `unpainted`, D10) | `record.dart:102` | A registry. Shared kinds keep their names, and a producer-specific kind is namespaced (`flutter.default-font`) |

**The hotspot id is the one real dependency.** Today D21 (a tap followed once per screen) and
D23 (a mark after a tap finding its tap again) rest on the source location, and the id is part
of the key of every frame after the tap. A producer without locations needs another stable id,
and 3.4 says what may build one.

### Obligations, not code
What today is Flutter code becomes an obligation every producer meets: render twice and
compare (D4), count a planned frame not written as missing (D28), report what was faked as a
finding (D10), and keep a capture that throws as an error frame (D28). They are listed as MUSTs
in 3.3.

### Versioning and conformance
- `round.json` gains `format: <major>.<minor>`. A reader refuses a major it does not know, and
  says which it read. Within a major it **keeps unknown fields and ignores them**, so nothing a
  newer producer wrote is erased.
- **Capabilities** are declared in `round.json`, from the registry in 3.2. The canvas says
  what a round cannot show ("this producer records no tap targets") rather than showing
  nothing. An unknown is never nothing.
- **A JSON Schema per file, plus fixture rounds** as the conformance suite. `galley pack
  --check <dir>` validates a producer's output against them. The fixtures are rounds the Flutter
  producer writes today, mapped to the format.

  *Amended when built (2026-12-07):* the conformance check is the core's readers, not a JSON
  Schema beside them. `galley pack --check <dir> --dry-run` reads the round as Galley will, and
  names every field no reader read (`JsonReads`): refused in a round of a format this Galley
  writes, a note in one of a newer minor. A schema written by hand would be a second definition
  of the format, and the first of the two to drift is the one nothing runs; the readers are run
  on every round. The fixtures are a round written as a web producer would
  (`packages/galley_core/test/fixtures/rounds/web`) and the Flutter producer's own, checked in
  `packer_test.dart`. Schemas generated from the readers, for a producer's editor or types,
  are left until a producer asks for them.

## 3. The producer contract

Normative words (MUST, SHOULD, MAY) are used as in RFC 2119.

A producer is whatever runs the app and writes a round. Galley never runs inside it. The boundary is a directory on disk plus four CLI calls. There is no socket, no handshake beyond a version check, and no shared runtime.

### 3.1 Lifecycle
1. **Check.** Run `galley --version --json`. The shim refuses if `format.read` does not include the format version the producer writes. This is the Percy-style health check.
2. **Plan.** Run `galley plan --axes <file>`, giving the scenarios and their screens (as paths), the axes with their values (surfaces, themes, locales…, reference value first) and any variants. The core returns the frame keys to render, each with its values, scenario, uri and whether it is essential. This is the only call before rendering, so planning (D9) and frame keys (D5) stay in the core: Flutter plans through the same `planScreens`.

   *Amended when built (2026-12-07):* the file does not carry capabilities, since no v1 capability changes the plan (`after` and `scroll` frames are added while rendering, D23 and D25). It refuses a field it does not read, unlike a round: it is written for this one call, so an unread field is a typo, and a misspelt `variants` read as "none" would plan a round that silently leaves them out. A producer may not declare the axes `scenario`, `screen`, `after`, `scroll` or `variant`.
3. **Render.** Into a staging directory, the producer writes one entry per planned key: a frame, or an error frame naming why. This step is the producer's alone.
4. **Pack.** `galley pack --check <dir>` checks the round as § 2 says (amended) and against the obligations in 3.3. It then swaps the round in atomically, so a failed run never replaces a good round.
5. **Push.** `galley push`, as today.

### 3.2 What a producer declares
`round.json` carries `producer {name, version, runtime}`. It also carries `capabilities`, a list of strings drawn from a registry. A producer leaves out what it cannot supply, and the core skips any anchor or hotspot rung that needs it.

| capability | meaning |
|---|---|
| `tree` | element tree with rects |
| `source-location` | `file:line:col` per node |
| `keys` | stable author-given ids (key, testID, data attribute) |
| `a11y` | accessibility label per node and a tree digest |
| `hotspots` | tap targets, with identity (3.4) |
| `after-tap` | frames reached by following hotspots (D23) |
| `scroll-pages` | a frame per scroll stop (D25) |
| `fake-time` | settling under controlled time |
| `motion` | reserved; see the motion section. No producer may claim it under v1 |

### 3.3 Obligations (each one is checked by `pack --check` where it can be)
- A frame MUST render identically twice, or be written as an error frame that names the cause (D4).
- A planned key that has no frame and no error frame counts as **missing**, never as skipped.
- A frame MUST be the settled state. A producer with `fake-time` settles by advancing its clock. Without it, the producer states its settle rule in `producer.settle`, for example `"network-idle+2-raf"`.
- A thrown render is kept as an error frame with its message and stack, never dropped (D28).
- Rects are in logical pixels of the declared surface. The PNG is at `surface.ratio`.
- Findings use registry kinds. A producer-specific kind is namespaced with a `.`, for example `web.console-error` or `rn.redbox`: a kind is an id, and an id holds letters, digits, `_`, `-` and `.` only (`FrameKey.isValidId`).

### 3.4 Identity without source locations
Anchors use one ranked ladder, and the record names the rung that matched:
1. `key`: an author-given stable id
2. `source`: `file:line:col`, plus the order among that node's targets (today's form)
3. `a11y`: role plus label plus the ancestor path
4. `rect`: the last resort, which the reviewer should be told is fragile

A producer emits every rung it has. Re-anchoring (D6) already picks the best rung that applies.

**Hotspot ids are stricter, because they are part of frame keys.** A frame after a tap has the
tap's id in its key's `after` axis (`frame_key.dart:85`), and a frame key is what a mark carries
forward on (D5). So:
- **One derivation per producer, declared** in `round.json` as `hotspotId: key | source |
  a11y`, and fixed within a format major. If the rung were chosen per hotspot, a `testID`
  added to one button would rekey every screen after it, and every mark on those screens would
  lose its frame.
- **Never `rect`.** Every layout change would rekey the screens after the tap.
- **An `a11y` id carries no copy.** It is the role, the ancestor path and the order among
  siblings, and not the label. With the label in it, a copy edit ("Buy" becoming "Add to cart")
  would rekey every screen after the tap, once per locale. The label is still written beside
  the id, where D23 uses it to tell candidates apart.
- **A hotspot without the declared rung is not followed, and says so.** A button with no
  `testID` under `hotspotId: key` is written as a finding, `unidentified-hotspot`, with its
  rect. It is never skipped silently, and never given an id from another rung, which would be
  the per-hotspot rekey ruled out above. A Flutter hotspot always has the `source` rung: its
  id is the nearest app widget with a creation location, or "outside the app".
- **`site` is written, not parsed.** Today D23 finds a tap whose id moved by its `site`: the id
  with line and column cut off by a regex (`hotspot.dart`, `round.dart:394-415`). v1 writes
  `site` beside `id`, and the producer says what is stable for its rung. A 0.6 round is read
  with `site` computed as today.

Checked against 0.6 rounds: their ids are all of the `source` rung and keep their exact
strings, so their frame keys, D21's one follow per screen and D23's carry-forward are
unchanged.

### 3.5 Surface (replaces the phone-only DeviceProfile)
`surface {id, kind: phone|tablet|foldable|desktop|browser, viewport {w,h}, ratio, insets?, platform?, input: touch|pointer|both}`. A web surface has no insets. A phone keeps them. `platform` is optional and open (ios, android, web…).

## 4. Sharing the core

**The core is the `galley` CLI, a compiled Dart binary.** Producers call it and never
reimplement it:
- `galley plan --axes <file>`: the frames to render. Planning stays in the core.
- `galley pack --check <dir>`: validates a round the producer wrote.
- `galley push`: as today.
- `galley --version --json`: the format majors the binary reads and writes, so a thin shim can
  refuse a mismatch before rendering anything. This is modelled on Percy's SDKs, which check the
  CLI's health and version before posting.

**The browser is already covered.** The canvas (`galley_web`) is Dart compiled for the web, and
it imports `galley_core` today. So the core runs in a browser from the same source, with no
second build that could drift. A browser-side producer would need a JS or WASM build of
`galley_core`, and that would be a build of the same source, not a port.

**Costs, stated.**
- `dart compile exe` cross-compiles to Linux only, so macOS and Windows binaries need native
  CI runners.
- An npm wrapper that installs the right binary (the esbuild pattern) breaks with
  `--ignore-scripts` together with `--no-optional`, and with `node_modules` copied across
  operating systems. It must say so when it fails, not fail silently.
- Rejected: a TypeScript port of the core. Two implementations of anchoring would drift, and
  carry-forward is exactly what must not drift.
- Rejected: a long-lived socket protocol between producer and core. A directory needs no
  handshake, survives a crash, and can be inspected by hand.

## 5. Producers

### Flutter
This is today's `galley` package, refactored onto the contract. Its behaviour is unchanged: it
already writes everything the format holds.

### Web (Playwright)

- **Runner.** Playwright drives headless Chromium, with WebKit and Firefox optional as surfaces. It renders against a production build (`build` + `start`), never a dev server, so dev overlays do not reach the frames.
- **Tree.** Walk the DOM in the page and keep visible elements with their rects (`getBoundingClientRect`, scroll-adjusted). Use the tag or component name as `type` and the child order as `indexPath`.
- **Source locations.** React 19 removed `_debugSource`. An optional build plugin (Babel or SWC) stamps `data-galley-src="file:line:col"` on host JSX elements in test builds only. Without it, the producer simply does not claim `source-location`.
- **Keys.** `data-testid`, or a configurable attribute.
- **Accessibility.** Playwright's accessibility snapshot provides the labels and the tree digest.
- **Hotspots.** Clickable elements: links, buttons, `[role=button]`, and elements with click handlers. Identity comes from the ladder in 3.4. `after-tap` clicks each one in a fresh context.
- **Settling.** Use `page.clock` for fake time where the app allows it. Then wait for fonts, network idle and two animation frames. Pin WebGL and canvas content (fixed seed, fixed step) or declare it noisy, and let `pack --check` measure it.
- **Scroll pages.** Step one viewport at a time, and let scroll-driven animations settle at each stop rather than disabling them.
- **Delivery.** A small npm package that holds only the producer. It calls the Galley binary, delivered esbuild-style, and runs the version check from 3.1.

### React Native (not in v1: a sketch, so the format does not rule it out)

- **Runner.** Detox on a simulator or emulator. Maestro is a later alternative. Each device profile maps to a surface with insets.
- **Tree.** Read the view hierarchy that Detox exposes (unverified for every field; confirm at design review). Use the native view type plus the React component name where the hierarchy gives it.
- **Source locations.** The same build plugin, emitting a prop that is carried to native as `testID` or `nativeID` suffix data. Otherwise no `source-location`.
- **Keys.** `testID`.
- **Accessibility.** `accessibilityLabel` and the role from the native accessibility tree.
- **Screenshots.** Device screenshots at the native ratio. The status bar is frozen (`simctl status_bar override` on iOS, demo mode on Android).
- **Settling.** There is no clock control by default, so declare a `settle` rule (idle bridge plus N frames). An app may opt in to fake timers through a test entry point.
- **Risk.** Simulator renders differ between machines and OS versions more than headless browsers do. Producers SHOULD record `runtime` precisely (OS, simulator image) so that comparisons stay like for like.

## 6. Migration

A 0.6 round is a format 1.0 round with one rename. A reader maps `flutter` to
`producer: {name: flutter, version}`, with `runtime` unknown, and reads its hotspot ids as the
`source` rung. Its capabilities are **unknown**, with that reason, and not filled in: which of
them a 0.6 round had depended on its version and its host, and `round.json` recorded neither
(amended when built, DESIGN D39). A 0.6 hotspot is read with the `site` its id gives, and a 0.6
device as a surface whose kind is derived from its size.
- No adopter changes a line: the host file (D2′) is untouched.
- Under DESIGN D8 this is a minor version (0.7), because the files written change. Readers
  keep reading 0.6 rounds, and the server's stored rounds are read through the same mapping.
  Nothing is rewritten in place.

## 7. Open questions, and reserved room

**Open.**
- Where a non-Flutter surface's figures come from (browser widths are a choice, not a spec
  sheet), and how a frame shows that.
- Whether hotspot ids from different rungs can meet in one round, and what D21 does then.
- Who maintains the web producer, and where it lives.

**Reserved, not designed: motion.** Frame-by-frame review of an interaction: navigation
transitions, a menu opening, a scroll, an edge back-swipe, pull-to-refresh. It may become a
sub-product of its own. Format 1 must not rule it out, and nothing more is decided:
- A frame may later be a **timed sequence**, not one image.
- The **trigger** that started it (tap, drag, edge swipe, scroll) has a place in the record.
- `motion` is a declared **capability**.
- A mark's anchor may later carry an optional **time**.

The model already points this way. A D23 frame, "the screen after a tap", is the end state of a
trigger. Its key's `after` axis already names the trigger chain, so a timed sequence would be
that frame with its in-between kept. No capture method, canvas UI or per-platform feasibility
is proposed here.

## 8. Build order

Each step is released on its own, and the Flutter producer's rounds keep carrying marks
forward at every step.
1. **Format 1 in the core**, a minor release (0.7, D8): `format`, `producer`, `capabilities`,
   `hotspotId` and a written `site`, and the surface in place of the phone-only device. 0.6
   rounds are read through the mapping in section 6.
2. **The contract made checkable:** a JSON Schema per file, fixture rounds, and
   `galley pack --check <dir>` for a round another producer wrote.
3. **`galley plan --axes <file>`**, so a producer that is not Dart plans through the core.
4. **The canvas says what a round's capabilities leave out**, rather than showing nothing.
5. **The CLI as a binary a web producer can install**, for macOS and Linux first.
6. **The web producer**, on Playwright, proven on a small React app in this repo's tests, then
   on a real site.
