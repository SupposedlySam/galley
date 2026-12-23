# Changelog

All notable changes to this package. It follows [semantic versioning](https://semver.org): before
1.0, a minor version is a breaking change, and every other release, new features included, is a
patch (DESIGN D8).

## 0.8.3

- No change.

## 0.8.2

- No change.

## 0.8.1

- No change.

## 0.8.0

- Breaking: `Galley.giveVerdict` takes `via`, the agent that gave a verdict for its reviewer
  (DESIGN D50). `RoundVerdict.via` keeps it, and its JSON has `"via"` when there is one.
- Added: `ReviewerChange` and `reviewersAfter`, a galley's reviewers kept as changes, and
  `verdictByRefusal`, which refuses a verdict from anyone not a reviewer (DESIGN D50).

## 0.7.3

- No change.

## 0.7.2

- Fixed: every mark entry `galleyChanges` reports says `raised_in`, an event as well as the mark
  raised (DESIGN D41). Only the raising said it, so a reader filtering by feature dropped every
  answer, verification and reopening of a mark raised before its token.

## 0.7.1

- Added: `roundFramesListed(stored)` and `roundTreeListed(stored, key)` list a round that has been
  read, galley or none (DESIGN D42). `framesListed` and `treeListed` call them on the round they
  read, so a staged round and an adopted one are listed by the same code.

## 0.7.0

- Added: `galleyChanges(galley, since:)` reports what changed since a `ChangeToken`: rounds
  finished, marks raised, events on marks and verdicts given, oldest first, with the next token
  (DESIGN D41). It is built from the marks' histories and the verdicts, so it reads a linked
  galley too. A token that does not read is refused as invalid.
- Added: a verdict is taken on the newest round of its own feature as well as on the newest
  round of all (DESIGN D40). `verdictRefusal` takes `feature:` (`Recorded<FeatureOfRound>`), and
  `featureOfRound` reads it; a feature that does not read refuses the verdict, naming why.
- Added: `galleyStatus(galley, feature:)` is one feature's status: its newest round, approval,
  newest approved round, and the marks raised on its rounds, with those whose round is not
  recorded in `featureUnknown`. Every status has `marks`, a count for each state.
- Breaking: `round.json` is format 1 (DESIGN D39). `RoundProvenance` has `format`, `producer`
  (`Producer`: name, version, runtime, settle), `capabilities` (from `Capability.registry`;
  `motion` is reserved and refused) and `hotspotId` (`HotspotIdRung`) in place of `flutter`.
  A major it does not read is refused, naming it. Fields it does not read are kept in
  `unread` and written back.
- Added: a round from before format 1 is read through a mapping. `flutter` becomes the
  producer's version, the runtime and capabilities are unknown with the reason, and the
  hotspot ids are `source`.
- Added: `Hotspot.site` is written beside the id, and read when present. A hotspot without
  one gets the site its id gives (`Hotspot.sourceSite`), as before.
- Added: `DeviceProfile` is the format's surface (`typedef Surface`), with `kind`
  (`SurfaceKind`, derived from the size when not given), `input` (`SurfaceInput`) and an
  optional `platform`. `DeviceProfile.browser` builds a viewport from logical pixels.
- Added: `planScreens`, `ScreenScenario`, `ScreenFrame`, `screenId` and `PlanRequest`. This is
  the one derivation of a round's frames from scenarios, screens, axes and variants, moved here
  from `galley` so that a producer that is not Flutter plans the same frame keys through
  `galley plan`. A reserved axis id (`scenario`, `screen`, `after`, `scroll`, `variant`) is
  refused.
- Added: `RoundCheck` judges a round a producer wrote before it is adopted. It must read as a
  stored round does, say its format and what it supplied, state a settle rule when it claims
  no `fake-time`, and hold nothing a capability it does not claim would supply (and, when it
  claims `hotspots`, record them on every rendered frame). A planned frame not written is a
  note, never a refusal (DESIGN D28).
- Added: `JsonReads` records which fields every `JsonReader` read. `RoundCheck` uses it to name
  each field no reader read, such as a misspelt `semantics_label`: refused in a round of a
  format this Galley writes, a note in one of a newer minor.
- Added: `roundsListed`, `roundFor`, `framesListed` and `treeListed`, the documents
  `galley rounds`, `frames` and `tree` print.
- Changed: `workItems(imageAt:)` is an `ImageNamer`, which may be asynchronous, so a caller can
  fetch an image before naming it.

## 0.6.10

- Changed: Dart 3.13.3 and later, down from 3.14.

## 0.6.9

- No change.

## 0.6.8

- No change; released with 0.6.8.

## 0.6.7

- No change; released with 0.6.7.

## 0.6.6

- No change; released with 0.6.6.

## 0.6.5

- Fixed: `galleyStatus` reads each round whole once. The round a feature is compared with
  is often the newest approved one too, and was read twice.
- Added: `touchedIn` takes an optional `read`, so a caller that has read rounds already does
  not read them again.

## 0.6.4

- Added: `Approvals.stillToSpeak`, the reviewers who have given no verdict on a round, in the
  order given (DESIGN D36).

## 0.6.3

- No change; released with 0.6.3.

## 0.6.2

- No change; released with 0.6.2.

## 0.6.1

- No change; released with 0.6.1.

## 0.6.0

- **Breaking:** `FrameChanged` takes `how`, the words for a change no pixel shows, in place of
  `unseen`; `unseen` is now read from it. The words say which tap leads elsewhere and where in
  each round, that a tap was added or dropped, or that what a screen reader and a tap find
  differs. A feature's JSON gives them as `how` (DESIGN D37).

## 0.5.35

- `changesSince`: a frame whose pixels and semantics are the same, and where a tap both rounds
  followed now leads elsewhere, is `FrameChanged(unseen: true)`. A lead not known in either
  round is not compared (DESIGN D37).

## 0.5.34

- `FrameRecord.semantics`: the SHA-256 of what a screen reader and a tap find on a frame. A
  frame whose pixels are the same and whose digest differs is `FrameChanged(unseen: true)`; one
  where either round has no digest is `FrameSame(pixelsAlone: why)`. `sinceCounts` says how many
  of each, and a feature's JSON counts `unseen` and `pixels_alone` and marks an unseen change
  (DESIGN D37).

## 0.5.33

- `ChosenRound`: a round a reviewer chose to compare a feature's round with, said and given in
  JSON (`"chosen": true`) as chosen; `featureTouched` takes `against` (DESIGN D37).

## 0.5.32

- `WorkItems.featureNewest` (`feature_newest` in JSON): with a feature, its newest round and
  what it touched, or why that is not known (DESIGN D37). `touchedIn` says it for `galley status`
  and `workItems` alike. Finding it reads each round's feature newest first, until one carries
  the name.

## 0.5.31

- `ReleaseSaid`: how a Galley server says its release at `/version`, written once for
  the front door, `galley serve`, and the CLI that reads it (DESIGN D19).

## 0.5.30

- `Galley.feature(n)` and `StoredRound.readFeature`: a round's feature from its `feature.json`
  alone (DESIGN D37). `workItems` with a feature, and `featureBase`, read features this way, so
  no round is read whole to filter marks, to say a feature is absent, or to find a base.
  `featureBase` takes `featureOf` in place of `read`; `featureTouched` takes both.
- `FeatureTouched.said` reads "Compared with round N, not approved (no earlier round of another
  feature, or of none, is approved): …", one colon, before the counts.

## 0.5.29

- `FeatureTouched` and `featureTouched`: what a feature's round touched against its
  `featureBase`, with `touches` (added, changed or not compared), `said` and `toJson`. The rule
  the canvas had alone (DESIGN D37). `sinceCounts` moved here from the canvas.
- `GalleyStatus.newestFeature` (`newest_feature` in its JSON): what the newest round's feature
  touched, `{"value": {"base", "counts", "touched"}}`, `{"unknown": why}` when a round it is
  compared with does not read, or null when it names no feature.

## 0.5.28

- `featureBase`: the round a feature's round is compared with, the newest approved round before
  it of another feature or none, said as not approved when none is, or `NoBase` with why
  (DESIGN D37). Reads each round once, newest first, and stops at one that does not read.

## 0.5.27

- `Galley.reviewers()`: who may give a verdict now, by alias, sorted, or why the galley does
  not know (DESIGN D36).
- `GalleyStatus.everyReviewer` (`every_reviewer` in its JSON): every reviewer the galley knows,
  with their verdict on the newest round or null, beside `on_newest` and `reviewers`, which are
  unchanged. `ReviewerOnNewest`.

## 0.5.26

- `workItems(feature:)` says when no round was pushed for the feature (`FeatureAbsent`): the
  features the rounds were pushed for, and each round whose `feature.json` did not read, as one
  that may have been (DESIGN D35). The rounds are read newest first, stopping at the first that
  names it. `WorkItems.ofOtherFeatures` counts the marks a filter left out.
- `optionalUtcTime` on `JsonReader`.

## 0.5.25

- A reviewer's verdict on a round: `RoundVerdict`, approved or changes asked (`VerdictKind`),
  with an optional note, never changed or removed (DESIGN D34). `Galley.giveVerdict` and
  `Galley.verdicts`; `verdictRefusal` refuses any round but the newest finished one.
- `Approvals` adds them up: a round is approved when someone's newest verdict on it approves it
  and nobody's asks for changes. A verdict is not carried forward to a newer round.
- `unresolvedWhen` counts the marks waiting on someone when a verdict was given, from the marks'
  histories (`Mark.statusAt`), and `galleyStatus` says where a galley's review stands.

## 0.5.24

- A round can name the feature it was pushed for: `RoundFeature`, read from the round's
  `feature.json` as `StoredRound.feature`, which is null for a round that names none and
  refused when the file does not read (DESIGN D33).
- `workItems(feature:)` lists only the marks raised on that feature's rounds, and
  `WorkItems.featureUnknown` names the marks whose round of raising is not recorded.

## 0.5.23

- No change; released with 0.5.23.

## 0.5.22

- No change; released with 0.5.22.

## 0.5.21

- No change; released with 0.5.21.

## 0.5.20

- No change; released with 0.5.20.

## 0.5.19

- No change; released with 0.5.19.

## 0.5.18

- `LeadsTo.captured(uri, after)` names the frame a tap to a screen only a tap opens was
  captured in (DESIGN D26), as `ChangesHere.captured` does for a change in place. `Lead.after`
  says it for every lead, null where nothing was captured, and `FrameRecord.after`'s check that
  key and tap agree reads it for both kinds. A `to` with an `after` is read and written; a bad
  `after` is a `FormatException`. An older round has none, so it reads as before.

## 0.5.17

- A page of a screen scrolled down is keyed by its frame's key plus `scroll=<n>` (DESIGN D25):
  `FrameKey.scrollAxis`, `FrameKey.page` and `FrameKey.onPage`. A key with no `scroll` is
  page 0, so no older round changes; a `scroll` that is not a whole number above 0 is refused.
- `FrameRecord.below` says what is below a frame's view (`Below`): how many logical pixels its
  main scroll view goes on, and whether the next page was captured. Null in a round packed
  before 0.5.17, and on an error frame.

## 0.5.16

- A chain of taps keys its frame by every tap in order: `after=<id1>.<id2>` (DESIGN D23).
  `FrameKey.taps` lists them, `FrameKey.afterTap` adds one, and `FrameKey.beforeTap` is the
  key one tap back. A key whose `after` has an empty tap is refused. A one-tap key is as before.
- `FrameRecord.before` is one tap back, so a mark on a chain's frame follows its own tap's move.

## 0.5.15

- `GoesBack`, a lead written `{"same": "before"}`: a tap on the screen after a tap that brings
  back the screen before that tap, as "Don't skip" in a dialog does (DESIGN D23). A galley
  older than 0.5.15 refuses a round that has one, so pack, push and serve with one release.

## 0.5.14

- A widget its ancestors clip has its `visible` part, the clip of its rect, in `WidgetNode`
  (absent when nothing clips it). `allAt`, `deepestAt` and `deepestContaining` find a widget only
  where it is seen, so a click on a bar over a scroll view's clipped content finds the bar
  (DESIGN D6). Pins and re-anchoring still use the whole rect.
- `shortLabel` names a widget by the first line of its label with words on it, cut at
  `labelLength` (60) characters: a card's merged semantics label ran to 15 lines.
- `Hotspot.does` says what a tap does on its own, and `described` reads "label — does", with an
  unknown's reason in brackets, so a reason with its own colon no longer stacks colons.

## 0.5.13

- A mark can be pinned again (DESIGN D24). `Repinned` is an event that records the round, the
  frame, the anchor and the pin; it changes no status and is refused on a closed mark.
  `Mark.lastRepin` and `Mark.pinNow` read it.
- `repinTarget` builds one from a round as `raiseTarget` builds a new mark's pin, in the same
  words; `repinRefusal` refuses one that is not in the newest finished round or names a frame it
  lacks. `placedNow` places a mark from its newest pin unless a newer round placed it, and is
  how every galley lists its marks. `PinnedAgain` is the placement it gives.

## 0.5.12

- A mark on the screen after a tap follows the tap when an edit moves the tap's line
  (DESIGN D23). `Round.carry` looks through the screen it was tapped on for a tap at the same
  `Hotspot.site` (the id without its line and column): one with the same label moves the mark,
  one without is `Unplaced("one tap could be it: …")`, and more than one is `Unplaced`
  with the count. None is `Retired`, as before.
- `Carried.frame`, the frame a mark is in this round (the raised frame when not recorded), and
  `Carried.tap`, the tap it was last seen after. Both are optional in the JSON, so a placement
  or work item written before 0.5.12 reads as before.
- `tapsOf` reads the tap of a mark that does not record it from the round it was raised on;
  `carry` and `carryAll` take it as `tap` and `tapOf`. Work items say `frame` and `tap`, and
  take the image from the frame the mark is in now.

## 0.5.11

- The after axis (`FrameKey.afterAxis`): a frame captured after a tap that changes the screen
  in place is keyed by the frame it was tapped in plus `after=<16 hex of the tap's id hash>`.
- `ChangesHere.captured(after)` names that frame; `FrameRecord.after` is the tap it follows.
- The `Retired` doc says a mark on an after-frame retires when the tapped widget's id (its
  source location) moves (DESIGN D23).

## 0.5.10

No change but the version (`galleyVersion`); released with 0.5.10.

## 0.5.9

- **Places tried** (DESIGN D22): `Tried`, a place a reviewer tapped in the preview that Galley
  had nowhere to go from, as a `TriedHotspot` (a hotspot whose tap the preview could not
  follow) or a `TriedWidget` (a click on no hotspot, the app widget under it, from
  `TriedWidget.at`). `withTried` keeps one place once per reviewer, screen and round, however
  often it is tapped, and every galley keeps by it. `triedRefusal` and `maxTriedLength` refuse
  a place on a frame its round lacks, or past its length, the same way locally and on a server.
- `Galley.tried` and `Galley.tries`. Every implementation in the packages has them; an app
  implements no `Galley`, so this is not breaking.
- `Hotspot.described`, what a tap on a hotspot does in words, and `FrameKey.screenAxis`.

## 0.5.8

No change but the version (`galleyVersion`); released with 0.5.8.

## 0.5.7

No change but the version (`galleyVersion`); released with 0.5.7.

## 0.5.6

No change but the version (`galleyVersion`); released with 0.5.6.

## 0.5.5

No change but the version (`galleyVersion`); released with 0.5.5.

## 0.5.4

- No changes. Released with `galley` 0.5.4, which taps a button merged into a card where the
  button is, and `galley_cli` 0.5.4, whose canvas links to a frame's preview.

## 0.5.3

- `Hotspot` and the sealed `Lead` (`LeadsTo`, `ChangesHere`, `StaysHere`, `LeadUnknown`), and
  `FrameRecord.hotspots`, null for a frame packed before 0.5.3 (DESIGN D21).

## 0.5.2

- No changes. Released with `galley_server` 0.5.2, whose push survives the server's rate limit.

## 0.5.1

- `galleyVersion`, the release every package shares, kept equal to each `pubspec.yaml` by a
  test (DESIGN D8).

## 0.5.0

- No changes. Released with `galley_zonai` 0.5.0, which lets only an owner make a galley
  (DESIGN D8, D19).

## 0.4.0

- Breaking: `Galley.file` answers a `FileAt`, the URL and the headers its fetch carries, not a
  bare `Uri`. A galley on a server sends the user's token in `Authorization`, never in a URL
  (DESIGN D19).
- `Sha256.isName`: the one form a SHA-256 names bytes in, 64 lower-case hex digits, shared by
  frame records, the server's judge and the client of its files.
- `MemoryRoundFiles`: a round's files held in memory, for tests.

## 0.3.12

- `FrameRecord.screenName`: what the app calls the frame's screen, for reviewers. Shown, never
  matched on: the frame key is unchanged, so naming or renaming a screen loses no mark. Optional
  (`screen_name`), absent in rounds packed before 0.3.12, and refused when blank.

## 0.3.11

- No changes. Released with `galley_cli` 0.3.11 (DESIGN D8).

## 0.3.10

What changed since a reviewer's last visit (DESIGN D17):
- `FrameRecord.pixels`: the SHA-256, in lower-case hex, of the frame's pixels, set by the
  packer. Optional, and refused without an `image`; rounds packed before 0.3.10 have none.
- `changesSince(since, shown, sinceN:, shownN:)`: every frame of a round as it compares with an
  earlier one, as `FrameAdded`, `FrameChanged`, `FrameSame`, `FrameGone` or `FrameUncompared`
  (with why: no digest, or no image).
- `Visit` and `visitTo`: a reviewer's last round opened and the one before it, which a reload
  does not move. `Galley.opened(n, by:)` records a visit and returns the round opened before.
  Not breaking under D8: an app's host does not implement or call `Galley`.

- `PlacedMark.raisedIn`: the round the mark was raised on, beside the round it was last placed
  in. Null when no galley records it: a hand-written mark, or work items written before
  0.3.10. Work items carry it as `raised_in`, read back as null when absent.
- `Galley.marks` returns `GalleyMarks`, not a list: the marks `placed`, and those `damaged`
  (`DamagedMark`, an id and why), so one mark that does not read no longer refuses every
  other one (DESIGN D15). `GalleyMarks.whole` is the placed marks, refused while any is
  damaged, for a writer that must carry every mark. `workItems` returns `WorkItems`, whose
  JSON is `{latest_round, items, damaged}`; `GalleyMarks.fromJson` reads it back and requires
  `damaged`. Not breaking under D8: an app's host does not implement or call `Galley`.

## 0.3.9

- `raiseTarget`: the widget a new mark pins in a round's frame, and where on it, or the refusal
  of the mark (no such frame, no tree, a miss, a blank note, nobody raising it). Every
  `Galley.raise` asks it before writing, so a mark raised on this machine and one raised on a
  server are refused for the same reasons, in the same words. `LocalGalley.raise` now does.
- `SourceLocation.sameFile` and `sameSite`. The location matchers use them, so a mark raised on
  a round that recorded absolute `file://` locations is still carried by its location into a
  round that records them inside the package (DESIGN D6).

## 0.3.8

For the canvas, which reads rounds and marks through these rather than working them out again
(DESIGN D1):
- `FrameTree.allAt(x, y)`: every widget whose box holds the point, deepest first, and among
  equal depths the one painted last. `deepestAt` is its first.
- `Placement.name`: the word a person reads for a placement (raised, exact, moved, lost,
  unplaced, retired), so the commands and the canvas say the same word.
- `Carried.box` and `Carried.pin`: the widget's box in the placement's round, and where the pin
  is in it. Null when the mark is on no widget there (lost, unplaced, retired).
- `MarkStatus.isFinal`: verified or withdrawn.
- `JsonReader.optionalInteger`.

## 0.3.7

- `Withdrawn`: whoever raised a mark takes it back, saying why. `MarkStatus.withdrawn` is
  final, and the mark keeps its history and is carried like any other (DESIGN D6). Withdrawn by
  anyone else is refused, when written and when read.
- `MarkEvent.apply` takes the mark's `raisedBy`, and every event has a `verb` and a `refusal`
  saying why it is not allowed. `Mark.record` throws a `StateError` with that reason.

## 0.3.6

- No changes. Released with `galley_cli` 0.3.6 (DESIGN D8).

## 0.3.5

- No changes. Released with `galley_cli` 0.3.5 (DESIGN D8).

## 0.3.4

- No changes. Released with `galley_cli` 0.3.4 (DESIGN D8).

## 0.3.3

- New: `StoredRound.read(RoundFiles)` reads a round as stored: its provenance (Unrecorded for a
  round packed before 0.3.2), its index, its records and their trees. A missing tree leaves
  its frame treeless, so its marks are Unplaced; a missing record or a malformed file is
  refused.
- New: `Placements`, where every mark is in one round, at most once each, as JSON.
- New: `Round.frame(key)`.

## 0.3.2

- New: `RoundProvenance`, a round's `round.json`: the commit, whether the tree was dirty, the
  Flutter version and the time. Each fact is `Known` or `Unrecorded` with a reason, never blank.
- New: `Placement` and `Carried` read and write JSON. A carried mark is stored by its id.
- New: `isCommitSha`, the rule marks and rounds share for a commit.

## 0.3.1

- New: carrying marks into a round (`Round`, `RoundFrame`, `Carried`, `Placement`). Every mark
  gets one placement per round: Raised; Reanchored, with an Exact, Moved or Lost result;
  Unplaced, when its frame errored or has no tree; or Retired, when its frame is gone. The next
  round looks for the widget where it was last found, and the mark keeps its anchor as raised.
- New: `RoundManifest`, the `index.json` a round is listed by. It reads every index the packer
  has written since 0.1.0.

## 0.3.0

- No changes. Released with galley 0.3.0.

## 0.2.1

- No changes. Released with galley 0.2.1.

## 0.2.0

- No changes. Released with `galley` 0.2.0, which shares its version (DESIGN D8).

## 0.1.3

- No changes. Released with `galley` 0.1.3, which shares its version (DESIGN D8).

## 0.1.2

- No changes. Released with `galley` 0.1.2, which shares its version (DESIGN D8).

## 0.1.1

- Licensed under the MIT License.

## 0.1.0

First release.

- `FrameKey`, `FrameAxis`, `FrameTree`, `WidgetNode`, `SourceLocation` and logical geometry,
  with JSON codecs that refuse malformed input instead of defaulting.
- `FrameTree.deepestContaining`, the deepest widget holding a region.
- `Anchor` and `Reanchorer`: matchers that narrow by key, semantics label, exact location,
  file + type, then index path + type. The result is Exact (IoU ≥ 0.9), Moved, or Lost with
  its candidates.
- `Mark` with an append-only event log; illegal sequences are refused on write and on read.
- `FramePlanner`: the essential set plus deterministic pairwise cover, with the subject as a
  factor.
- `DeviceProfile` presets (`pixel7`, `smallPhone`) with insets and their provenance.
- `FrameRecord`, `FrameStatus`, `Landing` (`LandedAt`, `LandingUnknown`) and `Finding`.
