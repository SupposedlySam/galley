# galley_web

The canvas: the latest round of a galley on one board, and the marks pinned to it. It is a
Flutter web app, served from the same origin as the galley's API: by `galley serve`, for a
galley kept on this machine, or by a Galley server, for one that lives there (`galley host`,
DESIGN D15). It sees the galley only through core's `Galley` interface: `ServedGalley` for
`serve`, and galley_server's `ServerGalley` for a server, so the board knows neither.

- **The board.** Rows are flows (the first segment of a screen's path) and columns are states
  (one screen in one scenario). Each frame sits in its device's outline, at one frame pixel to
  one board pixel at 100%, with pan and zoom. It opens fitted to the window. Below 40% a frame
  is drawn as a thumbnail with a badge counting the marks that wait on someone.
- **Marking.** A click on a frame offers every widget of the frame's tree under the point,
  deepest first, and raises a mark on the one chosen, pinned where it was clicked.
- **Threads.** Every mark is listed beside the board, including those the board cannot draw,
  each with the reason. A mark's thread shows its history, and offers what the reviewer may
  do next: verify or reopen an answer, and withdraw a mark they raised.
- **Who is reviewing**, under `galley serve`, is the name in the panel, or `?by=<name>` in the
  address.
- **On a server**, the address is `<server>/?galley=<id>`, which `galley link` and `galley
  invite` print. The reviewer signs in with their email and the code mailed to it, says the
  alias to sign their marks with if they were invited and have not joined, and is then
  reviewing as that alias, which the panel shows with a way to sign out. A revoked reviewer,
  or someone neither a member nor invited, is told so. The sign-in is kept in the browser's
  `localStorage`, and renewed on each visit and every hour the canvas is open, as a session
  lasts a day (`lib/src/server_entry.dart`, DESIGN D35). Behind Cloudflare Access, the canvas
  signs in as the person Access proved, with nothing typed, and after signing out says so
  rather than signing straight back in (DESIGN D51).
- **At a server's bare address**, which the server's page marks as its own, the reviewer signs
  in the same way, and then the one galley they are in opens, its id written into the address;
  several are listed to choose from, and someone in none is told to ask a galley's owner.

It loads nothing from outside the machine that serves it: CanvasKit and Roboto are in the
build, and the engine's font fallback points at the canvas's own server (`web/
flutter_bootstrap.js`). A glyph no bundled font has, an emoji for one, is drawn as a box.

## How it reaches an app

It is not a package an app depends on. Each release that changes it attaches its build to the
release, `galley_web-<version>.tar.gz`. `galley_cli` pins that archive's SHA-256, and `galley
serve` fetches it once into a cache outside the app and checks it before unpacking (DESIGN
D14). [docs/RELEASING.md](../../docs/RELEASING.md) says how it is built and pinned.

## Working on it

```sh
flutter build web --release --no-web-resources-cdn --no-wasm-dry-run
dart run galley_cli:galley serve --web <this package>/build/web   # from the app's root
dart run galley_cli:galley host --web <this package>/build/web    # or on a local server
flutter test
```

`--web` serves this build in place of the pinned one.
