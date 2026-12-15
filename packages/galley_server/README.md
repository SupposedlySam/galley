# galley_server

What speaks a Galley server's language (DESIGN D15, D19). The server is zonai with Galley's
tables, rules and hooks (`galley_zonai`), behind Galley's front door (`galley_front`). Pure
Dart: the CLI and the canvas share it, and it never imports Flutter.

- **The judge**, `package:galley_server/judge.dart`. The server's `before*` hooks call it, in
  process, before every write lands, with a `Write` (one class per table), and it answers a
  `Verdict`: `Allowed`, `Rejected`, or `Stale` when reading again may land it. It judges what
  may be written: a mark on the newest finished round and on one of its frames; an event the
  mark's history allows, an answer only from the owner; a round with the next number and a
  manifest of safe paths within the limits; a file the manifest lists, at its size and hash; a
  finish with every file uploaded and every earlier mark placed; an alias no other member has.
  Who may write at all is the tables' row rules.
- **The rows**: a mark and its events as the server stores them (typed columns, `by` read
  through the author's membership, `at` the server's `created`), read as the core's `Mark` and
  `MarkEvent`. `ZonaiRows` reads zonai's columns (0 or 1, milliseconds, JSON text) to the
  neutral form, for the hooks and the clients alike.
- **The client.** `ZonaiConnection` signs in by a mailed code and reads and writes as that
  member: `ServerGalley` is the core's `Galley` on a server, `RoundPush` pushes a round and
  carries every mark into it, and `GalleyStore` is the port between them and zonai.
  `package:galley_server/testing.dart` has a server in memory (`MemoryServer`) for tests of
  what is built on it. A request is sent again only when sending it twice cannot do
  harm (`RetryingClient`).
- **The operator's settings**, read from the server's environment on every start
  (`OperatorSettings`, DESIGN D18), with the Cloudflare Access application a server may sit
  behind (`CloudflareAccess`, D51), and `MailSink`, the relay that keeps the codes of a server
  that is not hosted, or that signs in through Access. `testing.dart` stands in for Access in
  tests too (`TestKey`, `testAccess`).

The server itself is not here: it is `galley_zonai` and `galley_front`, run by `galley host` and
written out by `galley bundle` (galley_cli).
