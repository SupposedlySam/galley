# galley_front

Galley's front door (DESIGN D19): the one address a reviewer's browser and the CLI reach. It
serves the canvas, passes the zonai requests Galley's clients make, and keeps a round's bytes
by their SHA-256, all on one origin. It is a revali app. The door decides everything on its own
request and answer types, and revali only carries them (`lib/revali.dart`).

What each request reaches:

- `/auth…` and `/db…` go to zonai, but only the requests galley_server's client makes
  (`ZonaiPassage`). A sign-in body is narrowed to the codes Galley signs in with, so a
  superuser's sign-in never passes. A stranger asking for a code is told one was sent, as a
  member is, because zonai's refusal would say who is invited. Everything else is 404.
- `/files/<sha256>`:
  - `PUT` stores bytes, but only for the owner of an unfinished round that files that name,
    and only if the bytes hash to it.
  - `GET` and `HEAD` read them, for the owner, or for a member once the round is finished.
  - zonai's rules decide who may do each, as the holder of the request's token.
- `GET /status` says whether each part a sign-in needs (zonai and the mail relay) is well. It
  is `no-store`.
- `GET /version` says which release of Galley is running: `{"galley": "<version>"}`. It is
  `no-store`.
- `/healthz` (alive) and `/readyz` (zonai answers) are revali's.
- Any other `GET` or `HEAD` gets the canvas, never a file outside it. A path with no
  extension that names no file is one of the canvas's own routes, and gets its `index.html`.
  A missing path with an extension is 404. Nothing else is served.

Another origin is granted only the door's own (`GALLEY_URL`), without credentials.

## Settings

It reads the operator's settings (galley_server's `OperatorSettings`, D18) and these, on every
start. A setting that cannot be read stops the start, and the error names it.

| Name | What |
|---|---|
| `GALLEY_HTTP` | The address it listens on, `host:port`. Default `0.0.0.0:8080`. |
| `GALLEY_ZONAI` | zonai's address, on loopback. Required. |
| `GALLEY_DATA` | The volume. The bytes are kept under its `files/`. Required. |
| `GALLEY_CANVAS` | The built canvas (galley_web's `build/web`). Required. |
| `GALLEY_URL` | The one origin the canvas is served from. Required. |

## Run

```sh
dart run revali build
dart run .revali/server/server.dart
```

`test/served_test.dart` builds and serves the door in front of galley_zonai served by zonai.
It needs `zonai` on the PATH, or `ZONAI` naming it.

Not a member of the root workspace, as galley_zonai is not: revali runs its generated server
against the package's own resolution.
