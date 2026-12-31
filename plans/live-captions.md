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
2. **Permission: "System Audio Recording Only"**, through a Core Audio process tap (`AudioHardwareCreateProcessTap` with a `CATapDescription`; `NSAudioCaptureUsageDescription` in Info.plist), not ScreenCaptureKit. Someone who only wants captions doesn't have to grant Screen Recording, which sounds like more than it is. Confirmed in M0: macOS asks for this permission alone, and the tap works without Screen Recording (see "M0 results").
3. **The spoken language is asked every time it starts.** Speech recognition can't detect the language: it must be told. The start panel offers the language list:
   - "Translate from" set to a language: that language is chosen already; the user confirms (or picks another).
   - "Translate from" on "Detect language": nothing is chosen; the user picks one.
   - Captions start only after the user confirms.
   - The same panel holds decision 1's sound choice, so starting is one panel and one confirm.
4. **Display: the last few lines.** "Translation only" or "Translation and original": **a Show setting of its own** (decided 2026-12-15), not plan 10's, so each feature keeps its own choice. Default "Translation only", like plan 10. Nothing is kept after it stops.
   - **The original (gray) shows only with "Translation and original"** (decided 2026-12-27), also for the sentence being spoken; the same rule as live translation. It replaces the 2026-12-25 decision to show the sentence being spoken in gray with "Translation only" too.
   - **A sentence is translated while it is spoken** (decided 2026-12-27), since "Translation only" would otherwise show nothing until it ends (28 s in M0's run-on sentence). As in plan 14 (`LiveTextFollower`): again at every 4 new words, the last 2 words held back, and once more when the sentence ends. About 3–4 requests a sentence, which matters only with Google.
5. **Engine and settings: shared with live translation.** Captions use the live translation engine (Apple by default). They never move to another engine by themselves: without Apple's languages the start asks what to do (plan 13, decisions 1 and 6). Their settings sit in the same Settings section as live translation, so the user sees they share the engine. Each has its own Show setting (decision 4).
6. **Start and stop:**
   - A menu item right under "Live translate screen area…": **"Live captions…"** with an ear icon (`ear`), and "Stop live captions" while it runs (name and icon decided 2026-12-27).
   - **Only one of the two runs at a time**: starting captions stops a running live translation of a screen area by itself, and the other way around (decided 2026-12-27; neither menu item is disabled). The running one stops **as soon as the other's menu item is clicked**, before the start panel or the drawing of the area (the user's choice, 2026-12-27: simpler than waiting for the other to really start). So after Cancel neither runs.
   - **While it runs, the menu bar icon has a badge with an ear** (SF Symbol `ear` exists on macOS 26/27; drawn in the same top-left notch as plan 10's Bars badge, chosen from snapshots).
   - The caption box has a stop button, like plan 10's area frame.
7. **No microphone.** Only what the Mac plays. In a call the other people's voices are played, so they get captions; the user's own voice doesn't.
8. **No download without asking** (decided 2026-12-17, after M0 downloaded the Vietnamese and Japanese models without asking). When the spoken language's model isn't on the Mac, the start panel says so ("a few hundred MB", see "Check before the start") and downloads it only when the user agrees; nothing starts or downloads on its own. TransPop never calls `AssetInstallationRequest.downloadAndInstall()` without that answer. TransPop never removes a downloaded language by itself either: the user does, in Settings (decision 9).
9. **Downloaded speech languages can be removed in Settings** (decided 2026-12-31): a list of them, each with a **Remove** button (see "Settings").

## Speech recognition (checked 2026-12-15, M4, macOS 27)

Two on-device recognizers come with the Speech framework's `SpeechAnalyzer`:

| Recognizer | Made for | Languages on this Mac |
|---|---|---|
| `SpeechTranscriber` | long, continuous speech (lectures, meetings, videos) | 45: English (9 regions), Chinese (Mandarin and Cantonese), Japanese, Korean, French, German, Spanish, Portuguese, Italian, Hindi and 13 other Indian languages. No Vietnamese, Russian, Thai, Indonesian, Arabic. |
| `DictationTranscriber` | dictation (the system's dictation model) | 54, Vietnamese included, plus Russian, Thai, Indonesian, Arabic, Turkish, Dutch, Polish and others. |

- Plan: `SpeechTranscriber` when it supports the spoken language, otherwise `DictationTranscriber`. The start panel lists the languages either supports.
- Only English was installed. Other languages need their model downloaded once (`AssetInventory`), **only after the user agrees** in the start panel (decision 8), which then shows progress. M0: Japanese 341 MB in 60 s, Vietnamese 517 MB in 73 s (English, installed: 379 MB). The download's `Progress` reports a fraction only, no bytes.
- Both give **volatile results** (the text so far, may still change) and **final results** (a finished stretch of speech). Volatile results feed the sentence being spoken (translated while it is spoken, shown in gray only with "Translation and original"); final results give the finished sentence.

## How it works

1. **Start panel** (decisions 1 and 3), then the caption box appears.
2. **Tap the sound.** A process tap on all processes except TransPop (or on the chosen app), in a private aggregate device **with no sub-device** (see "M0 results"); buffers are converted to the recognizer's format (`SpeechAnalyzer.bestAvailableAudioFormat`: 16 kHz mono 16-bit) and fed to the analyzer as they come.
3. **Recognize.** Volatile results replace the sentence being spoken; each final result becomes a finished sentence.
4. **Split long speech.** A final result only comes after a pause. M0 confirmed the problem: 28 s of speech without a pause gave one final result at the end. So the volatile text is translated while it grows (decision 4). Where a finished sentence is cut without a final result: plan 14's rules (sentence punctuation; without punctuation, a pause or a number of words), checked on speech in M1, with the values stated in the reply and the PR.
5. **Translate each sentence**, while it is spoken and once more when it ends, with the live engine, through the same path as plan 10 (`LiveTranslator`: the sensitive text check with hide-and-send, the cache, single words without dictionary data). Only the newest matters if translations fall behind; sentences are translated in order.
6. **Show** the last few lines in the box: older lines move up and fade out.
7. **Silence:** nothing to do; the box keeps the last lines for a while, then empties (time from M0).

## Check before the start

Plan 13's milestone 2, moved here 2026-12-26 when that plan was closed. Live translation of a screen area has its check already (`LiveReadiness`, `LiveEnginePromptView`; `DESIGN.md` → "12. Live translation"). The start panel does the same for captions, before anything is captured:

| Missing | Message (draft) | Actions |
|---|---|---|
| Speech model not downloaded | "Japanese speech recognition needs a download from Apple (a few hundred MB)." | **Download** (progress and a Cancel button in the panel, then the run starts) · Cancel |
| Spoken language not supported | "Speech recognition isn't available for Khmer on this Mac." | Choose another language · Cancel |
| Apple can't translate the pair here | As for live translation | **Get Languages…** (when Apple supports the pair) · **Use Google This Time** · Cancel |

- **The size is "a few hundred MB"**, with no number to keep up to date: the API gives none, before or during the download, only a fraction.
- **The download can be cancelled**, so a user who finds it too slow or too big can stop it. A cancelled download releases the language (`AssetInventory.release(reservedLocale:)`).
- **To try first, with the user's agreement** (it needs a real download): whether cancelling the task or `Progress.cancel()` really stops it, and what is left on the Mac.
- The checks cost under 0.1 s in all (plan 13, M0).

## Caption box

- A borderless, non-activating panel above full-screen videos (same level and Spaces behavior as plan 10's box).
- Placed at first near the bottom of the screen with the pointer, centered, about 60% of the screen's width.
- Moved by dragging inside it; width changed by dragging its left or right edge (plan 10's hover signs); height follows the lines.
- Solid dark background, like video subtitles; text size fixed (a setting later if needed).
- A stop button, and the spoken language as a small label, so a wrong choice is easy to see.

## Settings

The Live translation section becomes the home of both features, named **"Live translation and captions"** (decided 2026-12-27):
- Engine (shared).
- Show for screen areas, and Show for captions (separate settings): translation only, or translation and original.
- Dark background ("Darken the area" until plan 18): screen areas only, labeled so.

**Speech languages** (decision 9), at the end of the section:
- One row for each speech language TransPop holds (`AssetInventory.reservedLocales`), with a **Remove** button. The list is hidden while there is none.
- Remove lets go of the language (`AssetInventory.release(reservedLocale:)`), and macOS then removes the model. An app can't delete it itself, can't tell when the space is free, and gets no size from the API, so the text promises neither: "macOS removes the download when nothing else needs it." The next captions in that language ask to download it again if it is gone (decision 8).
- The language captions are running in can't be removed until they stop.
- **An app can hold 5 languages at most** (`AssetInventory.maximumReservedLocales`; 5 on this Mac). When a sixth is chosen, the start panel says so and offers the list to remove one first; TransPop doesn't choose one itself.
- Read when Settings opens and after a Remove or a download, not on a timer (the check takes a few milliseconds).
- Seen on this Mac: the Vietnamese and Japanese models released on 2026-12-17 were reported as not installed on 2026-12-31. How soon macOS removes one, and whether the space really comes back, wasn't measured.

## Performance and privacy

- M0: about 14 % of one core in all while listening, speaking or not (see "M0 results"); energy over a long run still to see.
- Memory after stopping: release the analyzer and the tap; check the footprint as plan 10 did (`--runs`).
- The sound is only in memory while it is recognized; nothing is written to disk. The recognized text goes to the engine like any text TransPop translates; with Apple, nothing leaves the Mac.
- README: say what is listened to and that the sound stays on the Mac.

## M0: measurements (no UI)

A debug-only self-test (`--selftest-live-captions <locale> [--app <bundle id> | --app-processes <prefix> | --pid <pid>] [--seconds N] [--recognizer speech|dictation] [--fast] [--frequent] [--no-translate] [--list-processes]`) that prints each volatile and final result with its time, each translation, the sound level once a second, and a summary.

- The process tap: which permission prompt appears, whether it works without Screen Recording, what happens when the user refuses, whether TransPop can tell (there may be no API to ask before trying), and that TransPop's own sound is left out.
- One app versus all sound.
- Latency: speech heard → final result → translation shown, with `SpeechTranscriber` and with `DictationTranscriber` (Vietnamese).
- Long speech without pauses: how long until a final result.
- Accuracy with background music, on a few real videos (chosen with the user; no full-screen video over the user's screen).
- Sound from copy-protected video in browsers: captured or silent.
- Model download size and time for a language not installed. (Done without asking the user; the two models were released afterwards, 2026-12-17. See decision 8.)
- CPU, energy and memory (see above).

The results decide the sentence splitting, the silence timeout and the recognizer choice, and are recorded here.

## M0 results (2026-12-16, MacBook M4, macOS 27, Debug build signed with "TransPop Signing", Bluetooth headphones as output)

Test source: spoken files made with `say` (English, Vietnamese, Japanese; with pauses, without pauses, under synthetic music), played by `afplay` and tapped with `--pid`, muted, so nothing was heard and nothing else the Mac played was captured. "Lag" is from the end of a stretch of speech to its final result.

**Tap**
- **Permission:** the first `AudioHardwareCreateProcessTap` showed macOS's "System Audio Recording" prompt (`kTCCServiceAudioCapture`) and waited until the user answered; afterwards it was granted (`authValue=2`). Screen Recording wasn't involved. Neither the hardened runtime nor an entitlement mattered (without the hardened runtime nothing changed).
- **`NSAudioCaptureUsageDescription` can't be set with an `INFOPLIST_KEY_` build setting** (Xcode leaves keys it doesn't know out): it lives in `Config/Info.plist`, merged into the generated Info.plist (`INFOPLIST_FILE`).
- **TransPop can't tap its own sound:** a tap on TransPop's own process (by bundle ID or by process) was created without an error, but its I/O block never ran. A tap on another process (`afplay`) worked at once. So the self-test's source is another process.
- **No sub-device in the aggregate device.** With the output device as main sub-device (a common pattern), the aggregate ran at that device's rate (44.1 kHz on the Bluetooth headphones) while the tap reported 48 kHz: the recognizer got the sound 8% fast, and the measured lag grew from 1.5 s to 8.9 s over 90 s. Without a sub-device it ran at the tap's 48 kHz (48,009 frames a second measured) and the lag stayed flat.
- The muted tap (`muteBehavior = .muted`) kept the tapped process silent on the speakers while the tap got its sound.

**Recognition**
- English, `SpeechTranscriber`, sentences with 1.5 s pauses: every word right. Lag without `fastResults`: about 4 s (results came in bursts every ~4 s; measured before the rate fix, so the numbers are rough). **With `fastResults`: 0.8–1.1 s, and volatile text updates about every second.** M1 uses `fastResults`.
- 100 s of speech with 0.8 s pauses (25 sentences): lag avg 0.84 s, max 1.10 s, flat over the run.
- **Long speech without pauses** (28 s, one run-on sentence): one final result at the end; the volatile text grew word by word the whole time (149 updates). Decides "Split long speech" above.
- **Synthetic music** under the speech (chords and a beat, three levels, the loudest about as loud as the voice): the same text at every level. Real music with vocals is harder; to check on real videos.
- **Japanese**, `SpeechTranscriber`: right, lag 0.6–2 s. One run heard 千年 ("a thousand years") as 100年 ("a hundred years"), the other run right.
- **Vietnamese**, `DictationTranscriber`: words right, but **no punctuation and no capitals** even with `.punctuation`; and **without `frequentFinalization` no final result came until the end of input** (16 s of speech with 1.5 s pauses as one result). With `frequentFinalization`: one final per sentence, lag about 0.1 s. M1 uses `frequentFinalization`; Vietnamese captions arrive as unpunctuated pieces, which matters for translation and display.

**Translation** (live engine, Apple): 0.3–0.4 s for a sentence after the first (first 1.0–1.6 s); 3.7–4.4 s for the 28 s run-on sentence. Speech ends → translation shown: about 1.4 s in English.

**Cost** (top, 20 s samples)
- Speaking: TransPop 4.6–5.3 % of one core, the system's recognizer process (`localspeechrecognition`, 14–19 MB) 5.3–5.7 %, `coreaudiod` 3.6–3.8 % (it also played the test file). About 14 % of one core in all.
- Silence: about the same (TransPop 4.1–4.4 %, recognizer 4.2–4.3 %): the recognizer gets every buffer whether or not anyone speaks. M1 to try: larger I/O buffers (now ~10 ms, 88 callbacks a second, each converted and queued) and not feeding the analyzer during silence (`AnalyzerInput` takes a start time, so gaps are allowed).
- TransPop's footprint: 15 MB before starting, 17–19 MB while listening.

**Splitting long speech and cutting the cost (2026-12-19, same Mac and setup; `--split-after`, `--io-frames`, `--detector`)**
- **Forcing a final result loses words.** `SpeechAnalyzer.finalize(through:)` while the 28 s run-on sentence was being spoken did split it into ~6 s pieces (final 0.15 s after each cut, translation 0.6–0.9 s), but words around every cut were lost or garbled: "and a job and a school for the kids" came out as "and, and the kids", and runs of dots appeared. Cutting 1 s or 2 s behind the newest audio instead of at it lost words too. So M1 doesn't force finals.
- **Volatile results have no word times.** A volatile result's text carries one time range for the whole text; only final results carry one per word. So a cut can't be placed between two words while the speech goes on.
- **The volatile text stayed settled.** In the same run without cuts, every word of every volatile result (146 of them) matched the final result word for word, in order: the recognizer added words at the end and didn't revise earlier ones. M1's plan for long speech: translate the parts of the volatile text that end at a comma or full stop once more words have come after them, and when the final result arrives, translate only what wasn't translated yet. Spoken test files are cleaner than real speech, so how often real speech revises earlier words is to check on real videos.
- **Larger I/O buffers.** Asking the aggregate device for 4,800 frames gave 4,096 (Core Audio's largest here, ~85 ms at 48 kHz; the default was 512, ~10 ms). TransPop's CPU went from ~5.4 % to ~1.5 % of one core and the recognizer's from ~4.6 % to ~2.2 % in silence, with the same words and lag (~1 s) on speech. M1 uses 4,096 frames: a fixed value, chosen as Core Audio's limit; it adds at most ~85 ms before a word reaches the recognizer, against a ~1 s lag.
- **`SpeechDetector`** (Apple's speech detection module, sensitivity medium, added to the analyzer): the recognizer's CPU in silence went from ~2.2 % to ~1.1 % (with the large buffers), and speech gave the same words and lag, also under the loudest synthetic music. Its own results stream reported nothing in these runs (to look into in M1; the transcriber still worked).
- **Together:** silence ~14 % → ~6 % of one core in all (TransPop 1.4 %, recognizer 1.1 %, `coreaudiod` 3.7 %, which also played the test file); speech ~15 % → ~9 %.

**Not checked yet (needs the user's own apps and accounts):**
- "All sound" (a global tap that leaves out TransPop by bundle ID) and one app with helper processes (a browser's sound comes from its helper process, `….helper`, not the main app): whether matching by bundle ID covers helpers.
- Sound from copy-protected video in browsers.
- Real videos (speech over real music, several speakers).
- Refusing the permission: what the tap does then, and whether TransPop can tell without trying (no public API found to ask first).
- Energy over a long run (Activity Monitor).

## Milestones

- **M0: measurements.** Done on the Mac 2026-12-16 with spoken test files (see "M0 results"); the checks with real apps listed there are left.
- **M1: live captions.** Start panel with the check before the start, tap, recognition, translation, caption box (move, width, stop button), menu items, one-at-a-time with plan 10, the ear badge (chosen from snapshots), tests.
- **M2: settings and docs.** Shared Settings section with the list of speech languages (decision 9), DESIGN.md section, README (feature, privacy, limitations), CLAUDE.md self-test line.

## Left out

- Microphone input (the user's own voice).
- Running captions and live translation of a screen area at the same time.
- Saving or exporting the captions or a transcript.
- Detecting the spoken language automatically.
- Speaker labels (who is talking).
