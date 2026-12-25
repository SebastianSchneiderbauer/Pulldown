# Pulldown design doc

Dec 25, 2026 · @Sebastian

Pulldown is a local Mac app that converts and edits video with ffmpeg. Presets handle common jobs in one click, and a Claude chat handles everything you would rather describe.

## Scope

Version 1 takes a file from drop to finished result, by preset or by chat, on macOS only.

**In version 1**

- Drop one or more video, audio or GIF files, or open them from Finder
- Eight built-in presets, plus your own saved ones
- Trim by hand on a filmstrip
- Claude chat with a model picker, an effort picker and a reviewable edit plan
- A job queue with progress, cancel and time remaining
- Undo: every edit writes a new file, and the original is never changed

**Not in version 1**

- A multi-track timeline, transitions or titles
- AI that looks at the picture itself, such as “cut when the dog appears”
- Windows and Linux
- Background removal and depth maps, which belong to ZFight

Presets, trimming and the queue work offline and without a Claude account. Only the chat needs both.

## Window and flow

Pulldown has one window: the video in the middle, its filmstrip below, and presets under that. The chat opens on the right and the queue on the left, both only when needed.

*Diagram: The video stays the hero and the chat sits beside it (main window with the chat open and an edit waiting to run)*

+ holiday.mov
+ Removed
  + Kept (highlighted)
+ 0:00 · 1:42 · 1:52
+ Play anywhere
+ Smaller
+ GIF
+ Audio only
+ More
+ Cut the last 10 s
+ Edit plan · Cut from 1:42 to the end · New length 1:42 · Fast, no re-encoding
  + Run
+ Ask for an edit
  + Sonnet · Medium

1. **Drop** a file on the window or the Dock icon. An empty window shows one sentence and an Open button.
2. **Choose** a preset, drag the trim handles, or tell the chat what you want.
3. **Check** the edit. The filmstrip shows what stays and what goes.
4. **Run** it. The job moves to the queue, and you can start on the next file.
5. **Use** the result: drag it out of the window or show it in Finder. It is saved next to the original under a new name.

Dropping several files makes a batch, and the chosen preset applies to all of them.

## Presets

A preset is a saved edit plan, so presets and chat run through the same code. Each one needs a single click, and its one or two settings appear as quiet chips.

| Preset | Result | Chips |
| --- | --- | --- |
| Make it play anywhere | MP4, H.264 video, AAC audio | Quality |
| Make it smaller | HEVC at a lower bitrate | Quality, resolution |
| Fit a size limit | MP4 under a chosen file size | Size in MB |
| Change container | Same streams, new container, no re-encoding | MP4, MOV or MKV |
| Audio only | M4A, MP3 or WAV | Format |
| Remove audio | Same video without sound, no re-encoding | None |
| Make a GIF | Looping GIF with its own colour palette | Width, frames per second |
| Trim | The part between two handles | Fast or exact |

- **Suggestions:** Pulldown reads the file first and puts the fitting presets on top. An MKV that only needs a new container gets “Change container” first, because that takes seconds.
- **Fast or exact trim:** fast copies the streams and can only start on a keyframe. Exact re-encodes and cuts on the chosen frame. The chip says which one is active.
- **Your own presets:** any finished job, including one from the chat, offers “Save as preset”. Values tied to one file, such as “cut at 01:42”, are flagged before saving.

## Chat

The chat is a panel on the right that turns a sentence into an edit you can see, adjust and run. It opens with Cmd+K or the chat button, and the video makes room for it instead of being covered.

### Composer

- **Input:** one rounded field that grows line by line up to six lines, then scrolls. Enter sends, Shift+Enter adds a line.
- **Context chip:** shows which file the message is about, with its thumbnail. Dropping a file on the chat swaps the chip.
- **Time references:** typing `@` inserts the playhead position or the current selection as a chip, such as `01:42`.
- **Send button:** becomes a stop button while Claude works. The icon morphs in place, and Esc also stops.
- **Typing ahead:** the field stays usable during a reply. A message sent then waits above the composer and can be edited or removed.
- **Empty state:** one sentence and three suggestions based on the loaded file, such as “Cut the last 10 seconds”.

### Model and effort picker

One quiet chip in the composer shows the current choice, for example “Sonnet · Medium”. Clicking it opens a single popover that grows out of the chip.

- **Model:** a short list with one line on what each is good for. A highlight glides between rows.
- **Effort:** a stepped slider under the list, from Low to Max. The thumb snaps to each step on a spring, and the label changes with it.
- **Only real options:** the steps come from the chosen model. If a model lacks a step, the slider loses that stop with an animation and the thumb moves to the nearest lower one.
- **Timing:** a change applies to the next message, never to the reply in progress. Each reply shows its model and effort on hover.
- **Keyboard:** Cmd+Shift+M opens the picker. Up and Down change the model, Left and Right change the effort.
- **Default:** Sonnet at Medium, because most requests are short and clear. The last choice is remembered.

### Reply

1. **Within 100 ms:** your message lifts from the composer into the conversation, and a placeholder for the reply appears below it.
2. **While Claude thinks:** a status line breathes slowly and says what is happening, such as “Reading the file details”. No spinner.
3. **While text arrives:** it flows in smoothly behind the stream, not in bursts. The view follows only if you are at the bottom. Otherwise a “Jump to latest” pill appears.
4. **When the edit is ready:** the plan card grows out of the status line.

### Edit plan card

The card is the centre of the chat: it shows what will happen before anything happens.

- **Steps in plain words:** “Cut from 01:42 to the end”, “Scale to 1080p”. Each value is a chip you can click and change without asking Claude again.
- **Live preview:** the filmstrip dims the parts that will go. Hovering a step highlights its part of the strip.
- **Facts:** new length, whether it re-encodes, and a size estimate where one can be calculated.
- **One primary button:** “Run”. Copy command and Save as preset sit in a menu.
- **While running:** the button turns into the progress bar in the same place. When it finishes, the card’s icon hops once and the button becomes “Show in Finder”.
- **Follow-ups:** “make it 5 seconds shorter” updates the same card, and only the changed values move.

Pulldown asks before every run by default. A setting under Advanced runs plans straight away. It is safe to offer because originals are never overwritten.

### When something goes wrong

| Situation | What the person sees |
| --- | --- |
| Claude Code isn’t installed | The chat shows one sentence and a link to the install page. Presets keep working. |
| Not signed in | “Sign in to Claude Code”, which opens Anthropic’s own sign-in |
| Plan limit reached | The reset time if Claude Code reports it, and presets offered instead |
| Offline | The composer says so. The draft is kept. |
| Request is unclear | Claude asks one question, with tappable answers |
| Request isn’t possible | Claude says so in one sentence and offers the nearest thing that is |
| ffmpeg fails | The card shakes once and shows a plain reason. The log is one click away, and “Fix with Claude” sends it along. |

## Motion

Every state change in Pulldown moves on one of three springs from the `apple-design` skill, and all of them can be interrupted. The skill is binding: a control isn’t finished until it passes the skill’s checklist.

| Spring | Settles in | Overshoot | Used in Pulldown for |
| --- | --- | --- | --- |
| `snap` | about 150 ms | None | Presses, send and stop button, picker highlight, effort thumb, finish hop |
| `base` | about 250 ms | Almost none | Popovers, plan card, messages, queue rows |
| `spatial` | about 400 ms | Slight | Chat panel opening, video re-centring, switching files |

The skill’s sample code is written for the web, so Pulldown uses its values in SwiftUI. SwiftUI springs keep their speed when they are redirected, which is what makes a move interruptible.

```swift
extension Animation {
    static let snap    = Animation.spring(response: 0.157, dampingFraction: 1.0)
    static let base    = Animation.spring(response: 0.249, dampingFraction: 0.95)
    static let spatial = Animation.spring(response: 0.344, dampingFraction: 0.82)
}
```

**What moves, and how**

| Moment | Motion | Spring |
| --- | --- | --- |
| File dragged over the window | The drop area rises toward the pointer | `base` |
| File dropped | The thumbnail lands where it was dropped, then grows into the player | `spatial` |
| Chat opens | The panel slides in and the video re-centres and rescales. Panel content follows a beat later. | `spatial` |
| Message sent | The text moves from the composer to its place in the conversation | `base` |
| Picker opens or closes | Grows out of its chip and returns into it | `base` |
| Model or effort changes | Highlight or thumb glides, then the chip label crossfades | `snap` |
| Plan card appears | Grows out of the status line. Steps enter one after another. | `base` |
| Plan value changes | The filmstrip’s cut edge springs to the new time | `base` |
| Job starts | Run button becomes the progress bar | `base` |
| Job finishes | One hop of the icon | `snap` |
| Action refused | A small sideways shake, no dialog | `snap` |
| New video ready | The old frame stays until the new one is decoded, then a 150 ms crossfade | None |

**Rules that shape the code**

- Only position, scale and opacity animate. The picker highlight is the exception: SwiftUI’s matched geometry effect changes its real size, so its corners stay round.
- The progress bar is a full-width fill clipped by its track and moved by offset, not an animated width.
- Input always works during motion. Closing the chat halfway through opening turns it around smoothly.
- With Reduce Motion on, every move becomes a short fade.
- Nothing animates at rest, so an idle window costs almost no processor time.

## Architecture

Pulldown is a native Mac app with the same architecture as ZFight: SwiftUI for the interface, Swift for the core, and Core ML for on-device models. Claude and ffmpeg never touch each other, and every edit passes through the core.

*Diagram: Claude proposes, and only the core can start ffmpeg (how a request becomes a finished file)*

+ Pulldown app
  + Interface · Player, filmstrip, presets, chat and motion
  + Core · Owns plans, queue and files · Checks every plan · Builds ffmpeg arguments
  + Edit tool · Local MCP server · One action: propose an edit
+ Files · Originals are only read · Results are new files
+ ffmpeg and ffprobe · Ship with the app · Read details and convert
+ Claude Code · Already on the Mac · Uses the person’s own login
+ Claude, online · Gets text and file details, never the video
+ Interface ↔ Core
+ Edit tool → Core
+ Core → ffmpeg and ffprobe: checked arguments
+ Files ↔ ffmpeg and ffprobe
+ Claude Code → Edit tool: proposed plan
+ Claude Code ↔ Claude, online

- **The core is the only judge.** Presets, hand edits and chat all send it the same kind of plan.
- **The core also starts Claude Code** for each message and passes the streamed reply to the interface.
- **Everything is replaceable.** Without Claude Code, the right-hand column is missing and the rest works unchanged.

**How it maps to Swift**

- **Core:** a Swift package without any interface code, so it can be tested alone. It starts ffmpeg and Claude Code as separate processes.
- **Edit tool:** a small command-line helper inside the app bundle. Claude Code starts it, and it passes plans to the core over a local connection.
- **Player:** Apple’s AVKit. It can’t play every format ffmpeg reads, MKV and WebM among them, so the core makes a small preview copy for those.
- **Core ML:** version 1 needs no model. The layer is reserved for later on-device features, such as finding scene changes.
- **Distribution:** a .dmg outside the App Store. The App Store’s sandbox would stop Pulldown from starting the person’s own Claude Code.

## Edit plan

An edit plan is a short list of operations in a fixed format. Claude can only propose plans, and only Pulldown turns them into ffmpeg arguments.

```json
{
  "input": "file_1",
  "steps": [
    { "op": "trim", "end": 102.0, "mode": "fast" },
    { "op": "remove_audio" }
  ],
  "output": { "container": "mp4" }
}
```

| Operation | What it does |
| --- | --- |
| `trim` | Keep the part between a start and an end |
| `remove_range` | Cut out a part in the middle |
| `join` | Put several files in a row |
| `scale`, `crop`, `rotate` | Change the picture’s size, edges or orientation |
| `speed` | Faster or slower, with sound to match |
| `volume`, `remove_audio`, `extract_audio` | Change or take out the sound |
| `fade` | Fade picture and sound in or out |
| `encode` | Codec, quality, frame rate or target size |
| `gif` | Looping GIF with its own palette |

**Checks before anything runs**

1. The plan must match the format. Unknown operations are refused.
2. Times must fit the file’s real length, and sizes must be possible.
3. Files are referred to by ID, so Claude never supplies a path.
4. ffmpeg starts directly with a list of arguments, never through a shell.
5. The result is written under a temporary name and renamed when it is complete. An existing file is never overwritten.

A plan that fails a check goes back to Claude with the reason, at most twice. After that, the chat tells the person what didn’t work.

Anything outside this list isn’t possible in version 1. Raw ffmpeg filters from Claude are left out on purpose, because they can read other files and can’t be checked reliably.

## Claude Code connection

The chat runs the Claude Code already installed on the Mac, so usage counts toward the person’s own Claude plan. Pulldown never sees, stores or asks for a login.

**One process per message.** Each message starts Claude Code in print mode and continues the same conversation by its session ID. Changing the model or effort is then just a different flag on the next message.

```text
claude -p
  --input-format stream-json --output-format stream-json
  --verbose --include-partial-messages
  --model sonnet --effort medium
  --resume <session id>
  --system-prompt-file <Pulldown's instructions>
  --tools ""
  --strict-mcp-config --mcp-config <Pulldown's edit tool>
  --allowedTools "mcp__pulldown__propose_edit"
  --setting-sources project
```

- **`--tools ""`** switches off the built-in tools, so Claude can’t open files or run commands. The only tool left for the job is Pulldown’s own.
- **`--setting-sources project`** in an empty folder is meant to keep personal Claude Code settings and hooks out of the app. This needs a test in milestone 3.
- **`--bare` is not an option.** It starts faster but ignores the subscription login. The documentation says it will become the default for `-p` later, so Pulldown must watch for that change.
- **Sign-in check:** `claude auth status` reports it as JSON. The app reads only whether someone is signed in and how.

**Models and effort levels**

| Model in the picker | Current version | Effort steps |
| --- | --- | --- |
| Haiku | 5.5 | Low, Medium, High, Extra high, Max |
| Sonnet | 5.6 | Low, Medium, High, Extra high, Max |
| Opus | 5.6 | Low, Medium, High, Extra high, Max |
| Fable | 5.2 | Low, Medium, High, Extra high, Max |

The app passes the short names, which always point to the current version. The list lives in one file, because models change often and older ones have fewer steps. Which models a person can use depends on their plan, so an unavailable one is greyed out after Claude Code refuses it.

**What leaves the Mac:** the message, the file name and the technical details, such as length, codecs and resolution. The video itself never does.

## ffmpeg

Pulldown ships its own ffmpeg and ffprobe, so it works straight after installation and behaves the same on every Mac.

- **Build:** an LGPL build without the GPL parts. That rules out x264, the usual software encoder for H.264.
- **Encoding:** H.264 and HEVC go through VideoToolbox, Apple’s hardware encoder. It is fast and easy on the battery, but files come out somewhat larger than x264’s at the same quality.
- **Own ffmpeg:** Settings, under Advanced, can point to another copy, such as one from Homebrew. If it includes x264, a “Best compression” quality level appears.
- **Licence duties:** publish the matching ffmpeg source and build settings, and name FFmpeg and its licence in the About window.
- **Progress:** ffmpeg reports its position in a machine-readable form. Pulldown turns that into the bar and the time remaining.
- **Cancel:** stops the process and deletes the temporary file.
- **Queue:** one encode at a time by default. Jobs that only copy streams may run alongside it.

## Brand

The name comes from 3:2 pulldown, the method that fits 24-frame film into television video by holding frames for three fields, then two. It also suggests a pull-down menu, which is what presets are.

- **Logo:** five horizontal bars form a down arrow. Three pale bars are the stem and two orange bars are the head.
- **Colours:** near-black `#17181C`, warm white `#F4F1EA` and orange `#FF6A3D`. On light backgrounds the orange darkens to `#F0531F`.
- **Accent:** orange is the app’s single accent, used only for what is focused, running or primary.
- **In the app:** the five bars double as the job symbol. They fill one after another as a job progresses, then hop once when it finishes.
- **Claude’s name:** the app may say in plain text that it runs Claude Code. It may not use Anthropic’s logos, or the names as part of its own branding.

## ZFight as the reference

Before writing any code, the coding agent finds the ZFight project on this Mac and studies its README, logo and project setup. The two apps should look like siblings.

1. **Search.** Look for a folder or repository named ZFight with Spotlight, then in the usual project folders. Confirm it is the right one: an Xcode project or Swift package that uses SwiftUI and Core ML.
2. **Ask.** If there is no match, or more than one, ask Sebastian for the folder or repository link. Never guess, and never continue with invented details about ZFight.
3. **Read only.** Change nothing in the ZFight folder.
4. **Report.** List what will be carried over in a short note, and show the README and logo drafts for approval before finishing them.

| Look at | Take over | Leave alone |
| --- | --- | --- |
| README | Order of sections, tone, length, use of screenshots | ZFight’s own text and claims |
| Logo and icon | Shape, line weight, corner style, level of detail, icon file setup | The ZFight symbol itself |
| Project setup | Folder layout, minimum macOS version, build and signing steps | Model code Pulldown doesn’t need |

The five-bar arrow stays the idea for Pulldown’s logo. Its style and colours may change to match ZFight.

## Milestones

Each milestone ends in an app you can use and test before the next one starts. Motion is part of every milestone, not a final polish step.

1. **Window and one conversion.** Drop a file, play it, convert it to MP4. Starts with the ZFight search and includes the three shared springs.
   - Test: drop an MKV, convert it, cancel halfway, convert again. No partial file is left behind.
2. **Presets, trim and queue.** All eight presets, the filmstrip and saved presets.
   - Test: every preset on a phone video, a screen recording and a file without sound.
3. **Chat core.** Claude Code connection, streaming text, edit plans and checks.
   - Test: 20 typical requests in German and English. Each gives a correct plan or a sensible question.
4. **Chat polish.** Model and effort picker, plan card, message motion, waiting messages and all error states.
   - Test: reverse every animation halfway, then repeat with Reduce Motion on.
5. **Release.** README and icon in ZFight’s style, About window with licences, signed and notarised .dmg, first-run screen.
   - Test: install on a Mac without ffmpeg or Claude Code. Presets work, and the chat explains what is missing.

## Decisions and open questions

The direction is set: Pulldown as the name, presets plus chat, ZFight’s SwiftUI and Core ML architecture, the person’s own Claude plan, and the `apple-design` skill as the standard. The points below are proposals that still need a yes.

| Proposal | Reason | Alternative |
| --- | --- | --- |
| Distribute as a .dmg | The chat has to start the person’s own Claude Code | App Store version with presets only |
| No Core ML model in version 1 | Converting and trimming don’t need one | Add scene detection from the start |
| Ask before every run | Shows what Claude understood | Run at once, with undo |
| Hardware encoding only | Keeps the app free of GPL parts | Ship x264 and release Pulldown under the GPL |

**Open questions**

- [ ] Is Pulldown for you and friends, or for public release? Anthropic requires its Commercial Terms for products that run Claude Code, and says developers may not route requests through users’ plan logins. It does allow people to sign in to an unmodified Claude Code themselves. Get this confirmed before a public release.
- [ ] Is the name free? A quick web search found no video app called Pulldown. Trademarks and domains are unchecked.
- [ ] Which licence should Pulldown have?
- [ ] How long does Claude Code take to start per message? If it is too slow, one process stays open for the whole chat.

## Sources

- [Run Claude Code programmatically](https://code.claude.com/docs/en/headless.md): print mode, streaming, bare mode
- [Claude Code CLI reference](https://code.claude.com/docs/en/cli-reference.md): flags and sign-in status
- [Claude Code model configuration](https://code.claude.com/docs/en/model-config): models and effort levels
- [Use the Claude Agent SDK with your plan](https://support.claude.com/en/articles/15036540-use-the-claude-agent-sdk-with-your-plan): how `claude -p` counts toward plan limits
- [Claude Code legal and compliance](https://code.claude.com/docs/en/legal-and-compliance): products that run Claude Code, logins, naming
- [FFmpeg licence and legal considerations](https://ffmpeg.org/legal.html): LGPL, GPL and distribution duties
- The `apple-design` skill by Sebastian: springs, motion patterns and checklist

* [SwiftUI spring animation](<https://developer.apple.com/documentation/swiftui/animation/spring(response:dampingfraction:blendduration:)>): springs that keep their velocity
