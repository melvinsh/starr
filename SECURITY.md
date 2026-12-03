# Security policy

## Reporting a vulnerability

Report privately through GitHub Security Advisories:
<https://github.com/melvinsh/starr/security/advisories/new>.

Please do not open a public issue for a vulnerability. Include the Starr
version or commit, the macOS version, the affected code path, and a
reproduction. Expect an initial response within a week.

## Supported versions

Only `main` is supported. Starr is a source-built desktop app, so there are no
versioned binaries to patch: a fix ships as a new commit.

## Security model

Starr is a single-user, locally built macOS app. It talks to exactly one
Jellyfin server, the one you sign in to, and does nothing else on the network.
There is no telemetry, no crash reporting, no analytics, and no remote code
loading or self-update.

These are deliberate tradeoffs, not oversights:

**The session token is in a file, not the Keychain.** `session.json` is written
with mode `0600` in `~/Library/Application Support/Starr` and is protected by
your account's file permissions and login. The Keychain is stricter, but the app
is ad-hoc signed (`codesign --sign -`), so every rebuild changes its code
identity and the Keychain treats it as a new application, prompting for the
login password on each launch. A locally built client whose threat model is
"other processes of the same user" gains little from the Keychain.

**Custom headers are stored in plaintext.** `headers.txt` (mode `0600`) holds the
proxy headers so the login form can prefill them, and `session.json` holds them
too. If you configure a Cloudflare Access service token or similar, treat it as
readable by anything running as your user.

**Plain HTTP is allowed.** ATS exceptions in `Resources/Info.plist` permit
`http://` servers, because a LAN Jellyfin instance often has no certificate.
Traffic to such a server, including the access token, is not encrypted on the
wire. Use `https://` for a server reachable beyond your network.

**The app is not notarized.** `make app` produces an ad-hoc signed bundle. Gate
the first launch deliberately:

```sh
open dist/Starr.app            # then Open from the Finder context menu, or
xattr -d com.apple.quarantine dist/Starr.app
```

## What is in scope

- Request construction and header handling (`Endpoints`, `CustomHeaders`)
- Stream, download, and subtitle URL building
- Local file permissions for the session and header files
- SQLite usage and untrusted JSON handling in `StarrCore`
- The download path layout (item IDs must not escape the downloads directory)
- Anything that would send data to a host other than the configured server

## What is out of scope

- Vulnerabilities in Jellyfin itself; report those to the Jellyfin project.
- Vulnerabilities in AetherEngine, FFmpeg, or the other bundled libraries; report
  them upstream. See [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).
- An attacker who already controls your macOS account or has your token; that
  attacker can read the same files the app can.
- Missing hardening that only matters for a multi-user host or a server exposed
  to the internet.
