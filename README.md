<img src="Resources/AppIcon-1024.png" width="128" alt="Starr app icon">

# Starr

An offline-first Jellyfin client for macOS.

[![CI](https://github.com/melvinsh/starr/actions/workflows/ci.yml/badge.svg)](https://github.com/melvinsh/starr/actions/workflows/ci.yml)
[![License: GPL-3.0-or-later](https://img.shields.io/badge/license-GPL--3.0--or--later-blue)](LICENSE)
[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-black)](https://www.apple.com/macos/)
[![Swift 6.1](https://img.shields.io/badge/Swift-6.1-orange)](https://swift.org)

Starr syncs your Jellyfin library into a local SQLite cache, plays it with a
native decode engine, and keeps working when the server is unreachable. Seen
state, resume positions, and downloads are written locally first and reconciled
with the server when it comes back.

## Features

- **Library sync** — movies, shows, seasons, episodes, albums, artists, and tracks are cached locally from Jellyfin.
- **Sidebar sections** — Overview, Movies, Shows, Music, and Downloads.
- **Shelves** — Continue Watching and Recently Added on the Overview.
- **Global search** across the cached library.
- **Seen / unseen and downloaded states**, each with its own toggle and both undoable.
- **Direct-play video** with external subtitles, and server-side resume and progress reporting.
- **Offline downloads** that resume after an interrupted transfer.
- **Music queue** with shuffle and repeat, including downloaded tracks.
- **Custom request headers** for reverse proxies such as Cloudflare Access.
- **Player shortcuts** — space to pause, `←`/`→` to seek 10 s, `F` for full screen, `Esc` to leave full screen or close the player.
- **App-wide space** pauses and resumes music when the video player is closed.

## Requirements

- macOS 15 or later
- Xcode 16.3 or later (Swift 6.1 toolchain)
- Jellyfin 10.10 or later
- `git` and `make`

## Build and run

```sh
make build     # release build of the Starr executable
make app       # assemble and ad-hoc sign dist/Starr.app
make run       # open the app
make test      # run the test suite
```

The Makefile points `DEVELOPER_DIR` at `/Applications/Xcode.app/Contents/Developer`.
Override it when Xcode lives elsewhere:

```sh
make build DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer
```

Plain `swift build` fails on this project: AetherEngine's prebuilt frameworks
need the full Xcode toolchain rather than the standalone Command Line Tools.
Use `make`, or export the same `DEVELOPER_DIR` before calling SwiftPM directly.

`make app` produces an ad-hoc signed bundle (`codesign --sign -`). It is not
notarized, so the first launch needs **Open** from the Finder context menu or
`xattr -d com.apple.quarantine`.

## Configuration

Sign in with the base URL of your Jellyfin server. A bare host such as
`server.local:8096` gets `http://` prepended; trailing slashes are stripped; only
`http` and `https` are accepted.

The login form also takes optional custom headers, one `Name: Value` per line.
Blank lines and `#` comments are ignored. This is what a Cloudflare Access
service token looks like:

```
# Cloudflare Access
CF-Access-Client-Id: <id>.access
CF-Access-Client-Secret: <secret>
```

The headers are attached to API, image, and stream requests. `Authorization`
stays owned by the app.

Starr keeps its state in your user library:

| Path | Contents |
| --- | --- |
| `~/Library/Application Support/Starr/starr.sqlite` | Library cache, user data, download records |
| `~/Library/Application Support/Starr/session.json` | Server URL, token, device ID, headers (mode `0600`) |
| `~/Library/Application Support/Starr/headers.txt` | Header text kept for the login form (mode `0600`) |
| `~/Library/Application Support/Starr/Downloads/` | Downloaded media and subtitles, one directory per item |
| `~/Library/Caches/Starr/Images/` | Poster and backdrop cache |

See [`docs/CONFIGURATION.md`](docs/CONFIGURATION.md) for the full set of rules
and the live-test variables.

## How it works

The SwiftUI app owns view state and playback surfaces; `StarrCore` owns the API
client, the SQLite cache, downloads, and progress reconciliation. Every read
comes from the local database, so the UI does not wait on the network. A
single-flight outbox retries pending user-data writes with backoff.

```mermaid
flowchart LR
  UI["SwiftUI views"] --> App["AppModel<br/>(@MainActor)"]
  App --> Core["StarrCore actors"]
  Core --> API["Jellyfin REST API"]
  Core --> DB[("starr.sqlite<br/>GRDB")]
  App --> Engine["AetherEngine<br/>playback"]
  App --> DL["DownloadManager"]
  DL --> Files["Downloads/{itemId}"]
```

[`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) covers the modules, data flows,
persistence, and concurrency model in more detail.

## Tests

`make test` runs the offline suite; nothing touches the network, and live tests
stay skipped unless you opt in.

| Variable | Meaning |
| --- | --- |
| `STARR_LIVE_URL` | Server base URL, e.g. `http://127.0.0.1:8096` |
| `STARR_LIVE_USER` | Username; defaults to `tester` |
| `STARR_LIVE_PASSWORD` | Password; defaults to empty |
| `STARR_LIVE_HEADERS` | JSON object of extra request headers |
| `STARR_LIVE_ITEM_ID` | Item used by the range-stream and outbox tests |
| `STARR_LIVE_WRITE=1` | Allow the outbox test to write user data |

```sh
STARR_LIVE_URL=http://127.0.0.1:8096 \
STARR_LIVE_USER=tester STARR_LIVE_PASSWORD=secret \
STARR_LIVE_ITEM_ID=<item-id> \
make test
```

Point `STARR_LIVE_WRITE=1` only at a disposable server: the outbox test changes
playback position and restores it afterwards.

## Privacy and security

Starr has no telemetry and makes no network requests except to the Jellyfin
server you configure. The session token and custom headers live in files only
your user can read; they are not in the Keychain (see below). The app allows
plain HTTP so a LAN server without TLS works. See [`SECURITY.md`](SECURITY.md)
for the security model and how to report a problem.

## Contributing

Bug reports and pull requests are welcome. Read
[`CONTRIBUTING.md`](CONTRIBUTING.md) for the build commands, style, and testing
expectations.

## License

Starr is free software under the GNU General Public License, version 3 or later.
See [`LICENSE`](LICENSE). Third-party components and their license texts are
listed in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) and
[`LICENSES/`](LICENSES).

## Acknowledgements

- [Jellyfin](https://jellyfin.org) — the media server and API this client speaks.
- [AetherEngine](https://github.com/superuser404notfound/AetherEngine) and [FFmpeg](https://ffmpeg.org) — playback and decoding.
- [GRDB.swift](https://github.com/groue/GRDB.swift) — SQLite access.
- [LibDovi](https://github.com/superuser404notfound/LibDovi) — Dolby Vision metadata.
- [SMBClient](https://github.com/kishikawakatsumi/SMBClient) — SMB support in AetherEngine.
- [dav1d](https://code.videolan.org/videolan/dav1d), [zimg](https://github.com/sekrit-twc/zimg), and [libzvbi](https://github.com/zapping-vbi/zvbi) — decoding and conversion blocks inside the FFmpeg frameworks.
