# SuperSpeaker · Source and licenses

SuperSpeaker is a modified macOS application based on **AudioSync v0.9.4** by Yasser Sutojoyo Kusumo. The integrated application is distributed under the GNU General Public License, version 3 or any later version. See [LICENSE](LICENSE).

- [AudioSync v0.9.4](https://github.com/yassersutojoyo/audiosync/tree/v0.9.4) — Copyright © 2026 Yasser Sutojoyo Kusumo. The build fetches the pinned source archive, verifies its SHA-256, then applies the scripts in `Engine/`. Changes cover the bilingual macOS interface, localized engine notices and pairing prompts, source and output routing, per-receiver timing, local TV transport, device observation and idle scheduling. The scripts retain the upstream license and third-party notices.
- [FFmpeg 8.0.3](https://ffmpeg.org/releases/ffmpeg-8.0.3.tar.xz) — Copyright © the FFmpeg developers, LGPL-2.1-or-later for this configuration. The build compiles an independent encoder executable from unmodified sources. See [the exact configure flags](Engine/build-ffmpeg.sh) and [FFmpeg licensing](https://ffmpeg.org/legal.html).
- Rust dependencies are pinned by the upstream Cargo lockfiles. Dependency notices are generated during the build.

Built bundles contain notices, build inputs and the two source archives in `Contents/Resources/ThirdParty/`. This repository publishes the controller source and integration patches. It contains no third-party binary distribution. Device and service names in the documentation identify compatibility. The project is independent of the vendors.
