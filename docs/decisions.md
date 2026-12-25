# Decisions

Answers to the open points in [design.md](design.md), 25 December 2026. Where the two differ, this file wins.

| Point | Decision |
| --- | --- |
| Audience | Sebastian and friends. Anthropic's terms need confirming before a public release. |
| Distribution | A .dmg outside the App Store |
| Edit plans in the chat | Two modes: Normal asks before every run, Auto runs a checked plan at once |
| Scene detection | Part of version 1, on the Mac itself |
| Encoding | VideoToolbox only. No GPL parts in the bundled ffmpeg. |
| Conversion | Comes first, for images, sound and video. See [conversions.md](conversions.md). |
| Effects in the chat | A fixed catalogue with checked values. Claude never writes filter text. See [effects.md](effects.md). |
| WebP and WebM | libwebp, libvpx and libopus (BSD) are linked into the bundled ffmpeg |
| MP3 | LAME (LGPL) is linked into the bundled ffmpeg, which has no MP3 encoder of its own |
| Licence | MIT for Pulldown's own code |
| Look | ZFight's layout, type and greys, with Pulldown's orange as the only accent |

## Carried over from ZFight

ZFight was only read, never changed.

- **Project setup:** Swift package without an Xcode project, macOS 15 on Apple Silicon, `Sources`, `Tests`, `Packaging`, `scripts` and `docs`, ad-hoc signing with an optional Developer ID.
- **Interface:** `theme.json`, the theme and motion types, buttons, segmented control and surfaces. Springs use the values from Pulldown's design.
- **README and icon:** drafted last, for approval.
