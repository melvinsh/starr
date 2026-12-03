# Third-party notices

Starr is licensed under the GNU General Public License, version 3 or later
(see [`LICENSE`](LICENSE)). It builds on the components below. Full license
texts are in [`LICENSES/`](LICENSES).

| Component | Version | License | Role in Starr | Text |
| --- | --- | --- | --- | --- |
| [AetherEngine](https://github.com/superuser404notfound/AetherEngine) | 7.78.0 | LGPL-3.0-or-later with App Store/DRM exception | Playback and decode engine; statically linked | [`AetherEngine-LGPL-3.0.txt`](LICENSES/AetherEngine-LGPL-3.0.txt) |
| [FFmpeg](https://ffmpeg.org) via [FFmpegBuild](https://github.com/superuser404notfound/FFmpegBuild) | 3.19.3 (FFmpeg n8.1.3) | LGPL-2.1-or-later | Decoders, demuxers, filters; shipped as replaceable `AetherLib*.framework` bundles | [`FFmpeg-LGPL-2.1.txt`](LICENSES/FFmpeg-LGPL-2.1.txt) |
| [GRDB.swift](https://github.com/groue/GRDB.swift) | 7.12.1 | MIT | SQLite persistence; statically linked | [`GRDB-MIT.txt`](LICENSES/GRDB-MIT.txt) |
| [LibDovi](https://github.com/superuser404notfound/LibDovi) | 2.2.0 | MIT | Dolby Vision RPU parsing, via AetherEngine; statically linked | [`LibDovi-MIT.txt`](LICENSES/LibDovi-MIT.txt) |
| [SMBClient](https://github.com/kishikawakatsumi/SMBClient) | 0.3.1 | MIT | Transitive AetherEngine dependency for its SMB product, which Starr does not link | [`SMBClient-MIT.txt`](LICENSES/SMBClient-MIT.txt) |
| [dav1d](https://code.videolan.org/videolan/dav1d) | bundled with FFmpegBuild | BSD-2-Clause | AV1 decoding; shipped as `AetherLibdav1d.framework` | [`dav1d-BSD-2-Clause.txt`](LICENSES/dav1d-BSD-2-Clause.txt) |
| [zimg](https://github.com/sekrit-twc/zimg) | bundled with FFmpegBuild | WTFPL | Colorspace conversion; shipped as `AetherLibzimg.framework` | [`zimg-WTFPL.txt`](LICENSES/zimg-WTFPL.txt) |
| [libzvbi](https://github.com/zapping-vbi/zvbi) | bundled with FFmpegBuild | LGPL-2.0-or-later (conveyed under LGPL-2.1), `ure.c` MIT | Teletext/VBI; shipped as `AetherLibzvbi.framework` | [`FFmpeg-LGPL-2.1.txt`](LICENSES/FFmpeg-LGPL-2.1.txt), [`libzvbi-MIT.txt`](LICENSES/libzvbi-MIT.txt) |

## LGPL compliance

The LGPL components are used under the LGPL, not the GPL. Starr's own source is
GPL-3.0-or-later, which is compatible with those licenses.

- **AetherEngine** is statically linked into the Starr executable. Complete
  corresponding source for Starr is this repository; AetherEngine's source is
  the upstream repository linked above, at the pinned revision in
  [`Package.resolved`](Package.resolved).
- **FFmpegBuild** (FFmpeg, dav1d, zimg, libzvbi) ships as dynamically linked
  frameworks. `make app` copies `AetherLib*.framework` into
  `Starr.app/Contents/Frameworks`, so the libraries stay separate from the
  executable and can be rebuilt or replaced with a compatible version. Upstream
  sources are the FFmpegBuild repository and the projects listed above, pinned
  in `Package.resolved`.

Neither LGPL component is modified by Starr. Their own build scripts apply and
publish their local patches.

## Regenerating this directory

The license texts are copied from SwiftPM checkouts after `make build`:

```sh
cp .build/checkouts/AetherEngine/LICENSE LICENSES/AetherEngine-LGPL-3.0.txt
cp .build/checkouts/FFmpegBuild/LICENSE LICENSES/FFmpeg-LGPL-2.1.txt
cp .build/checkouts/FFmpegBuild/LICENSES/dav1d.BSD-2-Clause.txt LICENSES/dav1d-BSD-2-Clause.txt
cp .build/checkouts/FFmpegBuild/LICENSES/zimg.WTFPL.txt LICENSES/zimg-WTFPL.txt
cp .build/checkouts/FFmpegBuild/LICENSES/libzvbi-ure.MIT.txt LICENSES/libzvbi-MIT.txt
cp .build/checkouts/GRDB.swift/LICENSE LICENSES/GRDB-MIT.txt
cp .build/checkouts/LibDovi/LICENSE LICENSES/LibDovi-MIT.txt
cp .build/checkouts/SMBClient/LICENSE LICENSES/SMBClient-MIT.txt
```
