# Plan: live captions of what the Mac plays

Status is tracked in [README.md](README.md).

## Goal

- TransPop listens to the sound the Mac is playing (a video, a call, a livestream, a podcast), writes what is said as captions on the Mac, and translates each sentence as it ends.
- The captions show in a small floating box that can be moved and resized, like plan 10's translation box.
- It runs until the user stops it. Speech recognition runs on the Mac: the sound never leaves the Mac and is never saved. Only the recognized text goes to the translation engine, and with Apple as the engine nothing leaves the Mac at all.
- Apple frameworks only: the Speech framework (`SpeechAnalyzer`), Core Audio, the translation engines and the cache the app already has.

It complements plan 10: plan 10 reads subtitles that are on the screen, this one makes captions for sound that has none.

## Decisions (2026-12-15, with the user)

1. **Which sound: all of it, or one app.** Chosen when starting: "All sound" or one app that is playing sound (so a notification or music from another app doesn't mix in). TransPop's own sound is always left out (the speaker in the popup).
2. **Permission: "System Audio Recording Only"**, through a Core Audio process tap (`AudioHardwareCreateProcessTap` with a `CATapDescription`; `NSAudioCaptureUsageDescription` in Info.plist), not ScreenCaptureKit. Someone who only wants captions doesn't have to grant Screen Recording, which sounds like more than it is. To confirm in M0 (see "M0").
3. **The spoken language is asked every time it starts.** Speech recognition can't detect the language: it must be told. The start panel offers the language list:
   - "Translate from" set to a language: that language is chosen already; the user confirms (or picks another).
   - "Translate from" on "Detect language": nothing is chosen; the user picks one.
   - Captions start only after the user confirms.
   - The same panel holds decision 1's sound choice, so starting is one panel and one confirm.
4. **Display: the last few lines.** The sentence being spoken shows as it is recognized (it can still change), in gray; each sentence's translation appears when the sentence ends. "Translation only" or "Translation and original": **a Show setting of its own** (decided 2026-12-15), not plan 10's, so each feature keeps its own choice. Default "Translation only", like plan 10. Nothing is kept after it stops.
   - Open for M1: with "Translation only", whether the sentence being spoken still shows in gray until its translation arrives (feedback that something is heard) or nothing shows until then.
5. **Engine and settings: shared with live translation.** Captions use the live translation engine (Apple by default, giving way to the Translation engine without Apple's languages, as plan 10). Their settings sit in the same Settings section as live translation, so the user sees they share the engine. Each has its own Show setting (decision 4).
6. **Start and stop:**
   - A menu item right under "Live translate screen area…" (name to choose; "Live captions…" for now), and "Stop live captions" while it runs.
   - **Only one of the two runs at a time**: starting captions stops live translation of a screen area, and the other way around (or the other item is disabled while one runs; to choose in M1).
   - **While it runs, the menu bar icon has a badge with an ear** (SF Symbol `ear` exists on macOS 26/27; drawn in the same top-left notch as plan 10's Bars badge, chosen from snapshots).
   - The caption box has a stop button, like plan 10's area frame.
7. **No microphone.** Only what the Mac plays. In a call the other people's voices are played, so they get captions; the user's own voice doesn't.

## Speech recognition (checked 2026-12-15, M4, macOS 27)

Two on-device recognizers come with the Speech framework's `SpeechAnalyzer`:

| Recognizer | Made for | Languages on this Mac |
|---|---|---|
| `SpeechTranscriber` | long, continuous speech (lectures, meetings, videos) | 45: English (9 regions), Chinese (Mandarin and Cantonese), Japanese, Korean, French, German, Spanish, Portuguese, Italian, Hindi and 13 other Indian languages. No Vietnamese, Russian, Thai, Indonesian, Arabic. |
| `DictationTranscriber` | dictation (the system's dictation model) | 54, Vietnamese included, plus Russian, Thai, Indonesian, Arabic, Turkish, Dutch, Polish and others. |

- Plan: `SpeechTranscriber` when it supports the spoken language, otherwise `DictationTranscriber`. The start panel lists the languages either supports.
- Only English was installed. Other languages download their model once (`AssetInventory`); the start panel says so and shows progress. Size to measure in M0.
- Both give **volatile results** (the text so far, may still change) and **final results** (a finished stretch of speech). Volatile results fill the gray line; final results are translated.

## How it works

1. **Start panel** (decisions 1 and 3), then the caption box appears.
2. **Tap the sound.** A process tap on all processes except TransPop (or on the chosen app), in an aggregate device; buffers are converted to the recognizer's format (`SpeechAnalyzer.bestAvailableAudioFormat`) and fed to the analyzer as they come.
3. **Recognize.** Volatile results replace the gray line; each final result becomes a sentence.
4. **Split long speech.** A final result only comes after a pause. Someone speaking without pausing could leave the line growing for a long time; if that happens in M0, a sentence is cut at sentence punctuation in the volatile text, or after a few seconds (value from measurements, stated in the reply and the PR).
5. **Translate each sentence** with the live engine, through the same path as plan 10 (`LiveTranslator`: the sensitive text check with hide-and-send, the cache, single words without dictionary data). Only the newest matters if translations fall behind; sentences are translated in order.
6. **Show** the last few lines in the box: older lines move up and fade out.
7. **Silence:** nothing to do; the box keeps the last lines for a while, then empties (time from M0).

## Caption box

- A borderless, non-activating panel above full-screen videos (same level and Spaces behavior as plan 10's box).
- Placed at first near the bottom of the screen with the pointer, centered, about 60% of the screen's width.
- Moved by dragging inside it; width changed by dragging its left or right edge (plan 10's hover signs); height follows the lines.
- Solid dark background, like video subtitles; text size fixed (a setting later if needed).
- A stop button, and the spoken language as a small label, so a wrong choice is easy to see.

## Settings

The Live translation section becomes the home of both features (section name to choose: "Live translation and captions" or keep "Live translation" with captions inside):
- Engine (shared).
- Show for screen areas, and Show for captions (separate settings): translation only, or translation and original.
- Darken the area: screen areas only, labeled so.

## Performance and privacy

- To measure in M0: CPU, energy and memory while listening for 10 minutes to speech, to music, to silence; the neural engine does most of the work, but the numbers decide.
- Memory after stopping: release the analyzer and the tap; check the footprint as plan 10 did (`--runs`).
- The sound is only in memory while it is recognized; nothing is written to disk. The recognized text goes to the engine like any text TransPop translates; with Apple, nothing leaves the Mac.
- README: say what is listened to and that the sound stays on the Mac.

## M0: measurements (no UI)

A debug-only self-test (`--selftest-live-captions --language <code> [--app <bundle id>] [--seconds N]`) that prints each volatile and final result with its time, each translation, and a summary.

- The process tap: which permission prompt appears, whether it works without Screen Recording, what happens when the user refuses, whether TransPop can tell (there may be no API to ask before trying), and that TransPop's own sound is left out.
- One app versus all sound.
- Latency: speech heard → final result → translation shown, with `SpeechTranscriber` and with `DictationTranscriber` (Vietnamese).
- Long speech without pauses: how long until a final result.
- Accuracy with background music, on a few real videos (chosen with the user; no full-screen video over the user's screen).
- Sound from copy-protected video in browsers: captured or silent.
- Model download size and time for a language not installed.
- CPU, energy and memory (see above).

The results decide the sentence splitting, the silence timeout and the recognizer choice, and are recorded here.

## Milestones

- **M0: measurements.** See above.
- **M1: live captions.** Start panel, tap, recognition, translation, caption box (move, width, stop button), menu items, one-at-a-time with plan 10, the ear badge (chosen from snapshots), tests.
- **M2: settings and docs.** Shared Settings section, DESIGN.md section, README (feature, privacy, limitations), CLAUDE.md self-test line.

## Left out

- Microphone input (the user's own voice).
- Running captions and live translation of a screen area at the same time.
- Saving or exporting the captions or a transcript.
- Detecting the spoken language automatically.
- Speaker labels (who is talking).
