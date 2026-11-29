# Changelog

All notable changes to this package. It follows [semantic versioning](https://semver.org): before
1.0, a minor version is a breaking change, and every other release, new features included, is a
patch (DESIGN D8).

## 0.4.0

The first release (DESIGN D19).

- Galley's server as a zonai project: its tables, member-scoped views and row rules, and the
  `before*` hooks that call galley_server's judge in process before every write. Rate limits
  set per table and on asking for a code. A sign-up is allowed only for an invited email or an
  owner named in `GALLEY_OWNERS`. Sign-in codes are mailed in Galley's template.
- Tested served, against the pinned zonai.
