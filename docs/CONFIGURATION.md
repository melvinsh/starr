# Configuration

Everything is configured from the login screen. There is no settings file to
edit by hand; the files below are written by the app.

## Server URL

`Endpoints.normalizeServerURL` applies these rules to what you type:

| Input | Result |
| --- | --- |
| `server.local:8096` | `http://server.local:8096` |
| `http://192.168.1.10:8096/` | `http://192.168.1.10:8096` |
| `  https://media.example.com/jellyfin/  ` | `https://media.example.com/jellyfin` |
| `ftp://example.com` | rejected |
| empty or whitespace | rejected |

- A URL without `://` gets `http://` prepended.
- Scheme must be `http` or `https`; anything else is rejected.
- Trailing slashes are stripped. A base path such as `/jellyfin` is kept.
- A host is required.

## Custom request headers

Use the headers field on the login screen for a reverse proxy in front of
Jellyfin, for example Cloudflare Access or an authenticated tunnel:

```
# Cloudflare Access
CF-Access-Client-Id: <id>.access
CF-Access-Client-Secret: <secret>
```

Rules:

- One `Name: Value` per line; the **first** colon separates the two.
- Blank lines and lines starting with `#` are ignored.
- Names must be RFC 9110 token characters, otherwise the line is rejected with
  `Invalid header name: …`.
- A line without a colon is rejected with `Header line is missing a colon: …`.
- `Authorization` cannot be overridden; the app always sends its own
  MediaBrowser header.

The headers are attached to API requests, image requests, and stream/download
requests. Values are stored in plain text, in
`~/Library/Application Support/Starr/headers.txt` (mode `0600`), and inside
`session.json`; see [`../SECURITY.md`](../SECURITY.md).

## Sign-out

Signing out, or a `401` from the server, does the following:

- deletes `session.json` and clears the token from the API client, image cache,
  and download manager;
- keeps `headers.txt`, so the login form can prefill your proxy headers;
- keeps the cached library in `starr.sqlite` and all files in `Downloads/`, so
  the app still opens with content and downloads survive until you sign in
  again.

## HTTP, HTTPS, and App Transport Security

Starr allows plain HTTP because Jellyfin servers on a LAN commonly have no
certificate. `Resources/Info.plist` therefore sets
`NSAppTransportSecurity.NSAllowsArbitraryLoads` and `NSAllowsLocalNetworking`.
The tradeoff: traffic to an `http://` server, including the access token, is not
encrypted on the wire. Use `https://` for anything reachable outside your own
network.

## Data locations

| Path | Contents | Mode |
| --- | --- | --- |
| `~/Library/Application Support/Starr/starr.sqlite` | Library cache, user data, download records | default |
| `~/Library/Application Support/Starr/session.json` | Server URL, token, user id, device id, headers | `0600` |
| `~/Library/Application Support/Starr/headers.txt` | Header text for the login form | `0600` |
| `~/Library/Application Support/Starr/Downloads/{itemId}/` | `media.{ext}` and `subs/{index}.{ext}` | default |
| `~/Library/Caches/Starr/Images/` | Artwork cache keyed by image tag, pruned to 500 MB | default |
| `UserDefaults` (`in.melv.starr`) | Last server URL, last username, device id | — |

Removing the Application Support directory resets the app to a signed-out,
empty state. Removing the Caches directory only costs a re-fetch of artwork.

## Live tests

The live suite stays skipped unless `STARR_LIVE_URL` is set. It talks to a real
server, so point it at a test instance.

| Variable | Meaning |
| --- | --- |
| `STARR_LIVE_URL` | Server base URL, e.g. `http://127.0.0.1:8096` |
| `STARR_LIVE_USER` | Username; defaults to `tester` |
| `STARR_LIVE_PASSWORD` | Password; defaults to empty |
| `STARR_LIVE_HEADERS` | JSON object of extra headers, e.g. `{"CF-Access-Client-Id":"id"}` |
| `STARR_LIVE_ITEM_ID` | Item for the range-stream and outbox tests; both are skipped without it |
| `STARR_LIVE_WRITE=1` | Lets the outbox test write user data |

```sh
STARR_LIVE_URL=http://127.0.0.1:8096 \
STARR_LIVE_USER=tester STARR_LIVE_PASSWORD=secret \
STARR_LIVE_ITEM_ID=<item-id> \
make test
```

`outboxRoundTrip` changes the playback position of the chosen item and restores
it when it finishes, including on failure. Only enable it on a server whose
state you can throw away.
