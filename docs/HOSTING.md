# Hosting a Galley server

A Galley server for reviewers who are not at your machine. It is the server `galley host` runs,
written out by `galley bundle` and set by its environment (DESIGN D18, D19): zonai, with
Galley's tables, rules and hooks, behind Galley's front door, which serves the canvas and the
frames' files. This page hosts it on
Fly.io. Any host that runs a container with a disk that persists will do; the settings below are
the same.

Hosting costs money and mails real people: both are the owner's to decide.

## What you need

- A Fly.io account, and `flyctl` signed in to it.
- An SMTP relay that will send from an address you own (a transactional mail provider). Fly.io
  does not send mail. Without a relay, nobody can sign in: the codes are mailed.
- The app's checkout with `galley_cli` in its dev dependencies (README).

## 1. Write the bundle

```sh
dart run galley_cli:galley bundle ../galley-server     # linux-x64; or --platform linux-arm64
```

The directory must be new or empty. It holds zonai's release build of Galley's tables, rules
and hooks as `zonai/` (the pinned zonai, checked), the front door as `front`, both compiled for
Linux, the canvas as `public/`, `run`, a `Dockerfile` and `bundle.json`. The canvas is the pinned
release's, or `--web <dir>`; with neither, `bundle` refuses, since a reviewer's link would open
nothing.

**Building for another platform asks GitHub's API, so it may need a token.** From a Mac, zonai
looks up its own Linux build through `api.github.com` and does not use a local copy (zonai 0.16.1,
`versions.dart`, `downloadBinary`). Without a token, that API allows 60 requests an hour per
address, and a shared address runs out. The error then says `GitHub API rate limit reached; set
GITHUB_TOKEN or GH_TOKEN` (seen on 2026-11-30). `bundle` passes its environment on to zonai, so:

```sh
GITHUB_TOKEN=$(gh auth token) dart run galley_cli:galley bundle ../galley-server
```

This is needed once for each Galley release, since the server build is cached after that. Galley
does not read `gh auth token` for you. That would give your GitHub credential to a program you did
not hand it to, and every other secret Galley uses is set on purpose (step 2's settings). Galley's own
downloads, the canvas and zonai, use release URLs, not the API, and need no token.

To carry the bundle to another machine from a Mac, pack it with
`COPYFILE_DISABLE=1 tar --no-xattrs -czf galley.tgz -C ../galley-server .`. Without that, macOS's
`tar` adds a `._` file beside each file, and zonai stops on the first start, reading
`._0000_init.sql` as a migration (seen on 2026-11-29). `fly deploy` and `scp -r` add none.

## 2. Add a fly.toml

Write this beside the bundle's Dockerfile, as `fly.toml`. `flyctl` reads `fly.toml` from the
directory it is run in.

```toml
app = "my-galley"              # yours: fly apps create picks it
primary_region = "iad"         # near your reviewers

[env]
  GALLEY_URL = "https://my-galley.fly.dev"
  GALLEY_PROXY_HEADER = "Fly-Client-IP"
  GALLEY_OWNERS = "you@example.com"
  GALLEY_SMTP_HOST = "smtp.example.com"
  GALLEY_SMTP_PORT = "587"
  GALLEY_SMTP_USERNAME = "galley"
  GALLEY_MAIL_FROM = "galley@example.com"
  GALLEY_MAIL_NAME = "Galley"

[mounts]
  source = "galley_data"
  destination = "/data"

[http_service]
  internal_port = 8080
  force_https = true
  # One machine, always running: its data is on one volume, and a stopped machine makes the
  # first reviewer wait for it to start.
  auto_stop_machines = "off"
  auto_start_machines = true
  min_machines_running = 1

  [[http_service.checks]]
    grace_period = "10s"
    interval = "30s"
    method = "GET"
    timeout = "5s"
    path = "/readyz"
```

The password is a secret, not an `[env]` line: step 3. `/readyz` is the front door's readiness,
and asks zonai: a relay that is down does not take the canvas away from reviewers already
signed in. `/status` also checks the relay (step 4).

What each setting does:

| Variable | What it is |
|---|---|
| `GALLEY_URL` | The address reviewers open. It is in every mail and link. |
| `GALLEY_OWNERS` | Emails, comma-separated: the root admins. They sign in without an invite, make galleys, and grant others that (step 4), with no restart. No grant revokes them. |
| `GALLEY_SMTP_HOST`, `_PORT` | The relay. The port is 587 by default. |
| `GALLEY_SMTP_TLS` | `true` for TLS from the first byte (port 465). Otherwise the relay must offer STARTTLS, or the password is not sent. |
| `GALLEY_SMTP_USERNAME`, `_PASSWORD` | Set together, or neither. |
| `GALLEY_MAIL_FROM`, `_NAME` | The sender. The address is required with a relay. |
| `GALLEY_PROXY_HEADER` | The header the proxy names the client in (below). |
| `GALLEY_DATA`, `GALLEY_HTTP` | Where the data is kept (`/data` in the image), and what to listen on (`0.0.0.0:8080`). |
| `GALLEY_ZONAI_PORT` | The port zonai listens on, on `127.0.0.1` only, behind the front door (`8090`). On a machine that runs other services, set it to a free port: zonai cannot share one. |
| `JWT_SECRET`, `PASSWORD_SECRET` | zonai's own. Left unset, they are made on the first start and kept in `/data/secrets.env`, readable by the server only, so a sign-in outlives a restart. Set both as secrets to choose them. |

A setting the server cannot read stops it, naming the setting, in `fly logs`. A setting left out
is left as it was, so to undo one, set it to what it should be.

**`GALLEY_PROXY_HEADER` only behind a proxy that sets that header.** Sign-in is rate limited per
client. Behind Fly's proxy every request comes from the proxy, so without the header all
reviewers share one limit, and one guesser locks everyone out. Fly's proxy names the client in
`Fly-Client-IP` (docs.fly.io/networking/request-headers). Not in `X-Forwarded-For`: its rightmost
address is Fly's own, and the rest are whatever the client sent. On a machine reached directly,
leave the header unset: a client would name any address it liked.

## 3. Create it

From the bundle's directory:

```sh
fly apps create my-galley
fly volumes create galley_data --size 1 --region iad
fly secrets set GALLEY_SMTP_PASSWORD='…'
fly deploy --ha=false --remote-only
```

`--remote-only` builds the image on Fly's builder, so no Docker is needed here. `--ha=false`
makes one machine. Two would each have a volume, and each its own galleys.

If the deploy stops at `pushing layer` for many minutes, stop it and add `--depot=false`, which
builds on Fly's own builder instead of Depot's. Seen on 2026-11-29: Depot's push of the
bundle's largest layer (about 140 MB) had not finished after 24 minutes; Fly's builder built
and pushed the same image (232 MB) in a few.

## 4. Check it

```sh
curl -fsS https://my-galley.fly.dev/version
curl -fsS https://my-galley.fly.dev/status
dart run galley_cli:galley login https://my-galley.fly.dev --email you@example.com
dart run galley_cli:galley link https://my-galley.fly.dev --create 'My app' --alias Me
dart run galley_cli:galley push
dart run galley_cli:galley invite reviewer@example.com
```

Then give whoever else makes galleys a grant, from your machine, with no restart or deploy:

```sh
dart run galley_cli:galley grant maker@example.com --server https://my-galley.fly.dev
dart run galley_cli:galley grant @your-company.example --server https://my-galley.fly.dev
dart run galley_cli:galley grants --server https://my-galley.fly.dev
dart run galley_cli:galley ungrant maker@example.com --server https://my-galley.fly.dev
```

A grant lets an email, or everyone at a domain, sign up uninvited and make galleys; `--admin`
lets one person grant and revoke too. A revoke stops their next galley and sign-up at once, and
leaves the galleys they made theirs. A public mail domain is refused as a domain, since anyone
can have an address there: grant those people by their email. `GALLEY_OWNERS` stays the root,
so editing it, and restarting, is only for the operator's own admins (DESIGN D38). In a galley
linked to the server, `--server` may be left out.

`/version` says which release of Galley is running (`{"galley": "0.5.2"}`), and the bundle's
`bundle.json` says the same of the bundle. `/status` names each part a sign-in needs, zonai and
the relay, with what is wrong with it, and answers 503 when anything is. zonai answers a code
sent even when the relay refused it, so this is where a dead relay shows. The code arrives by
mail. If none does, `fly logs` says why the relay refused it. `link` and `invite` print the
canvas's link for reviewers.

Check that the client header cannot be forged. Ask for codes for an address nobody invited,
naming another client, and see that the server limits you anyway. No mail is sent: the address
is declined, and the decline is answered as a sent code is, so nobody can ask which addresses
are invited. It still counts against the limit, 10 codes in 15 minutes per client:

```sh
for i in $(seq 11); do
  curl -s -o /dev/null -w '%{http_code} ' -H 'Fly-Client-IP: 203.0.113.9' \
    -H 'Content-Type: application/json' \
    -d '{"table":"users","type":"sendOtp","email":"nobody@example.invalid"}' \
    https://my-galley.fly.dev/auth
done
```

The last is 429. Then run it again with another made-up address. If the second run is limited
at once, the proxy
replaced the header, as it should. If it starts afresh, the client's own header got through:
unset `GALLEY_PROXY_HEADER` and say so in this repo's issues. Fly's docs do not say which.
Seen on 2026-11-29: the proxy replaced it. The 11th code was 429, and codes asked for after it,
naming `203.0.113.9` and then `198.51.100.7`, were each 429 at once.

## Updating

Update the server before the app's `galley_cli`: a push of 0.5.2 or later writes a round's
file rows in a way a server older than 0.5.2 refuses (`nothing is here`). An older push works
against a newer server.

Write a new bundle into a new directory with the new release, copy `fly.toml` in, and run
`fly deploy --ha=false --remote-only` from there. The data is on the volume and stays. zonai
applies the new bundle's migrations when it starts. `curl https://my-galley.fly.dev/version`
names the new release once the machine runs it. A server older than 0.5.1 has no `/version`:
its canvas answers that path instead.

## No dashboard

zonai's dashboard is not reachable from the internet. The front door passes only the requests
Galley's clients make, and never a superuser's sign-in, whose token would pass every rule
(DESIGN D19). A round left unfinished by a push that died is finished by
`galley push --resume`.

## What is not done

- The `linux-x64` bundle of 0.4.0 runs on Fly (2026-11-29): `/readyz` was ok, `/status` was
  503 for the missing relay alone, `/` was the canvas, and the limit held against a forged
  header. 0.5.0's and then 0.5.1's replaced it there the same day: `/readyz` was ok, and
  `/version` answered `{"galley":"0.5.1"}`. A sign-in, a push and a review on it have not
  been tried, since it has no relay yet.
- The `linux-arm64` bundle of 0.5.1 ran on 2026-11-29 in an arm64 Debian 12 VM (qemu, not a
  host), with a debugging mail relay: `/readyz` ok, `/status` 200, `/version` 0.5.1, a code
  mailed and signed in with, a galley made, a round of 20 files pushed and pulled, and a
  frame refused to a stranger (401). The same day it went live on the first adopter's arm64
  host (an Ampere machine): `/version` 0.5.1, `/readyz` ok, and `/status` 200 with
  zonai and the relay both well. 0.5.2 replaced it there the same day, served first: a push
  of 467 files from a pinned `v0.5.2` finished in one go, with no `--resume` and no limit
  met, where 0.5.1's push of the same files had needed three tries a minute apart.
- Backups are Fly's daily snapshots of the volume, and nothing else.
- Only an owner in `GALLEY_OWNERS`, or someone an admin granted, makes a galley (DESIGN
  D38). A maker can still fill the disk: there is no quota on rounds (DESIGN D15).
