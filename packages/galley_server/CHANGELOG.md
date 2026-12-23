# Changelog

All notable changes to this package. It follows [semantic versioning](https://semver.org): before
1.0, a minor version is a breaking change, and every other release, new features included, is a
patch (DESIGN D8).

## 0.8.3

- No change.

## 0.8.2

- No change.

## 0.8.1

- Added: `CloudflareAccess`, read from `GALLEY_ACCESS_TEAM`, `GALLEY_ACCESS_AUD` and
  `GALLEY_ACCESS_MAIL_PORT` (DESIGN D51). Behind Access the relay is the front door's own
  catcher, and a `GALLEY_SMTP_*` or `GALLEY_MAIL_*` setting beside it is refused at start.
- Added: `GalleyAuth.throughAccess()` signs in as the person Cloudflare Access proved, or is
  null when the server is not behind Access. Another implementation of `GalleyAuth` must add it;
  Galley's own are the only ones.
- Added: `ZonaiConnection` takes `headers`, sent on every request and retry.
- Added: `testing.dart` stands in for Access (`TestKey`, `testAccess`, `certsOf`, `claimsFor`),
  and `MemoryServer.access`.

## 0.8.0

- Changed: a verdict given with `via` is refused, naming why: a server does not store which
  agent gave it yet (DESIGN D50).

## 0.7.3

- No change.

## 0.7.2

- No change.

## 0.7.1

- No change.

## 0.7.0

- Fixed: a verdict's row is written on the round it names, not on the newest round.
- Changed: the server's judge refuses a verdict on any round but the newest, saying whether it
  is its feature's newest is not known there (DESIGN D40).
- Added: `ServerGalley.fileBytes(n, path)`, a round's file with its SHA-256, checked and kept in
  the cache, without reading the round whole first.

## 0.6.10

- Changed: Dart 3.13.3 and later, down from 3.14.

## 0.6.9

- New: `Grant`, `GrantRole`, `Grants` and `ServerGrants`, and `GalleyStore.grants`, `grant`
  and `revokeGrant` (DESIGN D38). `Grants.whoOf` is a grant's holder in its one form, refusing
  a public mail domain as a domain; `covering` and `roleOf` say what an email may do, an owner
  in `GALLEY_OWNERS` being an admin whatever is granted. `MemoryServer.owners` and `grants`
  model them.

## 0.6.8

- New: `FileCache`, and `ServerGalley(cache:)`. A galley given one asks it for a round's files
  before the server, keeps each file it fetched and checked, and checks what the cache answers
  against the file's SHA-256 as it checks the server's. Bytes that do not match, and a cache
  that throws, are fetched from the server instead; neither refuses a read.

## 0.6.7

- Fixed: `ZonaiRefusals` tells a server limiting the caller (a 429, `limited`, `isLimited`)
  from one too busy to answer (a 503, `busy`). `isBusy` is true of both, as before.

## 0.6.6

- No change; released with 0.6.6.

## 0.6.5

- Fixed: `ServerGalley` fetches a file once for the whole galley, by its SHA-256, not once
  per round that lists it. Rounds share all but their changed frames' files, so `galley
  status`, which reads two rounds, fetched almost every file twice: measured at 92 s on a
  galley of 17 rounds of about 900 frames. A failed fetch is not kept, and is tried again.
- Fixed: `RetryingClient` sends a GET, HEAD or PUT again when it is answered 500, 502 or 504,
  as it did for a 429 or 503. A busy server's rules gave up on a read of the galley's members
  with a 500, and the canvas said who reviews was not known. A POST or PATCH is still passed
  on, as it may have landed.

## 0.6.4

- No change; released with 0.6.4.

## 0.6.3

- No change; released with 0.6.3.

## 0.6.2

- No change; released with 0.6.2.

## 0.6.1

- Fixed: a 503 in which zonai says a worker failed is refused as that failure, in zonai's words,
  and not as "the server is busy". A 503 that names no worker is still busy (DESIGN D32).

## 0.6.0

- No change; released with 0.6.0.

## 0.5.35

- No change; released with 0.5.35.

## 0.5.34

- No change; released with 0.5.34.

## 0.5.33

- No change; released with 0.5.33.

## 0.5.32

- No change; released with 0.5.32.

## 0.5.31

- No change; released with 0.5.31.

## 0.5.30

- `ServerGalley.feature` fetches a round's `feature.json` alone, checked against its manifest
  (DESIGN D37).

## 0.5.29

- No change; released with 0.5.29.

## 0.5.28

- No change; released with 0.5.28.

## 0.5.27

- `ServerGalley.reviewers()`: the galley's reviewers who were not revoked, by alias, sorted
  (DESIGN D36). Not the owner, nor someone invited who has not joined.

## 0.5.26

- `SignIn.ranOut` and `SignIn.isRanOut`: one way every store says, and every client reads, that
  the server no longer takes a session (DESIGN D35). `ZonaiRefusals.signInAgain` and
  `isSignInAgain` are kept, deprecated, as the same.
- `SignIn.renewAfter`, an hour: how old a session may be before a client renews it.
- `FollowingStore`: a store that makes each request as the session current at the time, so a
  canvas open across a renewal keeps working.
- `Session` has value equality, and its `toString` leaves out the token.

## 0.5.25

- A galley on a server keeps its verdicts, given by its reviewers only: the owner is refused
  (DESIGN D34). A verdict is written at the server's time, and one on a replaced round is a
  conflict.

## 0.5.24

- No change; released with 0.5.24.

## 0.5.23

- No change; released with 0.5.23.

## 0.5.22

- A round's rows cost the same however many it has: a file's row is judged against one fact, whether
  the round has its path, and a manifest list is read once for all its files (DESIGN D32).
- A row the round already has is stale, a conflict, not a rejection; `RoundPush` lists the round's
  rows again and sends only the rest, three times at most (DESIGN D32).
- `MemoryServer` refuses a stored row as a conflict, as the server does, and a path twice in one
  request as invalid.

## 0.5.21

- No change; released with 0.5.21.

## 0.5.20

- No change; released with 0.5.20.

## 0.5.19

- No change; released with 0.5.19.

## 0.5.18

No change; released with 0.5.18.

## 0.5.17

No change; released with 0.5.17.

## 0.5.16

No change; released with 0.5.16.

## 0.5.15

No change; released with 0.5.15.

## 0.5.14

No change; released with 0.5.14.

## 0.5.13

- A repin is judged (DESIGN D24): refused unless it is in the newest finished round, on a frame
  that round has. One naming an older round is stale (409). The events row keeps its place as
  JSON in a new `place` column, '' for every other event.
- A push carries a mark from its newest pin unless a newer round placed it.

## 0.5.12

- A push carries a mark on the screen after a tap to that tap's new screen when its line
  moved (DESIGN D23), reading the tap from the round the mark was raised on. No schema change.

## 0.5.11

No change; released with 0.5.11.

## 0.5.10

No change; released with 0.5.10.

## 0.5.9

- **Places tried** (DESIGN D22): `GalleyStore.tries` and `createTried`, the `tries` rows
  (`triedRow`, `triedOfRow`), and `ServerGalley.tried` and `tries`. The judge takes a place on
  a frame of a finished round, from a member, within `maxTriedLength`, whose `screen` and
  `place` say what its frame and tap say. A place tried twice is a conflict, which
  `ServerGalley` takes as kept only when it reads the place back.

## 0.5.8

No change; released with 0.5.8.

## 0.5.7

- **`ServerAccount.places()`**: the galleys a user stands in, each seat with its standing and
  then each invite, with a galley's name only where the user may read it
  (`GalleyStore.galleyNames`). The canvas lists them at a server's bare address.
- `serverPageName`, the meta a Galley server's page carries so the canvas knows it is on one.

## 0.5.6

No change; released with 0.5.6.

## 0.5.5

No change; released with 0.5.5.

## 0.5.4

- No changes. Released with `galley` 0.5.4 and `galley_cli` 0.5.4.

## 0.5.3

- No changes. Released with `galley` 0.5.3, which records each frame's hotspots, and its
  canvas's preview (DESIGN D21).

## 0.5.2

- Fixed: a push of more than about 120 files met the server's limit of 120 creates a minute and
  stopped, since it wrote each file's row in its own request (seen on 2026-11-29: 467 files,
  three `--resume`s). It writes them all before any bytes, a hundred to a `POST /db/many`, which
  zonai counts once; a resumed push writes only the rows that are missing.
- Fixed: a request that met a limit waited at most 30 seconds, and a window lasts 60, so a push
  could stop "busy" one wait short of finishing. It waits out the whole window.
- `GalleyStore.addFile` is `addFiles`, a list. No app's host calls it (DESIGN D8).
- `ZonaiTables.createMany`, and `ZonaiConnection`'s `longestWait`. A limit met is refused with
  `ZonaiRefusals.busy`, which `ZonaiRefusals.isBusy` reads.

## 0.5.1

- No changes. Released with `galley_front` 0.5.1, which says which release is running
  (`GET /version`).

## 0.5.0

A minor release: the judge's API changed (DESIGN D8).

- Breaking: `judge` takes a `Write` (`MarkWrite`, `EventWrite`, `RoundWrite`, `FileWrite`,
  `FinishWrite`, `MemberWrite`, `VisitWrite`) and answers a `Verdict` (`Allowed`, `Rejected`,
  `Stale`), not a map (DESIGN D19). A refusal names its field from the write (`mark.pin`), not
  from the map (`request.mark.pin`).
- Fixed: a file whose SHA-256 is not its manifest's is refused. It was taken, and stored
  under a hash no reader of the round could check it against.
- `OperatorSettings.isOwner`: whether an email, however typed, is one of `GALLEY_OWNERS`.

## 0.4.0

The release that moves Galley's server to zonai (DESIGN D19), a minor release:
it removes what a host of the PocketBase server ran.

- Removed: PocketBase's schema and hooks (`lib/pocketbase`) and the `galley_validate`
  executable. The server's `before*` hooks call `judge` in process instead.
- The rows and the judge are described as zonai's: the same reading, and an event's unused
  column still written `""`, as zonai's `events` table keeps it.
- Fixed: a `ZonaiConnection` to a URL ending in `/` (as `galley login` gives it) asked for
  `//auth`, which the front door does not answer. A server's files are now also found under a
  URL's path, not only at its root.
- `MailSink` (`package:galley_server/mail_sink.dart`): an SMTP relay on loopback that keeps what
  it is sent, for `galley host` and for tests.

## 0.3.12

- No changes. Released with `galley_cli` 0.3.12 (DESIGN D8).

## 0.3.11

- The hooks apply the operator's settings from the environment on every start (DESIGN D18):
  `GALLEY_URL`, the SMTP relay (`GALLEY_SMTP_HOST`, `_PORT`, `_TLS`, `_USERNAME`,
  `_PASSWORD`), the sender (`GALLEY_MAIL_FROM`, `_NAME`), the proxy's client header
  (`GALLEY_PROXY_HEADER`, for the rate limit), and `GALLEY_OWNERS`, who may sign in uninvited.
  A setting that cannot be read stops the start, naming it; one left out is left as it is.

## 0.3.10

- A `visits` collection: each member's last round opened and the one before it, read and
  written only by the member, judged by `galley_validate` (`visit`), one row per member
  (DESIGN D17). `ServerGalley.opened` records a visit as the alias, and reads again once when
  another tab of the same member wrote first.

- `ServerGalley.marks` gives each mark's `raisedIn`: the round its row was raised on.
- `ServerGalley.marks` lists a mark that does not read as damaged, with why, and reads the
  others (DESIGN D15). A mark row that does not read, a mark or an event by someone who is
  not a member, and a mark raised on a round that is not finished are each damaged; in 0.3.9
  any of them refused the whole read. A round's placement of a damaged mark is left out; one
  naming a mark the galley does not have still refuses the read.
- `RoundPush.push` refuses while a mark is damaged before it creates the round, not only at
  the finish, so it no longer leaves an unfinished round standing that the finish refused.

## 0.3.9

The first release of the package (DESIGN D15):
- `judge`, over `galley_core`: whether a write to a Galley server may say what it says. A mark
  on the newest finished round, an event its mark's history allows, the next round, a file its
  manifest lists, a finish that places every earlier mark, and a member's alias.
- `galley_validate`, the judge as a program for PocketBase's hooks. It takes the path of a file
  holding the request, since Linux caps one argument at 128 KiB, and always exits 0 with
  `{"ok": true}` or `{"refused": "<why>"}`.
- `lib/pocketbase`: the schema (`pb_migrations`) and hooks (`pb_hooks`). They are written for
  PocketBase 0.40.6, and `galley host` runs them. Nothing is deleted, every write is judged in
  a transaction of its own, and sign-in is by a code mailed to an invited email.
- `ServerGalley`, the `Galley` of a galley on a server: its finished rounds, each file checked
  against its manifest's SHA-256 (a mismatch is refused as damaged, naming the file), a file's
  URL for the canvas, every mark where it was last placed with its history, and raising and
  recording as the signed-in member, refused before anything is sent for what the core refuses.
  Lists are scoped to the galley, since the server's rules check membership, and a member of
  two galleys can read both.
- `PocketBase`, the REST client it speaks through: every page of a list, a 429 waited out and
  sent again, and every refusal in PocketBase's words as the `Refused` kind its status names.
  An answer that is not JSON, or no answer, is refused, never read as nothing.
- `SignIn`: a code requested for an email, and the `Session` it signs in.
- `Member`, `MemberRole`, `GalleyMembers` and `ServerAccount`: a galley made with its owner's
  membership in one batch, an invite, a join by it under an alias, the user's memberships and
  open invites, and a reviewer revoked or restored by the owner.
- `RoundPush`: a rendered round pushed as its owner. Created with its manifest, its files
  uploaded eight at a time (each checked against its SHA-256 before it is sent), every mark
  carried, and finished with those placements, tried again when a mark was raised under it. An
  unfinished round an earlier push left is finished by a push of the same files, uploading only
  what is missing; a push of other files is refused while it stands, naming it.
- `ServerGalley` tells a revoked member their access was revoked, and a non-member that they
  are not one, rather than showing either an empty galley.
- `ServerAccount.standingIn`: where the signed-in user stands in a galley, as a `Standing`:
  `Joined`, `RevokedFrom`, `InvitedTo` or `Outside`.
- `canvasLink`, `galleyOf` and `serverOf`: a galley's canvas on a server is
  `<server>/?galley=<id>`, said once for the CLI that prints it and the canvas that reads it.
- The package builds for the web: the canvas signs in and reads a galley through it.
