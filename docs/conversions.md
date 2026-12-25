# Converting files

Added to [design.md](design.md) on 25 December 2026. Pulldown is a converter for images, sound and video first, and an editor second.

## Convert comes first

The first thing under a file is **Convert to**, a row of the formats that fit it. The presets sit below it as **Or edit**.

- The format the file already has is left out, and the last one chosen for each kind is remembered.
- One or two chips appear only where they matter, such as quality.
- Several files become a batch, with one row per kind: images, sound, video. The button counts the files it can change.
- The result is saved next to the original under a new name. Originals are never changed.

| Kind | Opens | Converts to |
| --- | --- | --- |
| Images | Everything macOS can read, such as JPEG, PNG, HEIC, WebP, AVIF, TIFF, BMP, PSD and camera RAW | JPEG, PNG, HEIC, WebP, AVIF, TIFF, PDF, BMP, ICO, GIF |
| Sound | Everything ffmpeg can read | MP3, M4A, WAV, FLAC, AIFF, Apple Lossless |
| Video | Everything ffmpeg can read, and moving GIFs | MP4, MOV, MKV, WebM, ProRes, GIF, or any sound format |

## Images

- **Rotation:** the picture always comes out the way up it was shown.
- **See-through areas:** kept where the format can. In JPEG and BMP they become white, and the window says so first.
- **Location and camera data:** kept when the format can hold it. *Remove hidden details* takes it out without touching the picture.
- **Colours:** the colour profile is kept.

| Preset | Result | Chips |
| --- | --- | --- |
| Make it smaller | Same format, or JPEG for a photo in a lossless format | Quality |
| Fit a size limit | An image under the chosen size | Megabytes |
| Resize | Never larger than the original | Longest side or percent |
| Crop and turn | As it looks on screen | Turn, shape |
| Remove hidden details | Same picture without location, camera and author | None |
| Combine into a PDF | One page per image, in the order shown | Page size |
| Turn images into a video | One image after another | Seconds per image |

## Sound and video

- **Copying:** converting copies the streams when the new format can hold them, which takes seconds, and re-encodes only when it must. “Change container” is gone as a preset of its own.
- **Kept:** title, artist and cover, where the format can hold them.
- **Images from a video:** *Save this frame* and *Save frames as images*, which makes a folder.

## How it works

Images run through macOS itself (ImageIO), except writing WebP. WebP, VP9 and Opus come from libwebp, libvpx and libopus in the bundled ffmpeg, all under BSD licences. Images use the same checked edit plans as video, so the chat can do all of this too.

## Left out for now

Documents such as Word or EPUB, PDF to image, SVG, and editing pictures beyond crop, turn and resize. Background removal and depth maps stay in ZFight.
