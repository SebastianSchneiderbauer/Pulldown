# Effects

The chat can change how a file looks and sounds, not only cut and convert it. Added on 25 December 2026.

## How it works

Claude proposes a step `effect` with a name from a fixed catalogue, values for its options and, if wanted, a start and an end. The catalogue is in [Effects.swift](../Sources/PulldownCore/Effects.swift).

- **Checked:** every option has its own range or list of values. Anything else is refused with a reason, so Claude can correct it.
- **No filter text:** Pulldown writes the ffmpeg command itself from the checked values. No effect can open a file, use the network or run somebody else's expression.
- **Combined:** effects run in the given order, together with resizing, cropping and turning.
- **Parts:** start and end count in the original file and follow the cuts. Effects that need the whole file say so.

## What there is

| Area | Effects |
| --- | --- |
| Colour and light | Brightness, contrast, midtones, hue, saturation, one colour range, vibrance, exposure, warmth, balance, curves, channel mix, sepia, black and white, tint, one colour only, false colours, inverted, fewer colours, automatic contrast and white balance |
| Look | Blur, directional blur, sharpen, clarity, dark corners, film grain, large pixels, outlines, relief, oil painting, colour fringes, lens shape, straighten, box, border, less noise, smooth surfaces and gradients |
| Motion (video) | Backwards, smooth motion, steadier picture, light trails, motion blur, less flicker, less noise, remove interlacing |
| Sound | Bass, treble, equaliser, cut low or high, even loudness, compressor, clearer speech, less noise, clicks and S sounds, echo, room, pitch, chorus, flanger, phaser, tremolo, vibrato, distortion, wider stereo, telephone |
| Images only | Make a colour see-through |

## On the card

Every value is a chip that can be changed. For videos the card shows the picture at the playhead with the effects, for images the window itself shows it. Sound effects have no preview.

## Limits

- Claude can't see the picture, so an effect covers all of it or one colour range, never “the sky” or “the face”.
- Text on a video isn't possible: the bundled ffmpeg has no font library.
- Brightness and contrast are Pulldown's own formula, because ffmpeg's filter for it is GPL.
- HDR videos become standard colour when a picture effect is used.
- Playing backwards needs all pictures in memory, so long videos have to be trimmed first.
