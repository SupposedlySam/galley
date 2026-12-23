# Changelog

All notable changes to this package. It follows [semantic versioning](https://semver.org): before
1.0, a minor version is a breaking change, and every other release, new features included, is a
patch (DESIGN D8).

## 0.8.3

- No change.

## 0.8.2

- No change.

## 0.8.1

- Added: behind Cloudflare Access (DESIGN D51), every request but `/healthz` and `/readyz` must
  carry a token Access signed, verified against the team's keys, or is refused 403.
  `POST /access` signs in as the person it proves, by zonai's own code, which the door's
  catcher takes; `/auth` and `/auth/confirm` are refused from outside. `/status` names
  `access`. Off Access, `/access` is 404 and nothing else changes.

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

- Changed: Dart 3.13.3 and later, down from 3.14.

## 0.6.9

- No change: a grant's reads and writes pass the door as every table's do (DESIGN D38).

## 0.6.8

- No change; released with 0.6.8.

## 0.6.7

- Fixed: a file check zonai was too busy to answer is answered 503 with `Retry-After: 1`, the
  second zonai itself asks for, not 429 with a minute. Only a check zonai limited is 429 and a
  minute. `galley status` on a busy server took about 80 s where it took 20, and a minute's
  wait was the one on its path.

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

- No change; released with 0.6.2.

## 0.6.1

- No change; released with 0.6.1.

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

- `/version` is answered from `ReleaseSaid` (galley_core); what it says is unchanged.

## 0.5.30

- No change; released with 0.5.30.

## 0.5.29

- No change; released with 0.5.29.

## 0.5.28

- No change; released with 0.5.28.

## 0.5.27

- No change; released with 0.5.27.

## 0.5.26

- A session the server no longer takes is read by `SignIn.isRanOut`. No change in behaviour.

## 0.5.25

- No change; released with 0.5.25.

## 0.5.24

- No change; released with 0.5.24.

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

No change; released with 0.5.13.

## 0.5.12

No change; released with 0.5.12.

## 0.5.11

No change; released with 0.5.11.

## 0.5.10

No change; released with 0.5.10.

## 0.5.9

No change; released with 0.5.9.

## 0.5.8

No change; released with 0.5.8.

## 0.5.7

- **A server's bare address signs in.** The front door marks the canvas's page as a server's
  (`<meta name="galley-server">`, `Canvas.marked`) as it serves it, and the canvas built with
  0.5.7 then asks for the email and code at `/`, and opens the one galley the reviewer is in,
  lists several, or says to ask a galley's owner. Only the root page is marked; the build is
  unchanged, so `galley serve`'s pinned canvas is the same build.

## 0.5.6

No change; released with 0.5.6.

## 0.5.5

- **A server's bare address says how a galley opens.** The canvas reads `galley serve`'s API at
  `/api` whenever its address has no `?galley=<id>`, and the front door answered that with the
  canvas's `index.html`, so a reviewer who typed the server's address read "answered 200, not
  JSON". `/api` and every path under it are now a 404 in JSON, saying a galley here opens from
  the link its owner sent. Not built: listing a signed-in reviewer's galleys at the bare address.

## 0.5.4

- No changes. Released with `galley` 0.5.4 and `galley_cli` 0.5.4.

## 0.5.3

- No changes. Released with `galley` 0.5.3, which records each frame's hotspots, and its
  canvas's preview (DESIGN D21).

## 0.5.2

- `POST /db/many` passes, only for the `files` table and at most a hundred rows: a push's file
  rows. zonai counts a `createMany` as one create, so open to every table it would let one
  client write a thousand marks in one of a minute's creates.
- Fixed: an upload whose check met zonai's limit was answered 502, which a push does not retry,
  so it stopped. It is answered 429 with `Retry-After: 60`, and the door no longer waits on the
  caller's behalf, which held one request for two waits.

## 0.5.1

- `GET /version` answers `{"galley": "<version>"}`, so an operator who redeployed can see
  that it took (docs/HOSTING.md).

## 0.5.0

- No changes. Released with `galley_zonai` 0.5.0, which lets only an owner make a galley
  (DESIGN D8, D19).

## 0.4.0

The release that moves Galley's server to zonai (DESIGN D19).

- The front door, a revali app: the canvas, the zonai requests Galley's clients make, and a
  round's bytes by their SHA-256, on one origin. A stranger's code request is answered as a
  member's. Another origin is granted only `GALLEY_URL`'s. `/status` covers zonai and the
  relay, and `/readyz` covers zonai.
