# Changelog

All notable changes to this package. It follows [semantic versioning](https://semver.org): before
1.0, a minor version is a breaking change, and every other release, new features included, is a
patch (DESIGN D8).

## Unreleased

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
