# Architecture

Starr is one Swift package with two targets. `Starr` is the SwiftUI app;
`StarrCore` is a UI-free library that can be tested without a window.

## Modules

| Module | Responsibility | Key types |
| --- | --- | --- |
| `Starr` | Views, app state, playback surfaces, window-level key handling | `StarrApp`, `RootView`, `AppModel`, `PlaybackController`, `MusicPlayer`, `ImageCache`, `LoginView`, `PlayerView` |
| `StarrCore` | Jellyfin API, DTO mapping, persistence, downloads, playback policy, queue math | `JellyfinClient`, `Endpoints`, `Models`, `LibraryService`, `LibraryStore`, `DownloadManager`, `DownloadGrouping`, `ProgressSync`, `PlaybackRules`, `MusicQueue`, `SessionStore`, `CustomHeaders`, `StarrDatabase` |

`StarrCore` has no SwiftUI or AppKit imports, so its tests are pure and fast.
`Tests/StarrCoreTests` covers API shapes, URL building, header parsing, store
queries, download ranges, playback rules, and queue behavior.

## Shape

```mermaid
flowchart TB
  subgraph App["Starr (main actor)"]
    Views["SwiftUI views"] --> AppModel
    AppModel --> Playback["PlaybackController"]
    AppModel --> Music["MusicPlayer"]
    AppModel --> Images["ImageCache"]
  end

  subgraph Core["StarrCore (actors)"]
    Client["JellyfinClient<br/>+ Endpoints + Models"]
    Library["LibraryService<br/>+ LibraryStore"]
    Sync["ProgressSync"]
    Downloads["DownloadManager"]
    Store["StarrDatabase"]
  end

  AppModel --> Client
  AppModel --> Library
  AppModel --> Sync
  AppModel --> Downloads
  Library --> Store
  Sync --> Store
  Downloads --> Store
  Playback --> Client
  Playback --> Library
  Client --> API["Jellyfin REST API"]
  Downloads --> Disk["Downloads/{itemId}"]
  Images --> Caches["Caches/Starr/Images"]
  Playback --> Engine["AetherEngine"]
  Music --> Engine
```

## Data flows

### Sign-in

1. `Endpoints.normalizeServerURL` turns the typed text into a scheme-qualified
   URL: it prepends `http://` when there is no scheme, strips trailing slashes,
   and rejects anything that is not `http`/`https` with a host.
2. `JellyfinClient.probe` calls `/System/Info/Public` with the app's login
   header, so a reverse proxy that requires a custom header answers correctly.
3. `JellyfinClient.authenticate` posts to `/Users/AuthenticateByName` and
   returns a `JellyfinSession` (server URL, token, user id, name, device id,
   custom headers).
4. `SessionStore.save` writes `session.json` as `0600`; the header text is
   mirrored to `headers.txt` so the login form can prefill it after sign-out.
5. `AppModel.adopt` configures the API client, image cache, and download
   manager with the new session, then loads the cached snapshot.

### Library sync

`AppModel.refreshLibrary` calls `LibraryService.syncAll`, which:

1. fetches `/Views` to validate the token,
2. fetches every item for `ItemType.allCases` in one paged request,
3. maps DTOs to `MediaItem` and calls `LibraryStore.replaceLibrary`.

`replaceLibrary` runs in a single write transaction: it upserts every
`libraryItem` row, deletes rows that are gone from the server, and preserves the
`userData` and `download` tables. `LibraryStore.snapshot` then rebuilds the
in-memory `LibrarySnapshot` (movies, series, seasons, episodes, albums, tracks,
Continue Watching, Recently Added) that the views read.

### Playback and the outbox

`PlaybackController.start` resolves a stream URL (download first, otherwise
`/Videos/{id}/stream?static=true`), attaches external subtitles as sidecar
requests, and asks `PlaybackRules` where to start:

- no resume when the item is already played, at position zero, or inside the
  last 30 seconds of the runtime.

While playing, a task every 10 seconds writes the position to `userData` with
`pending = 1` and reports `PlaybackProgress` to Jellyfin. A failed report backs
off for 30 seconds and flips `isOnline`; an unauthorized response signs the user
out. An item counts as played at 90% of its runtime.

`ProgressSync` flushes the pending rows. `flushIfNeeded` is single-flight: a
second caller awaits the pass already in flight instead of starting another. A
pending local row always wins over the server snapshot; the server value is
merged only after the update is accepted and only when the row did not advance
while the request was in flight. There is deliberately no timestamp merge.

`AppModel` drives flushes: after a sync, when the app becomes active, when
pending rows exist on a 30-second timer, and on demand after marking seen. A
failed pass backs off 5, 15, 30, then 60 seconds.

### Downloads

`DownloadManager` keeps at most **2** operations running. Each item downloads to
`Downloads/{itemId}/media.{ext}` with a `Range: bytes={n}-` request, so an
interrupted transfer resumes from the recorded byte count instead of restarting.
Subtitles land in `Downloads/{itemId}/subs/{streamIndex}.{ext}`. Progress is
persisted per chunk, which is what makes a crash survivable:

- a user pause sets `autoResume = false` and stays paused,
- an interrupted or retryable download sets `autoResume = true` and restarts
  when the network is back.

`reconcileInterruptedDownloads` runs at boot and requeues the resumable ones.
`DownloadGrouping` builds the show and album groups that the Downloads view renders.

### Image cache

`ImageCache` serves every poster, backdrop, episode thumbnail, and album cover
with a two-tier cache:

- one source file per server, item, tag, and kind, fetched at a canonical width
  (800 for primary art, 1280 for backdrops); smaller display sizes are decoded
  from that file, so changing view size never triggers another request,
- `NSCache` limited to 200 MB in memory, keyed by source plus display width,
- files in `~/Library/Caches/Starr/Images` pruned to 500 MB,
- the tag is part of the key, so artwork is fetched again only when Jellyfin
  reports a new tag, and 404s are remembered for the session,
- at most 4 concurrent fetches, with callers coalesced per artwork.

Images are requested through the same custom headers as the API, so a proxy in
front of the server sees consistent requests.

### Music

`MusicQueue` is a value type holding track order, an optional shuffle of that
order, and a repeat mode. `MusicPlayer` owns the engine and the queue, resolves
each track from a download when present and from the stream otherwise, and
advances with `next`/`previous`. The app-wide space key toggles playback through
`AppModel`, except while a text field has focus or the video player is open.

## Persistence

`StarrDatabase` wraps a GRDB `DatabasePool` and applies migrations in order:

| Migration | Change |
| --- | --- |
| `v1` | `libraryItem`, `userData`, `download` tables and their indexes |
| `v2-download-auto-resume` | `download.autoResume` |
| `v3-music` | `libraryItem.albumId`, `album`, `albumArtist` |

| Table | Contents |
| --- | --- |
| `libraryItem` | One row per cached item, plus the denormalized fields the views and player need |
| `userData` | Position, played flag, play count, favourite, and the `pending` outbox flag |
| `download` | State, byte counts, file paths, error, and the auto-resume flag |

Files under `~/Library/Application Support/Starr`:

- `starr.sqlite` — the database above,
- `session.json` — the encoded `JellyfinSession`, mode `0600`,
- `headers.txt` — the formatted custom headers, mode `0600`,
- `Downloads/{itemId}/` — media and subtitles.

## Concurrency

- `StarrCore` services are actors (`JellyfinClient`, `LibraryService`,
  `ProgressSync`, `DownloadManager`, `SessionStore`, `ImageCache`), so callers
  cannot touch their state directly. The database itself is safe across actors
  because GRDB serializes through the pool.
- The app layer is `@MainActor`: `AppModel`, `PlaybackController`,
  `MusicPlayer`, and every view. Actor calls hop off and back onto the main
  actor at the `await`.
- `ProgressSync.flushIfNeeded` is the one single-flight primitive; duplicate
  flush requests collapse into the running pass.
- `DownloadManager` bounds concurrency itself (2 operations) and exposes state
  as an `AsyncStream` of snapshots that `AppModel` mirrors into `downloads`.

## Adding a feature

| Concern | Where it goes |
| --- | --- |
| New Jellyfin endpoint | `JellyfinClient` method plus URL construction in `Endpoints` |
| New response field | DTO in `Models.swift`, then map it in `ItemDto.toMediaItem()` |
| New cached field | A migration in `StarrDatabase`, an upsert in `LibraryStore` |
| New server write | `LibraryStore` pending write, then `ProgressSync` flush |
| New global app state | `AppModel` published property, wired in `boot`/`adopt` |
| New view | A file in `Sources/Starr`, reachable from `RootView` |
| New pure rule | A type in `StarrCore` with a test in `Tests/StarrCoreTests` |
