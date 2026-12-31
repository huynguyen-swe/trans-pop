# TransPop

macOS menu bar app: select text, press ⌥D, a popup shows the translation (dictionary view when Google has data for it). Swift 6, AppKit + SwiftUI, macOS 26+.

## DESIGN.md

`DESIGN.md` is the source of truth for how the app works and why: text grabbing order, clipboard rules, popup and settings behavior, engines and fallback, direction rules, Google endpoint details, measurements and known limitations.

- Read the relevant section before changing behavior.
- Decisions recorded there were made deliberately (often after measuring); don't reverse one without asking.
- Update it in the same change when behavior or a decision changes.

## plans/

Plans for upcoming features, one Markdown file each. `plans/README.md` lists every plan with its number, a one-line summary, its status and a short note (such as ideas the plan leaves for later): read only that file to know where things stand, and open a plan file only when working on that feature.

- Update the plan's status in `plans/README.md` before starting work on it and again after each milestone lands.
- Follow the plan's milestones. When a feature ships, move the decisions that still apply into `DESIGN.md` and mark the plan `done`.
- A new plan gets the next number and a row in `plans/README.md`.

## Landing page

The landing page lives on the `landing` branch: an orphan branch (no shared history with `main`) with only the static site and its own `CLAUDE.md`. Read that file (`git show landing:CLAUDE.md`) before touching the site.

- Never merge `landing` into `main` or `main` into `landing`; app work always starts from `main`.
- The app icon and the landing logo are the same drawing: change them together (`DESIGN.md` → "App icon").
- The site's screenshots and facts come from this branch (`docs/images/`, the README screenshot scripts, `README.md`): when they change, the landing page may need the same change.

## Commands

```bash
# Build / test
xcodebuild -project TransPop.xcodeproj -scheme TransPop -configuration Debug -derivedDataPath build/DerivedData build
xcodebuild -project TransPop.xcodeproj -scheme TransPop -derivedDataPath build/DerivedData test

# CI: .github/workflows/tests.yml runs the unit tests on every pull request (Xcode 27.2, ad hoc signing)

# Release package (signed with the project's "TransPop Signing" certificate)
scripts/make-dmg.sh

# App icon: render scripts/app-icon.svg into the asset catalog (see DESIGN.md → "App icon")
swift scripts/make-app-icon.swift

# Install for daily use: the same signature as releases, so permissions carry over
ditto build/DerivedData-dmg/Build/Products/Release/TransPop.app /Applications/TransPop.app
```

Debug-only checks without selecting text: `--selftest-service "<text>"`, `--selftest-popup <word> [--expanded] [--dark] --snapshot <png>`, `--selftest-settings [--tab general|translation|grammar|live|about] [--dark] --snapshot <png>`, `--selftest-popup-permission --snapshot <png>`, `--selftest-popup-state reading-slowly|screen-recording|live-download|live-unsupported|live-detect|live-vision|polish-off|polish-preparing|polish-unsupported|llm-not-set-up [--dark] --snapshot <png>`, `--selftest-ocr <image>`, `--selftest-area x,y,w,h`, `--selftest-live-area x,y,w,h [--seconds N] [--fps N] [--scale 1|2] [--reader documents|accurate|fast] [--from <code>] [--no-ocr] [--no-translate] [--overlay]` (live translation of that area with no UI: each change with its timings, then a summary; launch with `open` from a build signed with "TransPop Signing" so Screen Recording applies; plan 10), `--selftest-live-start x,y,w,h [--stop-after N [--runs R]]` (starts the real live translation on that area, as if drawn; stops it after N seconds, R runs in a row, printing the footprint after each, to check what stopping gives back; same launch note), `--selftest-live-box ordinary|start|rolling|full|original|error [--width N] [--frame] --snapshot <png>` (the live translation box, drawn without opening it; `--frame` with the area's frame), `--selftest-live-video <file> [--fps N] [--from <code>] [--phases N] [--translate] [--reads] [--follow [--width N] [--original]]` (replays a recording of subtitles offline through the reading, plan 10's tracker and the rolling text, with the rule for captions without punctuation and others near it; `--follow` instead prints what the box shows at the video's own speed, one run at a time, since runs share the Mac's translation service; recordings of other people's videos stay on the Mac, never committed; plan 14), `--selftest-live-captions <locale> [--pid <pid> | --app <bundle id> | --app-processes <prefix>] [--seconds N] [--recognizer speech|dictation] [--fast] [--frequent] [--no-translate] [--list-processes] [--download] [--io-frames N] [--detector low|medium|high] [--split-after S [--split-back S]]` (taps the sound the Mac plays, recognizes it on the Mac and translates each final result with the live engine, with timings; with `--pid` only that process, muted, such as `afplay <file>`; launch with `open` from a build signed with "TransPop Signing" so the System Audio Recording permission applies; stops when the language's model isn't on the Mac unless `--download`, passed only after the user agreed; plan 12), `--selftest-live-readiness [--spoken <locale>] [--all-pairs]` (what this Mac has for the live features with the saved settings: the language Vision reads, Apple's translation status, the speech models' status, with each check's time; plan 13), `--selftest-translation-prompt <from> <into>` (a window that asks macOS to get that pair's translation languages with its own prompt; run only with the user at the Mac), `--selftest-speech-assets [--release [codes]]` (the languages whose speech models TransPop holds; `--release` lets go of all or the listed ones, such as `vi_VN,ja_JP`, so macOS can remove them), `--selftest-sensitive "<text>"` (what the sensitive text check finds, the text Hide it and send would send, and the check's time), `--selftest-sensitive-file <path>` (paragraphs the check flags in a file, to measure false alarms), `--selftest-popup-sensitive translate|moved|no-apple|polish|only-secret|failed|hidden-result|rewrite-result [--replace] [--dark] --snapshot <png>`, `--selftest-sensitive-flow on-mac|hide|anyway "<text>"` (⌥D's path with the saved settings, then that choice; prints each popup state), `--selftest-grammar "<text>"` / `--selftest-polish "<text>"` (and `--selftest-grammar-samples` / `--selftest-polish-samples`), `--selftest-popup-grammar <case> [--replace] [--back] [--dark] --snapshot <png>`, `--selftest-popup-read-text [--long] [--dark] --snapshot <png>`, `--selftest-read-text-flow [--hover] [--snapshot-dir <folder>]` (runs the read text actions and Back, prints each popup state), `--selftest-popup-selection [--dark] [--snapshot-dir <folder>]` (selects text in the popup, runs ⌥D, ⌥E and Back on it with the saved settings, prints each popup state; clicking elsewhere meanwhile closes the popup), `--selftest-menu [--every-item] [--dark] --snapshot <png>` (the menu bar menu, opened for a moment; `--every-item` also shows the ones that are usually hidden), `--selftest-action-menu [--no-selection | --languages] [--dark] --snapshot <png>`, `--selftest-settings-front` (opens Settings while another app is active and prints which app's window is in front), `--selftest-settings [--granted] [--apple-intelligence off|preparing|unsupported] [--update-state available|downloading|install-failed|translocated|latest|check-failed] --snapshot <png>`, `--selftest-selection-peek <seconds>` (what the menu bar menu finds in the frontmost app, once a second; launch with `open` from a build signed with "TransPop Signing", or Accessibility counts against the terminal), `--selftest-google-endpoint translate-pa|gtx "<text>"` (one Google endpoint directly, no fallback, into Vietnamese; to compare them or check a new key), `--selftest-update-check`, `--selftest-menubar-icon [--update-badge] [--live] --snapshot <png>` (the menu bar icon on a light and a dark menu bar), `--selftest-important-badge` (pretends an important update is known, with throwaway settings, to see the badge in the real menu bar), `--selftest-update-install <TransPop.dmg> --into <folder>` and `--selftest-update-now --into <folder>` (install into `<folder>/TransPop.app`, a signed release copy).

## Rules

- No third-party dependencies (no packages, no copied code). Apple frameworks only.
- Don't name other apps, projects or libraries in docs as references.
- Everything written to files (code, comments, docs, commits) is in English; the app UI is English too.
- Release builds print and log nothing: use `AppLog` / `RequestTrace`, never `print` or `Logger` directly.
- Never set accessibility switches on other apps (`AXEnhancedUserInterface`, `AXManualAccessibility`); they cost the target app CPU/RAM.
- Keep the Google session at TLS 1.2 (TLS 1.3 from an app bundle gets HTTP 429).
- The Google engine (`TransPop/Translate/Google/`) is one module: `translate-pa` first, gtx as its fallback; the rest of the app calls only `GoogleEngine` (DESIGN.md → "Google `translate-pa` endpoint").
- Keys written into the code live only in `TransPop/App/BundledKeys.swift`, each with notes on its source, use, failure and update. When Google rejects the Translate extension's key, take the new one from the extension's `getApiKey()` as described there.
- Published builds come only from `scripts/make-dmg.sh`, signed with the project's self-signed "TransPop Signing" certificate (pinned by hash in the script; see DESIGN.md → "Release signing"). Never an Apple-issued identity: no Apple ID or team ID in a published build. Never commit the certificate or its `.p12`.
- Before publishing a GitHub release, always ask the user whether it is an important update (one users must not miss, such as a new bundled Google key). If it is, add `<!-- transpop-important-below: <this version> -->` to its release notes. Either way, copy the highest such line from earlier releases into the notes, so versions that missed an important release still get the badge (DESIGN.md → "10. Updates" → "Important updates").
- Signing for local builds comes from the git-ignored `Config/Signing.local.xcconfig`; never commit a team ID.
- Add or update unit tests with behavior changes.
- Colors in the popup: views on its material inherit a vibrant appearance. AppKit views that draw system colors take the popup's plain appearance, and SwiftUI gray text uses `PopupGray` (DESIGN.md → "Panel implementation" → "Colors on the material"). Snapshots don't show color mistakes: check new popup content live, in light and dark mode.
- What counts as sensitive text lives only in `TransPop/Privacy/SensitiveTextDetector.swift`: the token table (`tokenFormats`), the connection string schemes, the header and value rules, the card and IBAN checks. When a service adds or changes a token format, update its row there and its sample in `SensitiveTextDetectorTests.tokenSamples`. Before widening a rule, measure false alarms with `--selftest-sensitive-file` (DESIGN.md → "11. Sensitive text").
- TransPop never downloads language models or packs by itself (speech models through `AssetInventory`, translation packs, any system asset): when a language isn't on the Mac, it asks the user first, saying what will be downloaded and its size when known, and downloads only after they agree (decided 2026-12-17). The same holds for self-tests and measurements: ask the user before a run that would download one (`--selftest-live-captions` stops unless `--download` is passed).
- Always consider performance: main-thread work, calls into other apps, work done on every menu open or keystroke, memory kept around. Measure when in doubt and say what it costs.
- No hard-coded values or tricks in place of a real fix: no magic sizes or delays tuned until it looks right, no workarounds for a cause that isn't understood, no special cases for one app or one input. If one is unavoidable, tell the user what it is, why, and its cost or risk, in the reply (and in the PR description), so they are aware.
