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

- No change.

## 0.7.3

- No change.

## 0.7.2

- No change.

## 0.7.1

- No change.

## 0.7.0

- No change.

## 0.6.10

- Changed: Dart 3.13.3 and later, down from 3.14. Its build still needs the Dart the pinned
  zonai was built with.

## 0.6.9

- New: the `grants` table and migration `0004_grants` (DESIGN D38). A standing grant lets its
  holder, an email or everyone at a domain, sign up uninvited and make galleys, as maker or
  admin, read on each sign-up and each galley made, so a grant or revoke takes effect at once,
  with no restart. Only an admin, or an owner in `GALLEY_OWNERS`, reads, gives and revokes
  them; a grant is never changed but to revoke it, never deleted, and one holder has one
  standing grant. A public mail domain, an admin by domain, a holder not in its one form and a
  grant to an owner are refused.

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

- Fixed: 0.6.2's `pubspec.lock` named cli_util 0.6.2 with 0.6.1's hash, so `galley bundle` refused
  to build it at `dart pub get --enforce-lockfile`. Use 0.6.3, not 0.6.2.

## 0.6.2

- A mark, an answer, a visit, a verdict and a finish no longer read every round of the galley
  whole: their hooks read the rounds' numbers from a view, `round_heads`, which only the server
  may read, and read whole only the one round they judge against (DESIGN D32).

## 0.6.1

- Fixed: a galley of many large rounds could no longer be finished, marked, answered or visited.
  Its hooks read the rounds 500 rows to a page, and a page over zonai's 16 MiB worker message
  was refused. Rounds are now read one row to a page (DESIGN D32).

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

- A `verdicts` table, with its rules and rate limit (DESIGN D34). The migration adds it and
  changes no other table.

## 0.5.24

- No change; released with 0.5.24.

## 0.5.23

- The files' rule reads a round once for its push, as the files hook does, not twice for every row:
  a round of 2730 files writes in 1.96 s on a laptop, not 11.6 s. A file naming a round of another
  galley, or a round that is not there, is still refused (DESIGN D32).

## 0.5.22

- The files hook asks whether the round has the row's path through the `files_round_path` index, and
  keeps the round's row for the files of its push, so a round of 2730 files writes in 11.6 s, not 80
  s, measured on a laptop (DESIGN D32).
- A row the round already has is answered as a 409, stale, so a push reads again and lands the rest.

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

- Migration 0002 adds `events.place`, a text column, '' for the events written before it
  (DESIGN D24). zonai 0.16.1 refuses a create that leaves it out, so every writer sends it,
  as `eventRow` does.
- The events hook gives the judge the newest finished round, so a repin is refused against the
  running server.

## 0.5.12

No change; released with 0.5.12.

## 0.5.11

No change; released with 0.5.11.

## 0.5.10

No change; released with 0.5.10.

## 0.5.9

- **The `tries` table** (migration `0001_tries`), with a unique index on round, screen, place
  and author, so a place is kept once per reviewer however often it is tapped. Its rules let
  a member of the galley read every place tried in it and add their own, and its hook passes
  each one to the judge. It is rate-limited as every table is.

## 0.5.8

No change; released with 0.5.8.

## 0.5.7

No change; released with 0.5.7. Its served tests now prove a galley's name reaches only a
user who may read it.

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

- No rule or limit changed. `GalleyRateLimits` says how a push is counted now: its file rows a
  hundred to a create, and each upload's check as reads.
- A test against the served project writes 250 file rows, more than a minute's 120 creates,
  with no wait: zonai counts a `createMany` once, and its rules and hooks take one for `files`.

## 0.5.1

- No changes. Released with `galley_front` 0.5.1, which says which release is running
  (`GET /version`).

## 0.5.0

A minor release, with galley_server's (DESIGN D8). A host redeploys from a new `galley bundle`;
its data carries over unchanged.

- The hooks ask the judge with a typed `Write`, and answer its `Verdict`: `Rejected` as a 400,
  `Stale` as a 409 (DESIGN D19). A refusal names its field from the write (`mark.pin`), not
  `request.mark.pin`.
- Fixed: a file row whose SHA-256 is not the one its round's manifest lists is refused.
- Fixed: only an owner named in `GALLEY_OWNERS` makes a galley. Any invited reviewer could
  make one of their own, and push rounds to the operator's disk.

## 0.4.0

The first release (DESIGN D19).

- Galley's server as a zonai project: its tables, member-scoped views and row rules, and the
  `before*` hooks that call galley_server's judge in process before every write. Rate limits
  set per table and on asking for a code. A sign-up is allowed only for an invited email or an
  owner named in `GALLEY_OWNERS`. Sign-in codes are mailed in Galley's template.
- Tested served, against the pinned zonai.
