<div align="center">

<img src="docs/images/icon.png" width="128" alt="Pulldown icon">

# Pulldown

**Convert images, sound and video, on your Mac.**

Drop in a file and choose a format, or say what you want.<br>
Every edit runs locally and writes a new file. Your originals are never changed.

![macOS 15+](https://img.shields.io/badge/macOS-15%2B-111?style=flat-square&logo=apple)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-only-111?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-SwiftUI%20%2B%20FFmpeg-F05138?style=flat-square&logo=swift&logoColor=white)

</div>

<br>

<p align="center">
  <img src="docs/images/convert.png" width="49%" alt="An image with the formats it can become">
  <img src="docs/images/chat.png" width="49%" alt="An edit described in the chat, shown as a card before it runs">
</p>

## What it does

| | |
| --- | --- |
| **Convert** | One click on a format. Drop in a mixed pile, and images, sound and video each get their own row. |
| **Presets** | Smaller, resize, crop, trim, GIF, PDF and more. The ones that suit the file come first. Save your own. |
| **Trim** | Drag the handles on the filmstrip. *Fast* copies the video and starts on a keyframe, *Exact* cuts on the frame you chose. |
| **Scenes** | Finds where one shot changes to the next, and the handles stick to those marks. |
| **Chat** | Say it in your own words, in any language: “remove the middle scene and fade out”. You see the edit as a card, can change every value, then run it. |
| **Effects** | More than 60, for colour, light, style, motion and sound. Ask for “warmer and a bit of film grain” and see a preview before it runs. |
| **Queue** | Several files at once, with progress and time left. A stopped or failed job leaves nothing behind. |
| **Local and private** | Editing works offline and without an account. Never overwrites a file. |

## Formats

| Kind | Converts to |
| --- | --- |
| **Images** | JPEG, PNG, HEIC, WebP, AVIF, TIFF, PDF, BMP, ICO, GIF |
| **Sound** | MP3, M4A, WAV, FLAC, AIFF, Apple Lossless |
| **Video** | MP4, MOV, MKV, WebM, ProRes, GIF, or any of the sound formats |

It opens everything macOS and FFmpeg can read, such as camera RAW, PSD and AVI. When the new format can hold the video as it is,
Pulldown copies it without re-encoding, which takes seconds.

## Presets

| For images | For video and sound |
| --- | --- |
| Make it smaller | Make it smaller |
| Fit a size limit | Fit a size limit |
| Resize | Make it play anywhere (MP4 with H.264 and AAC) |
| Crop and turn | Trim, fast or exact |
| Remove hidden details, such as the location | Audio only, or remove the audio |
| Combine into a PDF | Make a GIF |
| Turn images into a video | Save one frame, or many, as images |

Encoding uses the Mac's own video hardware. An ffmpeg of your own can be set in **Settings › Advanced**;
if it includes x264, *Best compression* appears as a quality level.

## The chat

The chat uses the [Claude Code](https://code.claude.com) installed on your Mac and your own Claude plan. Without it,
everything except the chat works.

Claude receives your message, the file name and technical details such as length and codecs, never the video itself. It has one
tool: proposing an edit. Pulldown checks every proposal and builds the ffmpeg command itself, so Claude can't run commands or
open files.

| Mode | What happens |
| --- | --- |
| **Normal** | Shows each edit and waits for *Run* |
| **Auto** | Runs each edit as soon as it passes the checks, as a new file |

Pulldown is not made or endorsed by Anthropic.

## Build and run

You need macOS 15 or later on Apple Silicon, with Xcode or just the Command Line Tools. The first build downloads the source of
FFmpeg, LAME, libwebp, libvpx and Opus, checks it and compiles it, which takes a few minutes.

```bash
scripts/build_app.sh && open dist/Pulldown.app
```

To package a `.dmg`:

```bash
scripts/make_dmg.sh
```

The build is ad-hoc signed, so macOS may ask you to allow it once in
**System Settings › Privacy & Security**. To sign with a Developer ID, set `SIGN_IDENTITY`; to also
notarise, set `NOTARY_PROFILE`.

Run the tests with:

```bash
swift test
```

## Keyboard

| Action | Keys | | Action | Keys |
| --- | --- | --- | --- | --- |
| Open file | <kbd>⌘</kbd> <kbd>O</kbd> | | Play or pause | <kbd>Space</kbd> |
| Add files | <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>O</kbd> | | One frame / one second | <kbd>←</kbd> <kbd>→</kbd> / with <kbd>⇧</kbd> |
| Preset 1 – 9 | <kbd>⌘</kbd> <kbd>1</kbd> – <kbd>9</kbd> | | Trim start / end here | <kbd>I</kbd> / <kbd>O</kbd> |
| Run | <kbd>⌘</kbd> <kbd>Return</kbd> | | Stop all jobs | <kbd>⌘</kbd> <kbd>.</kbd> |
| Chat | <kbd>⌘</kbd> <kbd>K</kbd> | | Queue | <kbd>⌘</kbd> <kbd>J</kbd> |
| Model and effort | <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>M</kbd> | | Stop the reply | <kbd>Esc</kbd> |

## Licence

Pulldown is released under the [MIT licence](LICENSE). The app includes FFmpeg (LGPL 2.1) with LAME (LGPL), libwebp, libvpx and Opus (BSD) as a
separate, unmodified program; their licences and build settings are in **About Pulldown**.
