# Check the Mac's languages before a live feature starts (plan 13)

Status is tracked in [README.md](README.md). Written 2026-12-19 from the user's request, decisions taken 2026-12-21, closed 2026-12-26.

- **Shipped in 1.1:** the check for live translation of a screen area (M1). How it works now is in `DESIGN.md` → "12. Live translation" → "Engine check before drawing".
- **Moved to plan 12** ([live-captions.md](live-captions.md) → "Check before the start"): the check for captions (M2), and trying to cancel a speech model download.
- **Moved to plan 15** ([google-limit-pause.md](google-limit-pause.md)): the pause while Google limits TransPop.
- **Never checked:** macOS's own download prompt for translation languages (needs a pair that isn't downloaded, for example with On-Device Mode on; "Get Languages…" opens System Settings instead, which works without it), and both features with Apple Intelligence off.

## Goal

Live translation of a screen area (plan 10) and live captions (plan 12) run on the Mac's own models. Before either starts, TransPop checks that this Mac has what the run needs for the chosen languages. When something is missing, it says what, and either guides the user to get it or downloads it after the user agrees. A run never starts half-ready, and never moves the text to Google without saying so.

None of this is Apple Intelligence. These features use three separate parts of macOS, and none of them needs Apple Intelligence turned on (still to confirm with it off, see M0):

| Part | Used by | Where the language comes from | Can it be missing? |
|---|---|---|---|
| Reading text (Vision) | Live translation of a screen area | Ships with macOS; nothing to download | Some languages can't be read at all: Greek, Hebrew, Hungarian, Khmer, Lao, Filipino (DESIGN.md → "6. Translate a screen area") |
| Speech recognition (`SpeechTranscriber`, `DictationTranscriber`) | Live captions | A model per language, downloaded by `AssetInventory` (en 379 MB, ja 341 MB, vi 517 MB measured in plan 12's M0) | Not downloaded yet, not supported on this Mac (`SpeechTranscriber.isAvailable`), or a language neither recognizer has |
| Translation (Apple's Translation framework) | Both, when the live engine is Apple | A language pack per pair, managed by macOS (System Settings → General → Language & Region → Translation Languages) | Not downloaded (`LanguageAvailability` `.supported`) or a pair Apple doesn't translate (`.unsupported`) |

## What happens today

- **Reading:** already checked when live translation starts (`TextRecognizer.recognitionLanguages` throws, and the popup says the language can't be read, before the area is drawn), as ⌥⇧D does. Decision 4 adds only an Open Settings action. (Corrected 2026-12-21: the first draft said it wasn't checked.)
- **Translation:** Settings already greys out "Apple · needs download" and says "Apple can't translate ‹from› → ‹into› on this Mac yet, so the Translation engine is used." But when a run starts, `AppSettings.livePreferences(appleInstalled:)` quietly uses the Translation engine instead, which is Google by default. So someone who chose Apple, then changed "Translate into" without opening Settings, sends every subtitle line to Google without being told. Plan 12's decision 5 copied this behavior for captions.
- **Speech models:** plan 12's decision 8 already says the start panel asks before downloading. Not built yet.

## Proposal

### One check, before the run

A small `LiveReadiness` check, run when the user starts either feature and before anything is captured. Given the feature, the languages ("Translate from", "Translate into", and for captions the spoken language from the start panel) and the live engine, it answers ready, or a list of what is missing, each with what can be done. It costs a few status calls (`LanguageAvailability` ~10–25 ms each, `AssetInventory.status` similar; to measure), so it runs only at start, never while a run is going.

### What the user sees when something is missing

A panel before the run starts (for captions, the start panel of plan 12, which already asks for the language). One line per missing part, with its action:

| Missing | Message (draft) | Actions |
|---|---|---|
| Vision can't read "Translate from" | "TransPop can't read Greek from the screen." | Choose another language · Cancel |
| Speech model not downloaded | "Japanese speech recognition needs a download from Apple (a few hundred MB)." | **Download** (progress and a Cancel button in the panel, then the run starts) · Cancel |
| Spoken language not supported | "Speech recognition isn't available for Khmer on this Mac." | Choose another language · Cancel |
| Apple translation pack not downloaded | "Apple needs the Japanese → Vietnamese languages to translate on this Mac." | **Download…** (macOS's own download prompt, if M0 shows it works from TransPop) or **Open System Settings** · **Use Google this time** · Cancel |
| Apple doesn't translate the pair | "Apple can't translate Khmer → Vietnamese." | **Use Google this time** · Cancel |

- Nothing downloads without the user clicking Download (CLAUDE.md rule, plan 12 decision 8).
- "Use Google this time" says plainly that each new line goes to Google. It isn't remembered: the next run checks again.
- With "Detect language" as "Translate from", Apple needs a concrete source, so the check asks whether any installed pair translates into "Translate into" (`installedSources(into:)` already does this). If none does, it shows the translation line above. Lines in a language without a pack still fail one by one inside the box, as now.

### Downloads

- **Speech models:** `AssetInventory.assetInstallationRequest(supporting:)` → `downloadAndInstall()`, only after Download is clicked; its `Progress` drives a progress bar, with a Cancel button. The API gives no size, before or during the download (decision 3), so the panel says "a few hundred MB". Models TransPop no longer needs are released (`AssetInventory.release(reservedLocale:)`).
- **Apple translation packs:** TransPop can't download them silently, and that's good. The only download API is `TranslationSession.prepareTranslation()` on a session from SwiftUI's `.translationTask`, which shows macOS's own prompt where the user agrees (and sees the languages). DESIGN.md decided earlier not to use it (the prompt needs a SwiftUI-presented session). M0 checks whether it works from TransPop's panel. If it doesn't, the action is "Open System Settings", with the exact place named, and the panel checks again when TransPop becomes active.

### Settings

The Live translation section shows the state for the current languages, as it does for Apple today, plus one line for captions' speech model when known. Settings never downloads on its own either.

## When the engine fails during a run (added 2026-12-21; decisions 6–8 settle part of it, the pause moved to plan 15)

What happens today, in live translation (captions will share it):
- The Google engine retries on gtx when `translate-pa` refuses or fails at Google's end (not when offline or timed out). When both fail, the box shows the error in gray instead of the translation ("Google is limiting requests. Try again in a few minutes.").
- The run goes on: every new subtitle line asks Google again, at once. While Google is limiting TransPop, that keeps sending requests (which may make the limit last longer) and the box shows the error at every line. The message says "try again in a few minutes" while TransPop is in fact retrying all the time.
- A live engine chosen explicitly (Google or Apple) has no fallback; "Same as Translation engine" follows the fallback switch.

Proposal:
1. **Google rate limit (429): pause.** Stop sending for a while, then try again with the newest line; the box shows one steady gray line ("Google is limiting requests. Trying again in 40 s."). The pause length is a fixed value to choose from measurements and to disclose.
2. **Offline: pause** the same way, and try again when the network is back.
3. ~~**Offer Apple**: a small "Use Apple" button in the box.~~ Dropped (decision 8): no buttons in the box during a run.

**The fallback switch ("Use the other translation engine when one fails", on by default, two-way; DESIGN.md → "Fallback").** Google → Apple never downloads anything: `AppleTranslator` checks that the pair is installed and uses `TranslationSession(installedSource:target:)`, which only works with installed languages; otherwise the Google error is shown. Apple → Google is the risk: someone who chose Apple so text stays on the Mac gets it sent to Google, unannounced, whenever Apple fails (pair not installed, "Detect language" finding a source without a pack, an Apple error). Text the sensitive text check flags never falls back, but ordinary text does. **Decided 2026-12-21: the switch stays two-way, as now.** Secrets stay protected as before: text the sensitive text check flags never falls back from Apple to Google (DESIGN.md → "11. Sensitive text" → "When it asks"); it shows Apple's error instead, which is stricter than "Hide it and send". Ordinary text can still go to Google when Apple fails and the switch is on. The popup stays quiet about it, as now (DESIGN.md → "Fallback use is not announced"; confirmed 2026-12-21).

## Decisions (2026-12-21, with the user)

1. **No silent switch to the Translation engine.** When Apple was chosen but its languages are missing at start, the panel asks (table above). Reverses plan 10's decision recorded in DESIGN.md ("12. Live translation" → Translation) and plan 12's decision 5.
2. **Translation packs: macOS's own prompt, else System Settings.** M0 checks whether `.translationTask` + `prepareTranslation()` shows macOS's prompt from TransPop's panel; if it doesn't, "Get Languages…" opens System Settings → Translation Languages and the panel checks again when TransPop is back in front.
3. **Speech model size: "a few hundred MB"**, no number to keep up to date. The download must be cancellable: the panel shows progress with a Cancel button, so a user who finds it too slow or too big can stop it. The API reports progress only as a fraction (`Progress` with 1 unit in M0's downloads, no bytes), so the size isn't known even while downloading. Whether cancelling really stops the download (cancelling the task, `Progress.cancel()`) needs a real download: M0, only with the user's agreement. A cancelled download releases the language (`AssetInventory.release(reservedLocale:)`).
4. **Vision: checked at start.** When "Translate from" is a language Vision can't read, live translation says so before an area is drawn, with Open Settings (mockup board 4a), as ⌥⇧D does in its popup. "Detect language" needs no check.
5. **Order:** build this before plan 12's M1, and before the release that ships live translation (v1.1), so the silent switch never reaches users.
6. **Live features never fall back to the other engine** (2026-12-21). The fallback switch ("Use the other translation engine when one fails") is for one-off translations only: ⌥D, ⌥⇧D, Translate to…, the menu bar items. Live translation and captions never switch engines on their own, also with "Same as Translation engine", which means the same engine choice (Apple or Google), not its fallback. Today "Same as Translation engine" follows the switch, so an Apple failure sends that line to Google; this goes. The switch's subtitle in Settings says so. Cost: when Google limits TransPop during a video, the captions don't move to Apple by themselves (the in-run proposal above, a "Use Apple" button, is still to discuss).
7. **"Detect language" during a run: name the languages, no buttons** (2026-12-21). At start the check can only ask whether some installed pair translates into "Translate into"; each line's language is detected on the Mac while running. When a line's language has no Apple pack (on this Mac in practice a language Apple doesn't translate), the box says in gray "Apple can't translate Greek → Vietnamese on this Mac." instead of today's "Apple can't translate this language pair yet.", and nothing else: no buttons in the box while the user is watching (bad UX mid-run). The run goes on; other lines still translate with Apple. Nothing is sent and nothing downloads. ⌥D's popup gets the same named message.
8. **No buttons in the box during a run** (2026-12-21). The "Use Apple" proposal is dropped. When Google limits TransPop, the box says so in gray; the user changes the engine in Settings if they want. The pause (proposals 1 and 2 above) is still to build later, once its length can be chosen.
9. **The check at start shows TransPop's popup** at the pointer (2026-12-21), as for the Screen Recording permission and ⌥⇧D's messages, not a macOS alert (which would take the focus from the video's app and look unlike TransPop): the message, then Cancel · Use Google This Time · Get Languages… (the last only when Apple supports the pair but its languages aren't downloaded).

## M0 results (2026-12-21, MacBook M4, macOS 27; `--selftest-live-readiness`)

- **The checks are cheap:** Vision's language list 0–2 ms, Apple's status for one pair (or for "Detect language", any pair into "Translate into") 11–12 ms, `AssetInventory.status` for a speech model 1–68 ms (the first call in a process is the slow one). Running them all when a live feature starts costs under 0.1 s.
- **Apple translation on this Mac:** of 650 pairs among 26 languages, 648 were `installed` and 2 `unsupported`; none was `supported` (needs download). Into Vietnamese, Czech, Filipino, Greek, Hungarian, Khmer, Lao and Romanian are `unsupported`, all others `installed`. So on macOS 27 the case to handle in practice is a pair Apple doesn't translate at all ("Use Google this time" or Cancel); "needs download" appears with System Settings' On-Device Mode on (DESIGN.md → "Availability of Apple") and perhaps on macOS 26.
- **macOS's download prompt (decision 2) couldn't be tried:** with no pair needing a download, `prepareTranslation()` has nothing to ask for. `--selftest-translation-prompt <from> <into>` is ready; trying it needs a pair that needs a download, for example with On-Device Mode turned on by the user.
- **Speech:** `SpeechTranscriber.isAvailable` is true. English is installed for both recognizers; Japanese is `supported` (needs download) for both; Vietnamese only for `DictationTranscriber` (`supported`).
- Still to do with the user: the download prompt (above), cancelling a speech model download halfway (needs a real download), and both features with Apple Intelligence off.

## Milestones

- **M0: checks (no UI).** A debug self-test (`--selftest-live-readiness`) prints, for the current settings and a given spoken language, each part's state and how long each check takes. Then:
  - whether `.translationTask` + `prepareTranslation()` shows macOS's download prompt from a menu bar app's panel;
  - whether a speech model download can be cancelled halfway (cancelling the task, `Progress.cancel()`) and what is left on the Mac afterwards; this needs a real download, so only with the user's agreement;
  - that captions and Apple translation work with Apple Intelligence turned off (with the user's agreement, since it changes a system setting).
- **M1: live translation of a screen area.** The check and panel before the run, no silent switch, Vision language check, Settings line, tests, DESIGN.md. **Built 2026-12-21, shipped in 1.1:** `LiveReadiness` + `LiveEnginePromptView` in TransPop's popup (decision 9); live translation never falls back (decision 6); Apple's error names the pair (decision 7); Vision's message gets Open Settings (decision 4). "Get Languages…" opens System Settings and downloads nothing itself (macOS's prompt untested, M0; the name was discussed against "Open Translation Languages…" and kept, 2026-12-21); the popup closes and the next start checks again, since an answer other than installed is re-checked. Not yet checked live on screen (light and dark), nor with a pair that needs a download.
- **M2: live captions.** (Moved to plan 12, 2026-12-26.) The same check inside plan 12's start panel, with the speech model download and release.

## Left out

- Downloading anything without the user clicking Download.
- Checking again during a run (packs rarely change while a video plays).
- Grammar and Polish: they already check Apple Intelligence themselves (DESIGN.md → "8. Fix grammar and polish").
