# Contributing

Thanks for taking the time to improve Starr.

## Before you start

- macOS 15 or later with Xcode 16.3 or later (Swift 6.1).
- `git` and `make`.
- A Jellyfin server to test against if you touch API behavior or playback.

For a large change, open an issue first so the direction is agreed before you
write code.

## Build and test

```sh
make build     # release build
make app       # assemble and ad-hoc sign dist/Starr.app
make test      # test suite
```

`swift build` on its own fails: AetherEngine's prebuilt frameworks need the full
Xcode toolchain. The Makefile exports `DEVELOPER_DIR` for you. If Xcode is not at
`/Applications/Xcode.app`, pass it explicitly:

```sh
make build DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer
```

Run `make test` before opening a pull request. The offline suite must pass
without a server; live tests are opt-in and never required for a PR.

## Style

- Two-space indentation, no tabs.
- Swift 6 concurrency: keep `StarrCore` services as actors, keep UI state on
  `@MainActor`, and do not add `@unchecked Sendable` without a comment
  explaining the invariant.
- `StarrCore` must stay free of SwiftUI and AppKit imports.
- Prefer a small pure type in `StarrCore` over logic embedded in a view.
- Follow the surrounding code rather than introducing a second convention.

## Tests

- Behavior changes in `StarrCore` need a test in `Tests/StarrCoreTests`. Assert
  observable behavior, not wiring.
- View changes need a manual check on a real window: layout, keyboard
  shortcuts, and the offline path.
- If you add a test that needs a server, gate it on an environment variable
  like the existing live suite. See [`docs/CONFIGURATION.md`](docs/CONFIGURATION.md).

### Live-test rules

- Never commit real server data: hostnames, usernames, item IDs, paths, or
  viewing history belong in environment variables or synthetic fixtures.
- `STARR_LIVE_WRITE=1` writes user data. Use it only against a disposable server.
- Keep fixtures synthetic. If you need a new one, invent IDs and names rather
  than trimming a real response.

## Pull requests

- One focused change per pull request.
- Describe what changed and how you verified it (`make test`, a manual UI check,
  a live-server run).
- Update `README.md` or `docs/` when you change behavior a user or contributor
  would look up.

## License of contributions

By submitting a pull request you agree that your contribution is licensed under
the GNU General Public License, version 3 or later, the same license as Starr.
See [`LICENSE`](LICENSE).
