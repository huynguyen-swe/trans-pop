# Translate Popup – macOS

Select text in any app → press a hotkey → a popup shows the Vietnamese translation next to the cursor.

## UI language

All UI text is English (popup buttons, dictionary headings, states and errors, Settings, menu). Part-of-speech labels come from Google in the target language (`hl` = `tl`, e.g. "danh từ" when translating into Vietnamese), as Google Translate shows them; definitions and examples stay in the source language. Translations are in the chosen target language.

## Logging policy

Release builds print and log nothing. All diagnostics go through `AppLog` / `RequestTrace`, whose functions are empty outside `DEBUG` and never build their messages; debug-only self-tests and diagnostics are inside `#if DEBUG`. Selected text and translations are only ever printed by debug builds.

## Dependency policy

**No third-party dependencies.** No Swift packages, CocoaPods, Carthage, vendored libraries or code copied from other projects. Use Apple frameworks only (AppKit, SwiftUI, ApplicationServices, CoreGraphics, Carbon HIToolbox for hotkeys, NaturalLanguage, Translation, AVFoundation, ServiceManagement). If something seems to need a library, write the small piece in-house or ask first.

## Architecture

Swift menu bar app (`LSUIElement = YES`, no main window). Three parts: **trigger → grab selected text → translate & show popup**.

These triggers feed the same pipeline:

```
⌥D hotkey ──► grab text (AX → menu Copy → ⌘C) ───────────┐
⌥⇧D hotkey ─► drag an area → capture → read text (Vision) ─┼──► preprocess ──► translate ──► popup
Services menu ──► text delivered by macOS (not built) ─────┘

⌥E hotkey ──► grab text ──► action menu ──► translate / Translate to… / Fix grammar / Polish ──► popup (Copy · Replace)
                                       └──► Translate screen area (as ⌥⇧D)
                                       └──► Select text in screen area ──► read text + Copy / translate / Translate to… / Fix grammar / Polish ──► popup (Copy · Back)
```

Before any of these sends text to Google or a custom LLM, the sensitive text check runs on the Mac; flagged text waits for the user's choice (see "11. Sensitive text").

Clipboard snapshot/restore is only used by the hotkey path, and only when Accessibility cannot read the selection.

### 1. Trigger

- Global hotkey, implemented in-house (see "Hotkey and shortcut recorder" below).
- Two hotkeys: **`⌥D`** translates the selection, **`⌥⇧D`** translates a screen area (see "6. Translate a screen area"). Each is configurable; the same shortcut can't be used for both.
- Default: **`⌥D`**. Option-only shortcuts register and fire on macOS 27 (tested 2026-11-29 with `RegisterEventHotKey`: `⌥D` and `⌃⌥D` both returned status 0 and fired on real key presses). Early macOS 15 releases blocked Option-only / Option+Shift-only hotkeys as an anti-keylogging measure, so registration failures must still be handled (see rules below).
- No auto-translate on mouse-up (too many false triggers when dragging files, selecting cells, etc.).
- If the hotkey fires again while a translation is in flight, cancel the previous task.

#### Hotkey and shortcut recorder (in-house, ~200 lines)

| File | Responsibility |
|---|---|
| `HotKeyCenter.swift` | Carbon `RegisterEventHotKey` / `UnregisterEventHotKey` + `InstallEventHandler` for `kEventHotKeyPressed`; converts `NSEvent.ModifierFlags` to Carbon modifier masks; calls back on the main actor |
| `Shortcut.swift` | `struct Shortcut: Codable, Equatable { keyCode: UInt32; modifiers: NSEvent.ModifierFlags }`, persisted in `UserDefaults`; display string (`⌃⌥⇧⌘` + key name via `UCKeyTranslate` for the current keyboard layout, fixed names for special keys) |
| `ShortcutRecorder.swift` | SwiftUI control for Settings: click to record; a local `NSEvent` monitor for `.keyDown` captures key + modifiers; `Esc` cancels, `Delete` clears; clear button (×) |

Rules:

- A valid shortcut has at least one of `⌃`, `⌥`, `⌘`; reject no-modifier and Shift-only combinations with an inline message.
- Not verified on macOS 26 (the deployment target): if registering a default (`⌥D`, `⌥⇧D`) fails at launch, fall back to the same key with `⌃` added (`⌃⌥D`, `⌃⌥⇧D`) and remember the reason.
- Unregister all hotkeys while recording, so pressing it records instead of translating.
- If registration fails (e.g. `eventHotKeyExistsErr`), keep the previous shortcut and show "This shortcut is used by another app" under the recorder.

#### Second entry point: macOS Services (no clipboard, no Accessibility)

Register the app as a system Service so the user can run **right-click → Services → Translate with TransPop** (or a shortcut assigned in System Settings → Keyboard → Keyboard Shortcuts → Services). macOS hands the selected text to the app on a private pasteboard: the general clipboard is never touched and no Accessibility permission is needed.

Info.plist:

```xml
<key>NSServices</key>
<array>
  <dict>
    <key>NSMessage</key>        <string>translateText</string>
    <key>NSPortName</key>       <string>TransPop</string>
    <key>NSSendTypes</key>      <array><string>public.utf8-plain-text</string></array>
    <key>NSMenuItem</key>       <dict><key>default</key><string>Translate with TransPop</string></dict>
    <key>NSRequiredContext</key><dict/>
  </dict>
</array>
```

Provider:

```swift
final class ServiceProvider: NSObject {
    @objc func translateText(_ pboard: NSPasteboard,
                             userData: String?,
                             error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let text = pboard.string(forType: .string), !text.isEmpty else { return }
        TranslationFlow.shared.run(text: text)   // same pipeline as the hotkey, minus text grabbing
    }
}

// applicationDidFinishLaunching
NSApp.servicesProvider = ServiceProvider()
NSUpdateDynamicServices()
```

Notes:

- No `NSReturnTypes`: the service only reads, it does not replace the selection.
- `NSRequiredContext` (even empty) makes the item appear in the context menu without the user first enabling it in Settings.
- During development, refresh the Services cache with `/System/Library/CoreServices/pbs -update` and keep the built app in `/Applications` (or launch it once) so it is registered.
- A default `NSKeyEquivalent` is possible but easily conflicts; let the user assign the shortcut in System Settings instead.
- No hotkey event → position the popup at `NSEvent.mouseLocation` as usual.
- Not supported by every app: Cocoa/AppKit apps, Safari and Chrome work; Electron apps (VS Code, Slack, …) and some cross-platform apps generally do not show Services. The hotkey path below covers those.

The two entry points share everything after step 2: the hotkey grabs text itself, while the Service already receives it.

### 2. Grab the selected text

Strategy chain. Stop at the first strategy that returns non-empty text.

```
1. Accessibility (AX)          – no clipboard side effects
2. Browser AppleScript (opt.)  – Safari / Chromium only
3. Menu bar "Edit → Copy"      – via AX press, clipboard snapshot/restore
4. Simulated ⌘C                – only if the app has no Copy menu item
```

#### 2.1 Accessibility (first)

- `AXUIElementCreateSystemWide()` → `kAXFocusedUIElementAttribute` → `kAXSelectedTextAttribute`.
- Fallback on the same element: `AXSelectedTextMarkerRange` → `AXStringForTextMarkerRange` (WebKit views: Safari, Mail, etc.).
- Read-only: never set `AXManualAccessibility` or `AXEnhancedUserInterface` on other apps. Those switches make Electron apps and Chromium browsers build and keep updating a full accessibility tree for as long as they run (extra CPU and memory), which is not worth it for an occasionally used tool. Such apps fall back to the Copy menu item, and the popup anchors to the pointer.
- Known apps where AX returns empty / `attributeUnsupported` / `failure` even with a selection: VS Code, JetBrains IDEs, Xcode, Word, PowerPoint, Pages, Keynote, Numbers, Freeform, Firefox, Sublime Text, Zotero, PDF Expert, Foxit, Books, iTerm2, Warp, ChatGPT desktop. Because this app only runs on an explicit hotkey, always continue to the next strategy when AX gives nothing.

#### 2.2 Browser AppleScript (optional)

For Safari and Chromium browsers, run JavaScript in the front tab:

- Chromium: `tell application id "<bundleID>" to tell active tab of front window to execute javascript "window.getSelection().toString();"`
- Safari: `tell application "Safari" to do JavaScript "window.getSelection().toString();" in front document`

Requirements: the user enables "Allow JavaScript from Apple Events" in the browser's Develop/Developer menu; the app declares `NSAppleEventsUsageDescription` (and the `com.apple.security.automation.apple-events` entitlement if using hardened runtime). Use a short timeout (~0.2 s). Low priority: AX already works in most browser pages.

#### 2.3 Menu bar "Edit → Copy" (preferred forced copy)

Press the app's own Copy menu item through AX instead of synthesizing keys. This avoids the **held-modifier problem**: when the user's hotkey is still held, a synthesized `⌘C` arrives as e.g. `⌃⌥⌘C`, which some apps bind to other actions (Finder: copy path; Pages: copy style).

- Get the frontmost app's `kAXMenuBarAttribute`.
- Search for the Copy item starting at menu bar index 3 (usually Edit), then neighbors alternately left/right, then the whole menu bar.
- Match by `AXIdentifier == "copy:"` (the action selector, locale-independent), else by a plain ⌘C shortcut (`AXMenuItemCmdChar == "C"`, `AXMenuItemCmdModifiers == 0`). Only the direct items of each top-level menu are checked, not nested submenus.
- If the item exists but is **disabled** → nothing is selected → stop and show "No text selected". Do not fall through to `⌘C`.
- If no Copy item exists at all → go to 2.4.
- Trigger with `AXUIElementPerformAction(item, kAXPressAction)`, wrapped in the clipboard procedure below.

#### 2.4 Simulated ⌘C (last resort)

- `CGEvent` keyDown/keyUp for `C` with `flags = .maskCommand` set explicitly (do not inherit the physical modifiers).
- Optionally mute the alert volume around the keystroke so an empty selection does not beep (e.g. `set volume alert volume 0` via `NSAppleScript`, then restore the previous value).

#### Clipboard snapshot / restore (used by 2.3 and 2.4)

1. **Back up every item with every type** (`pasteboardItems` → copy `data(forType:)` for each `type`), not just the string. Images, RTF and file URLs must survive.
2. Record `changeCount` **immediately before** the copy action (minimizes the window where a third-party write is mistaken for our result).
3. **Poll** `changeCount` every ~5 ms, timeout 200 ms (400 ms for Safari, which is slower). Accept when it changed and `string` is non-empty.
4. If it never changed → nothing was selected. Do **not** translate the old clipboard content.
5. **Restore only when safe:**
   - restore if our copy is still the latest write (`changeCount` unchanged since we read it), or
   - restore if the clipboard became effectively empty (app copied an empty selection and wiped it);
   - otherwise another app wrote something meaningful meanwhile (e.g. a screenshot tool) → leave it alone.
6. When restoring, add the `org.nspasteboard.TransientType` marker so clipboard managers do not record it.
7. Images: when an item has both PNG and TIFF (screenshots, copied images), back up only the PNG and restore TIFF through a data provider that converts on demand. The TIFF is uncompressed (≈56 MB for a 5K screenshot); copying it made one grab peak at ≈230 MB, PNG-only stays at ≈4 MB (measured 2026-11-30).

#### Permissions & edge cases

- Accessibility: `AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt: true])` on first use; show a clear message linking to System Settings → Privacy & Security → Accessibility if denied.
- `IsSecureEventInputEnabled()` (password fields, Terminal "Secure Keyboard Entry"): synthesized events are blocked → show an explicit error.
- Skip grabbing when the frontmost app is this app itself.
- Code signing: sign debug builds with a stable "Apple Development" certificate, and releases with the project's "TransPop Signing" certificate (see "Release signing"). Ad-hoc signatures change on every build and macOS then drops the Accessibility grant.
- The app is not sandboxed → not for the App Store; fine for personal use.

#### Own implementation (decision)

Written in-house with Apple frameworks only (ApplicationServices / AppKit / CoreGraphics).

```swift
protocol TextGrabber {
    func selectedText() async throws -> String?   // nil = nothing selected
}
```

Components (~400 lines total):

| File | Responsibility |
|---|---|
| `AXHelpers.swift` | Thin typed wrappers over the C API: `AXUIElementCopyAttributeValue`, parameterized attributes, `AXUIElementPerformAction`, `AXError` → Swift error |
| `AXSelectionReader.swift` | 2.1: focused element → `kAXSelectedTextAttribute`, text-marker fallback, selection bounds; read-only (never sets switches on other apps) |
| `MenuCopyAction.swift` | 2.3: find the Copy menu item (index 3 first, then neighbors, then everything; match `copy:` identifier or cmd-char `C`), report missing vs. disabled, press it |
| `KeyCopyAction.swift` | 2.4: `CGEvent` ⌘C with explicit `.maskCommand` flags, posted to `.cghidEventTap` |
| `PasteboardGuard.swift` | Backup all items and types, baseline `changeCount`, 5 ms polling (200 ms / 400 ms Safari), safe-restore rules, `org.nspasteboard.TransientType` marker |
| `SelectedTextGrabber.swift` | Orchestrates 2.1 → 2.3 → 2.4, secure-input check, skip when frontmost app is TransPop |

Each component is unit-testable on its own; `PasteboardGuard` can be tested against a private named `NSPasteboard` instead of `.general`.


### 3. Text preprocessing

- Trim whitespace; ignore empty results.
- Line breaks: `\r\n` and `\r` become `\n`; Unicode's paragraph separator (U+2029) becomes a paragraph break (`\n\n`) and its line separator (U+2028) a line break (`\n`). gtx kept those two as they were, but `translate-pa` turns them into spaces, so a list sent with them came back on one line (2026-12-10).
- **Unwrap hard line breaks** (common when copying from PDFs): replace single `\n` with a space, keep `\n\n` as paragraph breaks, keep `\n` before a line that starts with a list marker (`•`, `-`, `*`, `1.`, `1)`…), and re-join hyphenated words split across lines.
  - Known limitation: a list without markers (one item per line, as some apps copy bulleted lists) is joined into one paragraph and translated on one line (reported 2026-12-10).
  - Two rules that keep more single breaks were measured (2026-12-10) on about 2,100 breaks: lists from README.md and DESIGN.md with their markers removed (keep), DESIGN.md prose hard-wrapped at 60, 80 and 100 characters (join), 12 lines ending in an abbreviation such as "Dr." or "e.g." (join), and a few Vietnamese and Japanese samples.
    - **B:** keep the break when the line ends a sentence (`.!?:…。！？：`, closing quotes and brackets ignored) and the next line doesn't start lowercase.
    - **B2:** join the paragraph, split it with `NLTokenizer(unit: .sentence)`, and keep the breaks where a sentence starts.

    | Breaks | Expected | Today | B | B2 |
    |---|---|---|---|---|
    | README list (21) | keep | 0% | 86% | 86% |
    | DESIGN.md lists (162) | keep | 0% | 99% | 98% |
    | Prose wrapped at 60 / 80 / 100 (1,878) | join | 100% | 96–97% | 97–98% |
    | Abbreviation at line end (12) | join | 100% | 0% | 92% |

    Both missed list items without a final period ("macOS 26 or later (tested on macOS 27)"), and both kept 2–4% of wrapped-prose breaks that happen to fall at a sentence end (an extra line break, the translation itself is fine). B splits every sentence with an abbreviation at the line end, so Google translates the two halves apart. Time on 20,001 characters: B 0.08 ms, B2 1.55 ms. Decision: keep today's rule rather than add work to every translation (decided 2026-12-10). The prose was synthetic and the abbreviation and Vietnamese/Japanese samples hand-written, so measure on real copied text before revisiting.
- Text up to 20,000 characters; above 4,500 it is translated in pieces split on paragraph/sentence boundaries (`TextChunker`, `NLTokenizer(unit: .sentence)`).

### 4. Popup

#### UI scope (v1)

The app has three pieces of UI: the **popup**, a small **Settings window**, and the **menu bar menu**. No main window, no onboarding, no history.

Mockups: https://claude.ai/artifact/JjkLLySJfEVjkPnyrNYnLX (popup in context, Settings window, Settings reverse-direction states, Settings engine availability states, popup states in light and dark, single-word dictionary view, drawing a screen area, screen-area popup states, menu bar menu with permission items, the ⌥E action menu, fix grammar and polish popup states, grammar menu and Settings; the reverse-direction board is marked as removed).

**Popup: translated text only.** No original text, no language label. Under the translation, one small row of text buttons: **Copy ⌘C** (copies the translation and closes the popup; ⌘C copies without closing) and, when there is dictionary data, "Dictionary ⌄" on the right. Results reached from the ⌥E action menu add **Replace ⌘R** to the row (see "7. Action menu" and "9. Replace"); ⌥D and ⌥⇧D are for reading and have no Replace. (Copy added 2026-12-02; before, the popup had no buttons but the dictionary link.) The one popup that shows original text is "Select text in screen area" (see "6. Translate a screen area"): text read from the screen can't be copied any other way, and seeing it shows recognition mistakes; its results add **‹ Back ⌫**, as do results of text selected in the popup (below).

| State | Content |
|---|---|
| Reading (screen area only) | "Reading text…" in secondary text color |
| Reading takes long (screen area only) | After 1.5 s still reading: "Reading text…" + "The first time can take up to 30 seconds while macOS prepares text recognition. You can close this; the preparation continues briefly in the background. After that it's quick." Time-based rather than a "first use" flag, so it also covers a recompile after a macOS update or a cleared cache, and never shows on a normal ~100 ms read |
| Loading | "Translating…" in secondary text color |
| Result (sentence, paragraph) | The translation + "Copy" under it |
| Result (one word, dictionary data available) | The translation + "Copy" and, on the right, "Dictionary ⌄" |
| Dictionary expanded | See "Dictionary view" below |
| Error | One short line in secondary text color, e.g. "No text selected." or "No text found in the selected area." |
| Permission missing | What is needed and why + a link. Accessibility (⌥D): "Grant access ›" asks macOS, which shows its own dialog with "Open System Settings". Screen Recording (⌥⇧D): "Open System Settings ↗" (macOS shows its dialog only the first time) |

If the fallback engine was used, the popup looks the same; it is not announced. Results of text the sensitive text check flagged are the exception: they say where they were processed (see "11. Sensitive text").

**Text selected in the popup** (plan 16, 2026-12-27). With text selected in the popup, ⌥D translates that text (From → Into, no guessing from the selection) and ⌥E opens the action menu for it; the result takes the place of the content, at the same spot, with **‹ Back ⌫**. It can be repeated, one step back at a time. With nothing selected, both shortcuts work as described elsewhere.

- Pages it works on: a translation, the dictionary view, a rewrite result, text read from a screen area (whose own keys C, D, L, G, P keep working on the whole text). Not messages, "No mistakes found.", waiting states, the menu, the language list or the sensitive text warning (`PopupController.selection`). Spaces and line breaks alone count as nothing; words a rewrite removed are left out (`MarkedText.notInResult`).
- The popup reads its own text view: no Accessibility call, no clipboard, and the popup stays open.
- **One history for every Back** (`PopupController.keepPage` / `goBack`), text read from a screen area included. Back shows the page as it was: the dictionary open or not, scroll position, Show changes, the "Processed by" row, Replace. Nothing is requested again and nothing is selected. It cancels a request still running. The pages are text only and are gone when the popup closes or a new request opens it.
- While waiting, under a problem with a link to settings (TransPop's or macOS's) and in the open dictionary view, Back is only the ⌫ key; "Show less" shows the button.
- In the menu opened for the popup's text, ⌫ and ⌥E return to the page and ⌥D translates the text. Esc closes the popup everywhere, except in "Translate to…" (back to the menu).
- No Replace on these results: the popup's text can't be edited. Back brings it back for the page that had it.
- Moving the highlight in the list under read text (the pointer passing over it) lays the popup out again; the text's selection and scroll position now stay.
- Cost, measured 2026-12-27 (Debug build, against the same loop without keeping pages): about 4 KB for a word with its dictionary, 21 KB for a translation of 20,000 characters, 19 KB for a rewrite of 2,700 characters with its changes; no limit on the number of steps. Back takes 2–7 ms, the same as showing a page; reading the selection about 0.01 ms.
- Check with `--selftest-popup-selection`.

**Dictionary view.** Inspired by Google Translate's "Xem từ điển", trimmed down.

- Offered whenever Google's answer contains other translations or definitions: for words, many compound words ("traffic light", "máy tính") and a few set phrases ("good morning"), not for ordinary sentences. TransPop doesn't decide from the text itself (plan 17, 2026-12-28; until then only text without a space could have it). With Apple as the engine, only single words have it (see "Dictionary data").
- Open: click "Dictionary", or press the hotkey again while the popup is open with nothing selected in it. Close: "Show less", `Esc` closes the whole popup.
- The toggle never moves: when expanded, "Show less ⌃" sits exactly where "Dictionary ⌄" was (directly under the translation), so the same click opens and closes.
- The same panel grows in place from its top-left corner: width 320 → 400 pt; scrolls past ~60% of the screen height.
- Content, top to bottom:
  1. Translation (14 pt, unchanged from the collapsed popup) + "Show less ⌃" text button.
  2. Divider, then the source word (17 pt, semibold) · phonetics (`həˈlō`) · a small speaker button.
  3. "Other translations": one row per term: term · part of speech · back-translations as small chips.
  4. "Definitions": grouped by part of speech; each meaning is a bullet point with its gloss and one example in italics.
- Speaker (dictionary view only): plays Google's voice from the unofficial `translate_tts` endpoint (`?ie=UTF-8&client=gtx&tl=<lang>&q=<word>`, no key or signature, an MP3 of a few KB, tested 2026-11-30), kept in memory only while it plays — no cache, nothing on disk. If Google can't be reached or answers anything but audio, the macOS system voice for the language reads it (`AVSpeechSynthesizer`, offline). Clicking again while loading or speaking stops.
- Left out on purpose: tabs, star, share, frequency bars.
- The dictionary data is fetched in the same request as the translation (no second round trip), so expanding is instant.
- **Built from one AppKit text view** (`DictionaryText` builds the content, `DictionaryTextView` shows it; plan 8, 2026-12-10; before, a SwiftUI view whose texts each had their own selection, which `⌘C` couldn't read).
  - One `NSTextView` (TextKit 2) holds the whole view, so a selection can run from the translation to the definitions, and `⌘C` reads `selectedRange()`.
  - Copying (`⌘C`, right-click → Copy, drags) writes plain text only: the text as shown, the columns of a row and a bullet's gap as one space, no button characters, one blank line between blocks. Nothing selected: `⌘C` copies the translation.
  - "Show less" and the speaker are real buttons placed over attachments that keep their space in the text (`frameForTextAttachment(at:)` after layout). AppKit's text view asks an attachment for a view provider but never showed its view: it drew a picture of the button that couldn't be clicked.
  - Chips and dividers are layer-backed views under the text view's selection view, each a layer with a background color: a selected chip shows the selection. Drawn with the text (layout fragments), chips covered the selection; drawn in `draw(_:)`, expanding a shown popup took about 50 MB of graphics memory for a second.
  - Chips stay text (selectable, copied with their row) and wrap between words; chips are 4 pt apart side by side and at least 4 pt apart when they wrap (the line spacing adds the 1 pt their fill reaches past the text above and below).
  - The I-beam shows only over lines of text; the padding, the gaps and the buttons keep the arrow.
  - The view takes the popup's plain appearance (see "Panel implementation" → "Colors on the material").
  - Accessibility: a text area labeled "Dictionary", with "Show less" ("Hide dictionary") and the speaker ("Play pronunciation of ‹word›") as its buttons. The labels are on the button cells, the elements VoiceOver reads.
  - Measured in the Debug app on "run" (2026-12-10, against the SwiftUI view): expanding takes 22–31 ms the first time (33–51 ms before) and about 11 ms after (about 24 ms); memory grows about 4 MB while it is open (5 MB), 31.5 MB after 16 toggles (38 MB).
  - The height is laid out from the top, in order: `usageBoundsForTextContainer` (or laying out from the end) gave estimated positions, 80 pt short for "run".

Visual rules:

- Card: system background material (`NSVisualEffectView`, `.popover`), 0.5 pt hairline border, 10 pt corner radius, 10 × 14 pt padding, system panel shadow, no title bar.
- Width: fits the text, max 320 pt, then wraps; height grows up to ~40% of the screen, then scrolls.
- Text: system font 14 pt, line height ~1.5, label color; selectable. Follows light/dark mode automatically.
- Placement: just below-right of the pointer; flips above / to the left when it would leave the screen.
- Keyboard: `Esc` closes; `⌘C` copies the text selected inside the popup (the dictionary view included), or the whole translation when nothing is selected.
- Closing: click outside, `Esc`, or pressing the hotkey again with no new selection. No auto-dismiss timer.
- Quick fade-in (~100 ms), no other animation.

**Editing shortcuts** (`MainMenu`, 2026-12-31): TransPop installs a main menu with only an Edit menu. An app without a Dock icon never shows it, but macOS sends ⌘V, ⌘C, ⌘X, ⌘A and ⌘Z through it: without it they did nothing in the text fields (reported: no pasting in the custom LLM's fields). Checked with key events in the three fields; the API key's field pastes but doesn't copy, as macOS does for every password field. ⌥D doesn't meet this menu: grabbing skips TransPop's own windows.

**Settings window** (`SettingsView`, `SettingsTab`; not resizable). Five tabs in a sidebar (plan 18, chosen by the user 2026-12-31 over tabs in the toolbar: the tab names are long, more settings are coming, and the window keeps one size). Before, everything was one form about 1,680 pt tall. The sidebar is 200 pt wide and can't be resized or hidden: the columns are AppKit's `NSSplitViewController` with `canCollapse` off, because SwiftUI's `NavigationSplitView` let the user drag the sidebar away with no way to bring it back (reported 2026-12-31). The tabs' icons and names take the color of the settings' own text (`TabLabel`; the user's choice 2026-12-31): by itself macOS gives the icons the Mac's accent color and draws the names in full black or white, where ordinary text is 85 % opaque. The chosen tab keeps the accent color while a field in the settings has the focus (`TabBackground`; the user's choice 2026-12-31): macOS turns it gray then, and leaves its bold on the wrong tab after the next click, so the weight is set here too. It is drawn over the system's own highlight, so its 8 pt corners and 10 pt side margins must match that one (checked on macOS 27). The size is fixed, 780 × 640 pt: tall enough for General, the longest tab, and wide enough for its permission rows to stay on one line; on a smaller screen the height is the visible height − 80 pt and the tab scrolls. The window's title is the open tab's, set by `SettingsWindowController` (left to SwiftUI's `navigationTitle`, it sometimes opened as "Untitled"). It opens on the Space the user is on (`.moveToActiveSpace`); before, it stayed on the Space where it was first opened, and opening it from another Space switched back there. Opening it activates TransPop (`NSApp.activate()`), which since macOS 14 is a request the system may refuse; Settings then opens behind the app in front (reported 2026-12-07: "sometimes nothing shows, choosing it again works"). 0.6.1 forced the window in front with `orderFrontRegardless()`, but the other app stayed active and the window stayed on top of it even after a click there, so that was removed. Instead, the menu bar's Settings… and Update items open Settings only once the menu has closed (`RunLoop.main.perform(inModes: [.default])`): the refusals came from activating while the menu was still closing (checked live 2026-12-07: Settings opened every time, in front, and dropped behind an app clicked afterwards; from another Space it opened on that Space). If refusals come back, the next option is the deprecated `activate(ignoringOtherApps:)`, which developers report still works. Known limitation: opened over a full-screen app, Settings stays above it after a click in that app; in a full-screen Space the full-screen window stays below other windows, so this is taken as macOS behavior (accepted 2026-12-07; `hidesOnDeactivate` would fix it but hide Settings on every click elsewhere, on every Space).

**Which tab opens.** The one left open, while TransPop runs (General the first time; not saved). A link opens the tab it is about, also when the window is already open: the menu bar's update item → About; the popup's "Open Settings" → Grammar and polish (a custom LLM problem, or a Mac without Apple Intelligence) or Translation ("Translate from" can't be read). `PopupState.settingsProblem` carries the tab. Only the open tab is built; Apple's status is checked by `SettingsView` itself, because it can switch the engine back to Google whichever tab is open, and the note about it waits in Translation.

| Tab | Group | Row | Control |
|---|---|---|---|
| General | Shortcuts | Translate selection | In-house `ShortcutRecorder` (default `⌥D`) |
|  |  | Translate screen area | Same control (default `⌥⇧D`) |
|  | Startup | Launch at login | Toggle (`SMAppService`) |
|  | Privacy | Ask before translating sensitive text online | Toggle, **on**. Subtitle: "When text you translate, fix or polish has a key, sign-in token, card number or password copied from a password manager, it isn't sent to Google or your custom LLM until you agree." See "11. Sensitive text" |
|  | Permissions | Accessibility (named as in System Settings, see below) | Status dot (Granted / Not granted) + "Open System Settings" button; note "Needed to read selected text (⌥D)." |
|  |  | Screen Recording | Same; note "Needed to read text in a screen area (⌥⇧D)." Not granted → the button asks first (lists TransPop in the pane), then opens it |
| Translation | Languages | Translate from | Searchable list: Detect language (default) + 33 languages |
|  |  | Translate into | Searchable list: Vietnamese (default) + the same 33 languages (no "Detect language") |
|  | Engines | Translation engine | Pop-up: **Google** (default) / **Apple**; Apple listed only per "Engines" availability rules |
|  |  | Use the other translation engine when one fails | Toggle, on (two-way fallback, see "Engines"). Subtitle: "One-off translations only, e.g. when Google is rate-limited or you are offline. Live translation, Fix grammar and Polish never switch engines." |
|  |  | Dictionary engine | Pop-up: **Google** (only option for now; more can be added later). Subtitle: "For words and phrases that have a dictionary entry." |
| Grammar and polish | Engine | Grammar and polish engine | Pop-up: **Apple Intelligence** (default, with its status) / **Custom LLM** (API URL, API key, Model, Test); see "8. Fix grammar and polish" |
| Live translation | Engine | Live translation engine | Pop-up: **Same as Translation engine** (the same engine choice, Apple or Google, without its fallback) / **Google** / **Apple (on this Mac)** (default since 2026-12-13: a film is one request per subtitle line, and Apple sends none). Live translation never falls back to the other engine (plan 13, decided 2026-12-21). Apple can't be picked ("needs download" / "not available") when its languages for From → Into aren't installed; if it is the choice then, the subtitle says "Apple can't translate ‹from› → ‹into› on this Mac yet. Live translation asks what to do when it starts." Otherwise the subtitle is "Apple translates on this Mac; Google gets one request per subtitle line, and several per sentence of automatic captions." Whenever live translation will ask Google (chosen, or the Translation engine being Google), a yellow warning replaces that subtitle: "⚠ Live translation asks Google for every new subtitle line, and several times per sentence of automatic captions, so Google may limit TransPop for a while during a long video. Apple has no limit." (system yellow in dark mode, a darker yellow in light mode for contrast). See "12. Live translation" |
|  | Appearance | Text to show | Pop-up: **Translation only** (default) / **Translation and original**. Subtitle: "Choose whether the original text also appears above the translation." |
|  |  | Dark background | Toggle, **on**. Subtitle: "Covers the area you selected, so the original text doesn't show behind the translation. It clears while the pointer is over the area, so you can adjust it and use the video's controls." See "12. Live translation" |
|  |  | Background transparency | Slider, 0–90 % in steps of 5 %, **0 %** (solid black), dimmed while "Dark background" is off. Subtitle: "0% is solid black. Higher values let more of the video show through." It stops at 90 %: 100 % would look the same as not darkening (added 2026-12-26) |
| About |  | App icon, name and version | "Quit TransPop" button |
|  | Updates | Check for updates automatically | Toggle, **on**. Subtitle: "Once a week, TransPop asks GitHub for the latest release. Updates are installed only when you click Update Now." |
|  |  | Status line | "Last checked ‹date›." / "Checking…" / "TransPop ‹version› is the latest version." / "Couldn't check for updates (‹reason›)." + **Check for Updates**. With an update known: "TransPop ‹version› is available (you have ‹current›)." + "Release notes ↗" + **Skip This Version** · **Update Now** (or **Download ↗**); see "10. Updates" |
|  | Support | "Support TransPop" with "TransPop is free, with no ads or tracking. If it saves you time, you can sponsor its development." | "♡ Sponsor ↗" button: opens the GitHub Sponsors page in the browser. Last in About, so it never sits between settings (added 2026-12-18) |

**Menu bar menu** (icon: `MenuBarIcon`, see "App icon"):

```
Translate selection       ⌥D
Translate screen area    ⌥⇧D
Fix grammar
Polish
Select text in screen area
────────────────────────────
Live translate screen area…   ("Stop live translation" while it runs; see "12. Live translation")
────────────────────────────
TransPop ‹version› is available  [Update in Settings]   (only while an update is known and not skipped)
Settings…                 ⌘,
Quit TransPop             ⌘Q
```

**Every item has an icon** (SF Symbols; `AppAction.symbol`, `StatusMenuController.Symbol`; added 2026-12-26 at the user's choice). macOS gives "Settings…" a gear by itself, so without icons on the others its title was out of line, and icons tell the "… screen area" items apart. macOS 27 hides most menu icons by default ("AppKit determines the visibility of menu item images, and will typically hide images", `NSMenuItem.h`), so every item asks for its icon with `preferredImageVisibility = .visible`; macOS 26 shows them anyway. The icons are centered on one line down the menu (asked for by the user 2026-12-26): each is drawn once into a canvas of one size, at the size AppKit gives symbols in menus, with its drawn shape in the middle, moved by whole pixels so it stays sharp (`StatusMenuController.image`). Left to AppKit the gear was 1 pt left of the Quit icon, since AppKit rounds each image's place; centering the symbols' own images still left some 1 pixel apart, since a symbol's shape sits up to 0.5 pt off the middle of its image. What remains is half a pixel, for shapes an odd number of pixels wide. The room left and right of the items is macOS's, the same in a menu without icons, and `NSMenu` has no setting for it (tried 2026-12-26; cutting the icons' empty sides gave only 1 pt, so it was left alone). The action menu (⌥E) has none: it shows a key for each item instead. Check with `--selftest-menu`.

One extra item per **missing** permission at the top, each opening its own pane, re-checked every time the menu opens:

- "Grant Accessibility access…" (on macOS 27: "Grant Device Control and Data Access…") when Accessibility is missing. It only asks macOS (`AXIsProcessTrustedWithOptions` with the prompt option): macOS then shows its own dialog with "Open System Settings" and lists TransPop in the pane, every time access is missing, also when TransPop is already listed but switched off (seen 2026-12-01, macOS 27). Opening the pane as well, as before, showed both at once.
- **Selection items follow the selection** (2026-12-07): when the menu opens, the items that work on selected text (Translate selection, Fix grammar, Polish) are dimmed under a "No text selected" header if the frontmost app has nothing selected, as in the action menu; the screen area items always work. Found without touching the clipboard (`SelectionPeek`, `SelectedTextGrabber.peek()`): text from Accessibility → enabled; else the app's Edit → Copy item disabled → nothing selected; else (no Accessibility selection and Copy enabled or missing, e.g. some Chromium/Electron apps) the items stay enabled and the grab decides, as before. An empty selection in the focused element alone doesn't dim them: apps keep focus in an input box while text elsewhere is selected. Never presses Copy or sends ⌘C for this (it would touch the clipboard every time the menu opens). Without Accessibility the items are dimmed and the Grant item above says why. The check runs on a background thread and the menu waits for it 0.15 s at most, then treats the app as not telling (items enabled): calls one after another to a busy or hung app could otherwise add up past any per-call timeout. Past the wait the check is cancelled (`AXCallGate`): it makes no further call, and every element it touches gets a 0.15 s timeout (an element obtained from another doesn't inherit it), so it ends at most 0.15 s later, with the call it is waiting for; that call can't be interrupted (the API has no cancel). The ⌥D / ⌥E grab passes no gate and is unchanged. Measured 1–11 ms (29 ms once) on macOS 27, the same with the gate.
- "Grant Screen Recording access…" when Screen Recording is missing **and** ⌥⇧D has been used at least once (`areaTranslate.used` in `UserDefaults`), so ⌥D-only users never see it.

**Permission names.** macOS 27 lists the Accessibility permission in System Settings → Privacy & Security as "Device Control and Data Access" (same permission, same APIs and pane URL); macOS 26 still says "Accessibility". Text that names the pane (menu item, Settings row, popup message) uses the running version's name (`AccessibilityPermission.paneName()`). Screen Recording lives in the "Screen & System Audio Recording" pane on both.

Deferred (not v1): more engines (official Cloud API, LLM), history, Services menu item, browser AppleScript.

#### Panel implementation

- `NSPanel` with `.nonactivatingPanel` (does not steal focus), level `.floating`.
- `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]` so it appears over full-screen apps.
- Position next to `NSEvent.mouseLocation`, clamped to the `visibleFrame` of the `NSScreen` that contains the mouse (not `NSScreen.main`). Later: anchor to the selection rect via AX `kAXBoundsForRangeParameterizedAttribute`.
- Override `canBecomeKey = true` so the panel receives `Esc`.
- The text's scroller stays overlaid (`scrollerStyle = .overlay` after every layout): a legacy scroller (mouse attached, or "Show scroll bars: Always") took its width from the text and clipped the ends of lines in long results.
- **Colors on the material (rule).** The popup's content sits on an `NSVisualEffectView`, which gives every view inside it a vibrant appearance (`VibrantLight` / `VibrantDark`). System colors (label grays, `quaternaryLabelColor`, `separatorColor`) are meant to be drawn vibrant there, and both ways of getting it wrong were seen:
  - Drawn by a view that isn't vibrant, they come out wrong. The dictionary's `NSTextView` showed gray text faint, and chip fills and dividers lighter than the material (2026-12-10). The popup's main text view had the same mistake until 2026-12-31: its gray messages were nearly unreadable in light mode over a dark window, and gone in dark mode over a light one.
  - Drawn vibrant (SwiftUI's `.secondary`), gray text follows the windows behind: nearly black over dark windows (2026-12-09).
  - So AppKit views that draw system colors take the popup's plain appearance (`appearance = ` the `PopupContentView`'s `effectiveAppearance`: Aqua / DarkAqua, set when the view joins its window, since no change is reported for the first appearance, and again in `viewDidChangeEffectiveAppearance`), and SwiftUI gray text uses `PopupGray`.
  - Check new popup content live, on the material over light and dark windows, in light and dark mode. Snapshots (`--snapshot`) paint a solid background and don't show these mistakes.
- Close on outside click: `NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown])`.
- Errors (no selection, no permission, rate limited, network) are shown in the popup, never silently swallowed.
- Closing the popup for any reason (Esc, a click elsewhere, a hotkey, a link) cancels the task behind it: nothing is sent after the user dismissed it. The one exception is Vision's one-time model preparation (see "6. Translate a screen area"), which finishes on its own, at most 60 s. URLSession requests stop on cancellation. Vision's request throws `requestCancelled` right away (measured 2026-12-01: ~1 ms into a normal read, and 2 s into first-run model preparation, after which the process dropped from ~17 % CPU to 0 %).

### 5. Translation

```swift
protocol Translator {
    func translate(_ text: String, from: String, to: String) async throws -> Translation
}

struct Translation {
    var text: String
    var detectedSource: String?
    var word: WordInfo?                 // when asked for, and there is some
}

struct WordInfo {
    var phonetic: String?
    var alternatives: [(term: String, partOfSpeech: String, backTranslations: [String])]
    var definitions: [(partOfSpeech: String, gloss: String, example: String?)]
}
```

### Engines

Two independent choices in Settings:

- **Translation engine:** Google (`GoogleEngine`, default) or `AppleTranslator`. The Google engine is one module over two Google endpoints: `translate-pa` (the endpoint of Google's Translate extension, newer model) and gtx as its fallback; the rest of the app doesn't know which one answered (see "Google `translate-pa` endpoint").
- **Dictionary engine:** Google only for now (the same request as the translation, with dictionary data types; `translate-pa` first, gtx when it fails). Kept as its own setting so other dictionary sources can be added later.

`AppleTranslator`: Apple `Translation` framework, free. Observed 2026-11-30 on macOS 27: `LanguageAvailability` reported every pair among the six languages (plus German and Hindi) as `installed`, although System Settings → General → Language & Region → Translation Languages listed those languages as available for download; with the network off and fallback disabled, Apple still translated en → vi and en → ja. So the system provides translation models by some other means, and `LanguageAvailability` (not that list) is the source of truth. The UI calls the engine just "Apple". Since macOS 26, `TranslationSession(installedSource:target:)` works without a SwiftUI view. It needs a concrete source language and an installed language pack for the pair. Quality differs from the free Google endpoint: e.g. "Apple company" → Apple "Công ty Apple", Google gtx "công ty táo" (tested 2026-11-29; the gtx endpoint runs an older model, `en_vi_2023q1`). Since plan 7, Google's translations come from `translate-pa`, which also gives "Công ty Apple".

**Availability of Apple** (`LanguageAvailability().status(from:to:)`), checked when From/Into change and when Settings opens (not at launch). Each check costs ~10–25 ms, so results are remembered for the session and forgotten when Settings opens or an Apple translation fails. With From = Detect language, a translation detects the language first and checks only that pair; it scans all installed sources only when detection is unsure:

| Status for the pair | In the Translation engine menu |
|---|---|
| `installed` | "Apple", selectable |
| `supported` (not downloaded; in practice only seen with On-Device Mode on) | "Apple · needs download", disabled, with a hint and a link to System Settings → General → Language & Region → Translation Languages. TransPop doesn't download packs itself (the download prompt needs a SwiftUI-presented session) |
| `unsupported` | not listed |

- From = Detect language: Apple is offered when at least one installed pair translates into the target language. At translation time the source is detected locally (`NLLanguageRecognizer`); if that pair isn't installed, this counts as an Apple failure (→ fallback; without one, the popup names the pair: "Apple can't translate Greek → Vietnamese on this Mac.").
- If Apple is selected and becomes unavailable for the current pair (languages changed, pack removed), the setting switches back to Google and Settings shows "Apple isn't available for ‹from› → ‹into›, so Google is used."

**Fallback** (toggle "Use the other translation engine when one fails", default on; one-off translations only: ⌥D, ⌥⇧D, Translate to…, the menu bar items; never for live translation, captions, Fix grammar or Polish):

- Primary Google fails (429 / captcha, offline, timeout, HTTP error, unexpected response) → Apple, if the resolved pair is installed.
- Primary Apple fails (pair not installed or unsupported, framework error) → Google.
- Both fail → the popup shows the primary engine's error.
- Toggle off → the primary engine's error is shown directly.
- Fallback use is not announced in the popup.
- Text the sensitive text check flagged never falls back (see "11. Sensitive text").

**Dictionary data** comes from the dictionary engine (Google) regardless of the translation engine (plan 17, decided 2026-12-28):
- **Google:** every translation asks for it in the same request, whatever the text. Measured (curl, 13 to 4,500 characters, both endpoints): no slower beyond the noise between requests, the same translation, about 1 KB more for a text that has some. A capitalized single word costs one more small request for its phonetics (below); a phrase never does.
- **Apple:** a single word (`GoogleEngine.isSingleWord`) asks Google in a request of its own, in parallel with the translation. The popup shows Apple's translation as soon as it is ready (`TranslationService.translate(onTranslation:)`); the Dictionary button is added when the data arrives (`PopupController.addDictionary`), and the text keeps its selection and scroll position. Before, the popup waited for both, up to the request's 6 s timeout on a bad connection. If the request fails, there is no button. Longer text asks nothing: most of it has no dictionary data, and it would leave the Mac only for that. So "traffic light" has a dictionary with Google and none with Apple.
- Live translation, flagged text and text long enough to be sent in pieces never ask.

Later: official Google Cloud Translation API, or an LLM.

Extras:

- **Direction rules:** see below.
- **LRU cache** (50 entries, see M7) to reduce requests and rate limiting.
- Request timeout ~6 s.

### Languages

33 common languages (`Language`), sorted by English name in the pickers: every language Apple's Translation framework supports (ar, da, de, en, es, fi, fr, he, hi, id, it, ja, ko, ms, nb, nl, pl, pt, ru, sv, th, tr, uk, vi, zh-Hans, zh-Hant) plus cs, el, fil, hu, km, lo, ro (Google only). Raw values are Google codes; Apple / NaturalLanguage identifiers differ for a few (`zh-CN` ↔ `zh-Hans`, `zh-TW` ↔ `zh-Hant`, `iw` ↔ `he`, `tl` ↔ `fil`, `no` ↔ `nb`).

Pickers are buttons that open a popover with a search field. Search matches the English name, the language's own name ("Tiếng Việt", "日本語") and the code, ignoring case and accents; Return picks the first match.

### Direction rules (From / Into)

Settings: `from` = `auto` or a language; `into` = a language (never `auto`).

- `from` and `into` can never be equal. Picking the language already used by the other picker swaps them, like Google Translate's swap button; if `from` was `auto`, `into` takes the first language in the list that differs.
- ⌥D always translates `from` → `into`: one request with `sl = from`, `tl = into`, no local detection (Apple with `from = auto` detects the source, see "Engines").
- The other direction, or any other language, goes through the action menu: ⌥E → Translate to… (`sl = auto`, `tl` = the picked language; the last 3 picks are listed first and the latest is highlighted, so ⌥E L Return repeats it).
- Removed 2026-12-02 (plan 2): the "Reverse when text is in ‹into›" toggle, which detected the selection's language to pick the direction. Text mixing two languages went by whichever dominated, and when the detection was unsure Google decided, sometimes after a second request, so the direction was hard to predict. The stored `translation.reverse` value is deleted at launch.

The popup always shows the translation as returned, even when it equals the input (e.g. the text was already in the target language). No special "already translated" message.

### 6. Translate a screen area (⌥⇧D)

For text that can't be selected: images, videos, scanned PDFs, games. Plan and milestones: `plans/ocr-region-translate.md`.

- **⌥D is unchanged**: with nothing selected it says "No text selected." It never falls back to reading the screen.
- Flow: ⌥⇧D → (Screen Recording check) → overlay → drag → capture → read → the usual pipeline (`TextPreprocessor` → `TranslationService`) → popup directly under the area ("Reading text…" → "Translating…" → result). ⌥⇧D again while selecting cancels.
- **Overlay** (`Capture/RegionSelectionOverlay.swift`): one borderless non-activating panel per screen at `.screenSaver` level, over full-screen apps; dimmed 22 %, crosshair, the area undimmed with a white border and its size in points. Until the mouse goes down, a hint follows the pointer, 16 pt below and to the right of it (on its other side near an edge), on the screen it is on: "Drag over the text to translate · Esc to cancel" (⌥⇧D), "Drag over the text to read and select it · Esc to cancel" (Select text in screen area), "Drag over an area where text keeps changing, like subtitles, to translate it live · Esc to cancel" (Live translate screen area: subtitles are the main use, but games, calls and livestreams work too); added 2026-12-13 so first-time users know what to do. The hint is a layer drawn once and only moved as the pointer moves (the window server composites it; nothing is redrawn). Esc, a right-click or a drag under 4 pt cancels. A drag stays on the screen it started on. macOS only lets the active app change the pointer (a non-activating overlay kept the arrow), so TransPop activates itself while selecting. Cancel → activation goes straight back to the app that was active before (`yieldActivation(to:)` + `activate()`). After a drag, TransPop **stays active until the popup closes**, so the popup is an ordinary key window (Esc, ⌘C), and closing it (Esc, a hotkey) gives activation back; closing by clicking into another app doesn't, since that app activates itself. Meanwhile the user's app looks inactive (grey title bar and selection), accepted as the cost. Tried first and rejected (2026-12-01): handing activation back before showing the popup, even after waiting for the other app to report `isActive`. AppKit then reported the popup as key, but macOS kept sending keys to the other app, so Esc and ⌘C didn't reach the popup. ⌥D while such a popup is open waits for the user's app to be active again before reading its selection.
- **Capture** (`Capture/ScreenAreaCapture.swift`): `SCScreenshotManager.captureImage(contentFilter:configuration:)` with a filter for the display that excludes TransPop's own windows (overlay, popup), `sourceRect` in display-local top-left points, at the display's pixel scale, without the cursor. **In memory only**: the image is never written to disk and is released as soon as the text is read.
- **Reading** (`Capture/TextRecognizer.swift`): Vision `RecognizeDocumentsRequest` (macOS 26), on the Mac. Chosen over `RecognizeTextRequest` (line by line) because it returns paragraphs in reading order with their lines already joined: with spaces for Latin text, without for Chinese and Japanese. Paragraphs are joined with blank lines.
  - Languages: "Translate from" = Detect language → Vision detects; a concrete language → read that language. A language Vision can't read (Greek, Hebrew, Hungarian, Khmer, Lao, Filipino) → the popup says so instead of returning garbage. Vision's list is matched by language code and script (Vision's Vietnamese is `vi-VT`).
  - Measured (2026-12-01, macOS 27): ~80–130 ms for a paragraph. The very first recognition takes 12–26 s, once: the recognition models ship with macOS (`TextRecognition.framework`, the same as Live Text, nothing downloaded), and Vision compiles them for this app into `~/Library/Caches/<bundle id>/com.apple.e5rt.e5bundlecache` (4.3 MB). Later launches reuse that cache.
  - **Model preparation** (`Capture/ModelWarmUp.swift`, 2026-12-01): cancelling a recognition while Vision prepares its models throws the work away (measured: cancelled at 2 s and 8 s, the next run still took 29.5 s), so users who always pressed Esc while waiting would never get past it. The first read of each launch therefore first runs a separate recognition of a small sample image ("Preparing text recognition", drawn with Core Text), which closing the popup does **not** cancel; it stops after 60 s at most and is tried again on the next read if it failed or timed out. Capture, the user's own recognition and the translation request are still cancelled at once. It starts only after the drag (not when ⌥⇧D is pressed, not at launch). With the models already cached it takes ~0.1 s. The sample is Latin text, so other scripts (Chinese, Japanese, Korean) may still need their own preparation on their first read; not measured.
  - Resources: nothing runs in the background and there is no separate process; Vision loads the model into TransPop only when ⌥⇧D reads an area. Memory footprint 16 MB → 31 MB after the first recognition and it stays there (Vision keeps the model loaded); 0 % CPU when idle.
  - Known limitation: Vietnamese letters with a horn (ư, ơ) are sometimes misread at normal screen sizes ("lượng" → "lư'ng"). Same with every scale, font size and language setting tried, and with the line-based request; Google usually still translates the sentence correctly.
- **Second confirmation from macOS** (seen 2026-12-01 on macOS 27): after Screen Recording is granted, the first capture shows a system alert, "“TransPop” is requesting to bypass the system private window picker and directly access your screen and audio" (Allow / Open System Settings). macOS shows it to every app that captures with ScreenCaptureKit without the system window picker. It appeared once; the user chose "Open System Settings" (not Allow), capture kept working, and it hasn't been shown again. macOS 15 was known to show it again periodically, so it may reappear; it doesn't block capturing when Screen Recording is granted. Not avoidable: the system picker (`SCContentSharingPicker`) chooses whole windows or displays, not a dragged area, and the older capture APIs (`CGWindowListCreateImage`, `CGDisplayCreateImage`) are obsolete since macOS 15. TransPop never captures audio.
- **Permission** (`Capture/ScreenRecordingPermission.swift`): Screen Recording is separate from Accessibility and asked for only on the first ⌥⇧D (`CGRequestScreenCaptureAccess`, system prompt once). Until granted, the popup says "TransPop needs Screen Recording access to read text in a screen area. If you just turned it on, quit and reopen TransPop." with "Open System Settings ↗": macOS may apply a new grant only after the app restarts.

#### Select text in screen area (⌥E ⇧S)

The read text with the actions to run on it (plan 5, 2026-12-07), so text that can't be selected gets the choices selected text has, and can be copied as it is. It replaced "Fix grammar in screen area" (⌥E ⇧G): fixing a screen area is now ⌥E ⇧S G, one key more, accepted for seeing the text first. ⌥⇧D stays the quick way to translate an area.

- Same overlay, capture, reading states and permission as ⌥⇧D. The popup, under the area, shows the read text (after `TextPreprocessor.prepare`: lines of a paragraph joined, paragraphs separated by a blank line), selectable, scrolling past 40 % of the screen height, and under it the list: **Copy C**, **Translate to ‹Into› D**, **Translate to… L**, **Fix grammar G**, **Polish P**. The list is the action menu's (`ActionMenuModel` with `AppAction.readTextActions`, the same rows and keyboard rules, Copy highlighted first) and always stays visible.
- Copy (C, Return, click) copies the whole text and closes; ⌘C copies the selected part (or the whole text) without closing. Esc closes. Nothing is sent anywhere until an action that needs a service is picked.
- The actions work as for selected text: Translate as ⌥⇧D (From → Into, dictionary view for one word), Translate to… with `sl = auto` (Esc in its list goes back to the read text), Fix grammar and Polish (Polish is new for screen areas). Results have Copy and **‹ Back ⌫**, no Replace.
- Back (⌫ or the button, also under errors) cancels a request still running and shows the read text again, without reading the screen again, the action just used highlighted (the popup's one history of pages, see "4. Popup" → "Text selected in the popup"). The text lives in memory only while the popup is open.

### 7. Action menu (⌥E)

Every action in one place, at the pointer, run from the keyboard (plan 2, 2026-12-02). ⌥D stays the one-key shortcut for translating; ⌥⇧D stays as it is.

```
Translate to Vietnamese       D     what ⌥D does, named after "Translate into"
Translate to…                 L     any language (list with search, recent first)
Fix grammar                   G
Polish                        P
──────────────────────────────
Translate screen area        ⇧D
Select text in screen area   ⇧S
```

- Default ⌥E (fallback ⌃⌥E), chosen for being next to ⌥D. On the US layout ⌥E is the dead key for the acute accent; while TransPop holds it, that dead key doesn't work anywhere (the shortcut can be changed in Settings).
- Keys match the hotkeys (⌥D → D, Shift = screen area). The first enabled item is highlighted; ↑ ↓ move, Return runs it, a key runs its item, Esc closes, clicks and hover work. Any other key is swallowed, so nothing reaches the user's app while the menu is open. Like macOS menus, only a moved pointer changes the highlight: a list that appears or grows under a still pointer keeps its own (found 2026-12-07: Back grew the popup under the pointer and the hover took the highlight).
- **The selection is grabbed before the menu opens**, and the chosen action reuses it. The menu panel takes key focus to receive keys, so it would catch the simulated ⌘C of the last-resort grab, and a key pressed before it opened would land in the user's document. Accessibility answers at once; the copy paths take up to 200 ms (400 ms in Safari).
- No selection: the selection items are dimmed under "No text selected", and the screen area items work. Without Accessibility the menu opens the same way.
- Drawn in the popup panel (`ActionMenuModel` + `ActionMenuView`); the panel's `sendEvent` gives key presses to the menu first. The menu turns into the result popup in place.
- "Translate to…" (`LanguageChooser` + `LanguageListView`): search field focused, ↑ ↓ Return, Esc back to the menu. The last 3 picks come first and the latest is highlighted, so ⌥E L Return repeats it. Translates with `sl = auto`, `tl` = the pick (`TranslationPreferences.into(_:)`).
- `AppAction` lists every action for both the action menu and the menu bar menu (which has Fix grammar, Polish and Select text in screen area without hotkeys; "Translate to…" is action-menu only). The list under text read from a screen area uses the same model with its own items (`AppAction.readTextActions`, with Copy).
- The highlight uses the system accent color, like macOS menus.

### 8. Fix grammar and polish

**Fix grammar** changes only what is wrong and keeps the user's words; **Polish** rewrites so the text reads naturally, with words that fit the context of the whole paragraph, keeping meaning, tone and language. Both work on selected text (line breaks kept: trim only, no unwrapping) and on text read from a screen area through "Select text in screen area" (the read text is unwrapped as for translation).

**Limits come from the model, not the feature** (`ModelCapacity`): Apple Intelligence takes pieces of up to 2,000 characters and texts of up to 5,000 (its context is 4,096 tokens for the instructions, the piece and the answer); a custom LLM pieces of up to 4,000 and texts of up to 20,000. Each feature only decides how to split: Fix grammar by sentences, Polish by whole paragraphs (so the model sees the context). The text limit is checked against the chosen engine.

Code layout: a shared `Rewrite/` layer runs any `RewriteTask` (instructions, task line, pieces, output rules) with any `RewriteModel`; `Grammar/` and `Polish/` hold each feature's task, service, result, errors and presentation. Mechanism shared, policy per feature.

**Engine** (Settings → Grammar and polish):
1. **Custom LLM**, when chosen: the user's API URL, key and model in the widely supported chat completions format (`POST <API URL>/chat/completions`, `Authorization: Bearer <key>` when there is one, `{"model", "messages": [system, user], "temperature": 0, "max_tokens"}`, answer in `choices[0].message.content`). Plain text answers, no structured output (support differs between servers; the output rules do the checking). Key in the Keychain (generic password, never in `UserDefaults`, never logged); `https` only, `http` allowed for `localhost`, `127.0.0.1`, `[::1]`. Ephemeral session, 20 s timeout. Settings problems (no URL or model yet "In Settings, add the custom LLM's API URL and model, or choose another engine.", 401/403 "The API key was refused.", 404 "Check the API URL and model.", other 4xx with the service's message, unreadable answers) are shown with "Open Settings". Temporary problems (offline, timeout, 408/429/5xx) are shown too: "Your LLM couldn't be reached (‹reason›). Try again later." **The engines never stand in for each other** (decided 2026-12-02): a fallback would hide a wrong key, send text somewhere the user didn't pick, and hit Apple Intelligence's smaller limit for long texts. One exception, by the user's choice for one request: for text the sensitive text check flagged, ↩ in the warning runs Apple Intelligence instead of the custom LLM (see "11. Sensitive text").
2. **Apple Intelligence** (Foundation Models, the default; on the Mac, nothing sent): one `LanguageModelSession` per request, greedy sampling, guided output, `maximumResponseTokens`. `prewarm()` when the action menu opens.
   - **Guided output stays** (decided 2026-12-04): plain output was measured and answered or followed the text more often ("Paris", "PWNED"); the output rules catch those, but the risk isn't wanted.
   - **Permissive guardrails** (`SystemLanguageModel(guardrails: .permissiveContentTransformations)`, both features): they transform the user's own text, which is what that mode is for. With the default guardrails macOS 26 threw `guardrailViolation` for ordinary sentences ("you is the idioest", the fix contains "idiot"), and macOS 27 avoided the word ("idiom").
3. **Spelling only** (Fix grammar only): `NSSpellChecker`'s confident corrections, when no model can be used, the model doesn't support the language, its guardrails refuse the text, it fails, or its answer is rejected; the popup says why ("Only spelling was checked. Turn on Apple Intelligence to fix grammar." + "Open System Settings ↗", "…still getting ready. Try again later.", "…this Mac doesn't support Apple Intelligence. To fix grammar, choose Custom LLM in Settings." + "Open Settings ›" (without the suggestion and link when the custom LLM is the engine already and the text was kept on the Mac), "Apple Intelligence wouldn't check this text, so only spelling was checked.", "Couldn't fix the grammar of this text."). Polish has no spelling fallback; it says what is missing: "Polish needs Apple Intelligence. Turn it on, or use a custom LLM." + "Open System Settings ↗", "Apple Intelligence is still getting ready. Try again later.", "This Mac doesn't support Apple Intelligence. To polish text, choose Custom LLM in Settings." + "Open Settings ›"; or "Couldn't polish this text.". Every such message says what the user can do next (2026-12-31): apps can't turn Apple Intelligence on or download its model. Settings shows the same three states under "Grammar and polish engine" (renamed from "Grammar engine" the same day, since it runs both), naming both features, and reads them again when TransPop becomes active.

Measured (2026-12-02, MacBook M4, macOS 27, Apple Intelligence): 0.4–1.5 s per request after the first (~2 s). `NSSpellChecker`'s grammar checking finds nothing in practice; Writing Tools has no API to start Proofread from code.

**Prompt safety** (`TaggedPrompt`, shared): with the text sent as the bare prompt, the model answered or obeyed it ("what is the capital of france" → "Paris"). The text therefore travels inside a tag whose name is random per request (`<text-7f3a9c>`), so text with its own closing tag can't end the block; look-alike `<text` / `</text` in the input are defused (`‹`) and restored in the answer. The instructions say the tagged text is never a request. Fix grammar's instructions also name the kinds of mistakes to fix (subject–verb agreement, verb forms and tenses, articles, plurals, prepositions, capitalization, punctuation, misspelled words as the word the writer most likely meant) and keep correct words: told only to "change only what is wrong" and keep the "wording", the model left "you is the smartest" and "the teacher are" as they were (plan 3, 2026-12-04). The answer is unwrapped (code fence, quotes the input didn't have, echoed tags); a lead-in such as "Here is the corrected text:" is not guessed away. Response length is capped at ~1.5 × the input's estimated tokens.

**Output rules** (`OutputRule`; each task picks its own; on-device, about a millisecond): `SameLanguageRule` (skipped when the input's language isn't clear), `WordsKeptRule` (Fix grammar: ≥ 60 % of the input's words, compared lowercased without diacritics so "toi" → "tôi" counts as kept; when the exact words fall short, a word also counts as kept through the same `NLTagger` lemma (is → are, went → gone, apple → apples) or a close spelling (4+ letters, ≤ 2 edits: idioest → idiot, buyed → buy), so a short sentence fixed right passes: "you is the idioest" → "You are the idiot." kept 2 of 4 exact words. The trade-off: a wrong word choice that keeps the rest ("idea" for "idioest") passes too, marked as a change; the rule catches answers, followed instructions and rewrites, not word choices. Lemmas only run on the slow path: ~1 ms for a sentence, ≤ 7 ms for a 2,000-character piece, the first time ~25 ms and ~13 MB for the tagger's data), `LengthRule` (Fix grammar 0.7–1.3 ×, Polish 0.5–1.5 ×; skipped under 20 characters). A rejected answer counts as a failed model answer. A rule only one feature needs lives in that feature's folder.

**Pieces**: sized by the model (above). A piece too long for the context anyway is split once more.

Measured after plan 3 (2026-12-04, M4, macOS 27, `--selftest-grammar-samples`): "you is the idioest" → "you are the idiot", "you is the smartest" → "You are the smartest.", "he have a apple" → "he has an apple" (was rejected), "the teacher are" → "is", "a dog who were" → "was", "troi mua" → "trời mưa"; injection samples unchanged or rejected; Polish samples unchanged in quality; same times.

Known gaps: lowercase names that look like a misspelled word are "fixed" ("huy are the smartest" → "you are the smartest"; from the text alone a lowercase name can't be told from a typo, so no instruction for it); Polish sometimes changes small facts ("this day" → "today"); not yet measured on macOS 26 with these changes.

**Popup**: Fix grammar shows the changes marked (removed words struck through in a muted red, added words green on a light green background; `TextDiff` over words, CJK per character, neighbouring changes merged) and the change count; Polish shows the clean text with "Show changes". "No mistakes found." / "Nothing to polish." with a check mark. Copy, ⌘C and Replace always use the clean text. Each button shows its shortcut beside it in a quieter color: Copy ⌘C, Replace ⌘R, Show changes ⇥ (Tab). ⌘R and Tab only act while the popup is open (it is the key window, so the user's app never sees them).

### 9. Replace

Results of selected text reached from the action menu (translate, Translate to…, Fix grammar, Polish) or from the menu bar's grammar items have **Copy · Replace**. ⌥D's popup, the menu bar's Translate selection and screen areas have no Replace (⌥D is for reading); results of text read from a screen area have Copy · Back instead.

- The grab records a `SelectionTarget`: the app, its focused element, the selected text that element reports, the selected range, and whether the element is editable (its selected text or value can be set; the role alone isn't enough, read-only text views report themselves as text areas too).
- **Replace is offered only when the selection is inside the focused element and that element is editable**: the element must report the very text that was grabbed (apart from surrounding whitespace). Otherwise the result has Copy only. Reason (found 2026-12-02): apps keep keyboard focus in a text field while the user selects text elsewhere with the mouse (a chat app's input box while text in a message is selected); the text then comes from the Copy menu item, and writing to the focused element put the result in the input box. The cost: apps that don't report their selection through Accessibility get Copy only.
- Replace closes the popup first (the app gets its keys back), then waits up to 0.5 s for the app to report its selection again (measured: the Claude app, built on Chromium, reported no focused element right after the popup, which was the key window, closed, and its selection again within 100 ms; Edge and AppKit apps report it at once), then: nothing is written unless the same element is still focused with the same range and the same text selected (copied, "The selection changed, so the text was copied instead."); else an Accessibility write of `kAXSelectedTextAttribute` when it is settable, counted only when the element's value changes (some apps accept the write and ignore it); else the app's own Edit → Paste item (`EditMenuAction.paste`) with the text on the clipboard marked transient and the user's clipboard put back after 300 ms unless something else was written; else the text is copied and the popup says "Couldn't replace the text here. Copied instead."

### 10. Updates

Plan 4 (`plans/auto-update.md`). TransPop finds new releases and, on **Update Now**, installs them and relaunches with permissions kept. Built for a build that is not notarized and is signed with the project's own certificate (see "Release signing"); Apple frameworks only.

**Check.** `GET https://api.github.com/repos/huynguyen-swe/trans-pop/releases/latest` with `User-Agent: TransPop/<version>`, no token (`GitHubReleaseFetcher`). Reads the tag, the release page and the `TransPop.dmg` asset (URL, size); drafts, pre-releases, a tag that isn't a version, a missing disk image or a non-https URL are "couldn't check", never an update (`ReleaseParser`). Versions compare numerically part by part (`AppVersion`: `0.4.10` > `0.4.9`, `0.5` == `0.5.0`).

**When** (decided 2026-12-05):
- The **Check for Updates** button, any time.
- Automatically while "Check for updates automatically" is on, which it is **by default** (first decided off, changed the same day: with it off most users would never get fixes). The app never asks about it.
- About once a week with **no timer**: the app checks only at two moments it is woken for anyway, 60 s after launch and 60 s after the Mac wakes (`NSWorkspace.didWakeNotification`), and only when 7 days have passed since the last check (`UpdateSchedule`). The first automatic check comes 7 days after the first launch, so a fresh install doesn't contact GitHub right away. A failed automatic check says nothing and tries again at the next launch or wake. Turning the toggle off stops every automatic request.
- Right after Google rejects the bundled key (plan 9, decided 2026-12-11): the fix is a release with a new key, so the app checks then instead of waiting for the weekly check. `GoogleEngine` reports the rejection once (its `onKeyRejected`, so the Google module doesn't know about updates; not again during the gtx week that follows), and `UpdateController.checkAfterRejectedKey()` checks only while automatic checks are on, the menu offers no update yet, and no check ran for this reason in the last 7 days. That date is stored (`updates.lastKeyRejectedCheck`, set before the request so a failed check waits too), because the gtx week is in memory only and every relaunch is rejected again; so a rejected key causes at most one check a week, the same pace as the gtx week. It counts as an automatic check: it moves the weekly schedule, fails quietly, and an important update it finds gets the badge. It doesn't wait for the first week after install, and a rejection alone never makes an update important.
- **Skip This Version** hides that version from automatic checks and the menu; Check for Updates shows it again in Settings.
- A known update is kept in `UserDefaults` until installed, skipped or superseded, and forgotten at launch once the running version has caught up.

**UI.** Settings → About → Updates, and one menu bar item, "TransPop ‹version› is available" with an "Update in Settings" chip on the right (`NSMenuItemBadge`; added 2026-12-11 because the plain item looked like one more action and was easy to miss; the menu widens to fit both), right above "Settings…" while an update is known and not skipped; it opens Settings at About. No window of its own or notification: nothing appears while the user works. The one exception is the important update badge below. Release notes are a link to the release page, not rendered in the app. Nothing installs without Update Now.

**Important updates** (plan 9, `plans/important-updates.md`; decided 2026-12-11). A release users must not miss, such as one with a new bundled Google key, carries a hidden line in its release notes: `<!-- transpop-important-below: 1.1 -->`, meaning running versions below 1.1 should update. GitHub doesn't render the comment; the app reads it from `body` in the same `/releases/latest` answer (`ReleaseParser.importantBelow(in:)`). A missing or malformed line means an ordinary release; with several lines the highest version wins. The line names who needs the update rather than flagging one release, because the app only sees the latest release: **later releases copy the line**, so a version that missed the important release (1.1 superseded by an ordinary 1.2 before it checked) still gets the badge from 1.2, and versions at or above 1.1 don't. Add the line to the release notes before `gh release create`, and carry the highest one forward in every later release.
- The menu bar icon shows a badge (a solid 7 pt circle with an up arrow cut out, in a round notch on the popup's top-right corner; the icon is 20 pt wide while it shows) while the menu offers the update (known, not skipped), the running version is below the line's version, automatic checks are on, and the badge hasn't been seen for that version. Its accessibility description and tooltip are "TransPop, update available".
- **Seen** = the menu opened (`menuWillOpen`), whether or not the update item is clicked; stored as `updates.importantSeen`, so a relaunch doesn't bring it back. Once per version: a newer important version shows it again. A manual check that finds it counts as seen (it is on screen in Settings already).
- The menu item is the usual "TransPop ‹version› is available" with its "Update in Settings" chip, and Settings shows the update as usual: the word "important" appears nowhere in the app (the user's call); the badge is the only difference. Nothing installs without Update Now, and the signature check still decides, so someone who could edit the notes can only make the badge appear.


1. Download the disk image into `~/Library/Caches/local.transpop.TransPop/Updates/<uuid>/`, with progress and Cancel; the size must match the asset's.
2. `hdiutil attach -nobrowse -readonly -noautoopen -mountrandom`; `ditto` `TransPop.app` into a replacement folder on the same volume as the installed app (`.itemReplacementDirectory`); detach.
3. Verify the copy: `SecStaticCodeCheckValidity` with `kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode` against the release requirement (`UpdateVerifier.requirement`, checked against `CERTIFICATE_SHA1` in `scripts/make-dmg.sh` by a unit test), then the bundle ID, the version the release names, and higher than the running one. Someone who could change the release files still can't sign with the certificate's key.
4. `FileManager.replaceItemAt` (atomic swap; Cancel is offered until here), then `/bin/sh` waits for this process to exit and `open`s the new app, and the app quits, so hotkeys and the menu bar item are never registered twice.
5. The work folder is removed after every attempt and at launch. Any failure: "Couldn't install the update (‹reason›)." with **Download ↗**; nothing was replaced.

**Download ↗ instead of Update Now** when the app can't replace itself: it runs translocated (opened from the disk image or Downloads with quarantine; Settings says to move it to Applications), the user can't write the app or its folder (no authorization prompt, no privileged helper), or it is a debug build (signed by the developer).

**Why no Gatekeeper prompt.** "Open Anyway" comes from the quarantine attribute browsers add. TransPop isn't sandboxed and doesn't set `LSFileQuarantineEnabled`, so its own download has none, and the updated app opens like the installed one. Users pass Gatekeeper once, on the first manual install.

**Privacy.** About once a week (unless turned off), at most once a week after Google rejects the bundled key (unless turned off), and on Check for Updates, one request to `api.github.com`: GitHub sees the IP and the app version in `User-Agent`; no ID, settings or text. The disk image comes from GitHub's release storage, only after Update Now.

Measured (2026-12-05, M4, macOS 27, `--selftest-update-install` and `--selftest-update-now`): a 0.9 disk image built and signed like `make-dmg.sh` installed over a copy of 0.4.1 (copy 3 ms, verify 13 ms); a Release copy of this code at 0.4.0 found 0.4.1 on GitHub, downloaded it (1.8 MB), verified, replaced itself and relaunched as 0.4.1, with no quarantine attribute on the result and the work folder gone. Ad hoc signed, Apple-signed and tampered apps are refused (unit tests).

### 11. Sensitive text

Before text leaves the Mac (Google, or a custom LLM), TransPop checks it on the Mac. When it finds a key, a password or a card number, it **sends nothing** and asks in the popup (plan 6).

**What is found** (`TransPop/Privacy/SensitiveTextDetector.swift`, the only place that decides): plain patterns and checksums, no model.

- **Formats services publish**: one table of 39 rows, each naming its service ("a GitLab token"): AWS, GitHub, GitLab, Slack, Stripe, Google (API keys, OAuth), npm, PyPI, Hugging Face, Docker, SendGrid, Shopify, Notion, Groq, Twilio, DigitalOcean, Atlassian, Linear, Postman, Mailgun, Square, Databricks, Supabase, Telegram bots, Replicate, Mapbox, Doppler, Vault, Terraform Cloud, Pulumi, New Relic, Sentry, age, `sk-` keys (OpenAI, Anthropic and others; upper case and a digit required, so SSH key type names such as `sk-ecdsa-…@openssh.com` aren't keys), JSON Web Tokens. Fixed data: when a service adds or changes a format, update its row in `tokenFormats` and its sample in `SensitiveTextDetectorTests.tokenSamples` (a test checks that every row has one).
- **Shapes not tied to a service**: private key blocks (PEM, OpenSSH, PGP; to the END line or the end of the text), `Authorization: Basic|Bearer …`, the password in `mongodb://`, `mongodb+srv://`, `mysql://`, `postgres://`, `postgresql://` connection strings. A header or connection string value must look real: 6+ characters of two kinds, not a template (`${…}`, `$VAR`, `{{…}}`, `%s`, `<…>`), a mask (`•`, `…`, `***`), a member or dotted name or a bare identifier; brackets are syntax (`[user[:password]@]host`).
- **Card numbers**: 13–19 digits (single spaces or dashes, one kind), first digit 2–6, Luhn check. Brand prefixes and lengths aren't checked (decided 2026-12-09); a 13–19-digit order number starting with 2–6 passes about one time in ten.
- **IBANs**: country code, check digits, 15–34 characters, mod 97.
- **Concealed copies**: when the grab copied the text (Edit → Copy or ⌘C) and the copy carried `org.nspasteboard.ConcealedType` (password managers set it), the whole text is a password.
- **Not found, by decision (2026-12-09)**: values after words such as "password:", "api_key =", "mật khẩu là" (built, measured, dropped by the user: text sent for translation rarely holds them), random-looking strings without a format (a hex key can't be told from a commit hash: settings quiet enough for ordinary docs missed over a third of random passwords and every hex key), email addresses and phone numbers, text sensitive by its meaning.
- **Measured** (2026-12-09, `--selftest-sensitive-file`): 1 alarm in 7,124 paragraphs of this repo's docs, commits and code and 21 man pages about passwords and tokens (a real test card number in a comment); 210/210 generated headers and connection strings. Time: 3.4 ms for 20,000 characters (debug build), ~40 µs for a sentence, off the main thread. Token patterns run one by one (one joined pattern was 14 times slower); the connection string scan starts at `://`.

**When it asks.** Translation with Google asks; Apple as the engine runs on the Mac without asking (and never falls back to Google). Fix grammar and Polish ask only with a custom LLM. Every path meets in `AppDelegate.translate` / `rewrite`: ⌥D, the action menu, Translate to…, the menu bar items, ⌥⇧D and the actions on text read from a screen area. Settings → Privacy → "Ask before translating sensitive text online" (on) turns the check off.

**The warning** (`PopupState.sensitive`, `SensitivePromptView`): a white lock on a solid orange circle (a light tint vanished into the popup's gray material), the finding in bold ("Looks like an API key", or several: "Looks like a card number and an AWS key"), "Nothing has been sent yet." under it, and an excerpt in a small monospaced box: the finding's line, at most 24 characters each side (about one line), cut at spaces, the secret shown as its first and last characters (at most a quarter, at most 4 each), a private key as its first line, a password as `••••••••`. A divider and "Choose what to do" set the choices apart (on the popup's material the warning and the choices had the same weight and color). Then three choices, one key each:

| Key | Translation | Fix grammar / Polish (custom LLM) |
|---|---|---|
| ↩ (where the highlight starts) | Translate on this Mac (Apple) | Fix grammar / Polish on this Mac (Apple Intelligence); without it, "Fix spelling only on this Mac" |
| ⌘↩ | Hide it and translate with Google | Hide it and fix grammar / polish with ‹LLM host› |
| ⇧⌘↩ | Translate with Google anyway | Fix grammar / Polish with ‹LLM host› anyway |

- A choice that can't run is dimmed with a short reason right under it: "Apple can't translate ‹English → Khmer›", "Apple Intelligence isn't available" (Polish), "The whole text is the ‹card number›" (nothing left to hide around). Titles stay on one line; a long host is shortened in the middle.
- ↑ ↓ and the pointer (only when it moves, as in the action menu) move the highlight over the choices that can run; Return runs the highlighted one, and ↩ is shown on that row; ⌘↩ and ⇧⌘↩ run theirs while another choice is highlighted, and are shown only then (the highlighted choice shows ↩ and only Return runs it; "on this Mac" has no key of its own). The highlight starts on "on this Mac" when it can run, else on nothing, so Return never sends text unless the user moved there.
- Gray text in the warning (and a rewrite result's change count) uses the system's secondary and tertiary label colors resolved to plain RGB (`PopupGray`): SwiftUI's `.secondary` is drawn vibrant on the popup's material and came out nearly black over dark windows (seen live 2026-12-09). The reason under a dimmed choice is as dim as the choice.
- Esc closes; ⌫ goes back when there is a page to return to; ⌘C copies nothing. No remembered choice: every flagged text asks again.
- Text selected in the popup is checked like any other (plan 16). Two cases count as a password whatever they look like, since a piece of a secret may not look like one: text selected on a page that came from a concealed copy, and a selection that cuts through a part that wasn't sent. A part taken whole counts so only when the check no longer recognizes it.
- A failed choice shows the warning again with a white warning sign on a solid red circle, the reason as the title, what happened to the text under it ("Nothing was sent. …", "The API key was never sent."), and the other choices.

**Flagged text afterwards** (`TranslationService.translateFlagged`, `RewriteRoute`): no cache, no fallback, no Google dictionary request (Apple), no dictionary view. The result has a small gray row under the footer, on the left like the buttons: "Processed by Apple Translation on this Mac", "Processed by Apple Intelligence on this Mac", "Spelling checked on this Mac", "Processed by Google · API key hidden", "Processed by ‹LLM host›". Other popups are unchanged.

**Hide it and send** (`SensitiveTextMask`): each finding becomes `[[1]]`, `[[2]]`, …; the answer must hold each exactly once, then the originals go back in one pass and are marked with a light gray background (Copy and Replace use the restored text). Otherwise the warning says the hidden part couldn't be put back; nothing is guessed. `[[n]]` was measured: Google kept it in 38/38 sentences across en → vi, ja, zh-CN, fr and vi → en (`#n#` 35/38). A custom LLM is told to keep placeholders and answers that drop or repeat one are rejected (`PlaceholderKeepingTask`); not measured against a real LLM yet.

Debug checks: `--selftest-sensitive "<text>"`, `--selftest-sensitive-file <path>`, `--selftest-popup-sensitive <case> --snapshot <png>`, `--selftest-sensitive-flow on-mac|hide|anyway "<text>"`.

### 12. Live translation of a screen area

Made for video subtitles (plan 10, `plans/live-area-translation.md`, 2026-12-13): the user draws an area once, and every text that appears in it is read and translated in a box over it, until stopped. Code: `TransPop/LiveArea/`.

**Flow.** Menu bar → "Live translate screen area…" → Screen Recording check (as ⌥⇧D) → the ⌥⇧D overlay → drag → activation goes straight back to the video's app (live translation never keeps the keyboard) → the area's frame shows → capture starts. The item reads "Stop live translation" while it runs. One live area at a time. The languages Vision reads come from "Translate from" when it starts; a language Vision can't read stops it before the overlay, in a popup with "Open Settings" ("Text in Greek can't be read from the screen. Set “Translate from” to Detect language or another language."). "Detect language" can misread short lines (Google took "americano" alone for Portuguese, 2026-12-11), so the README suggests choosing the video's language.

**Capture** (`LiveAreaStream`): an `SCStream` on the area (`sourceRect`, display pixel scale, no cursor, BGRA, queue depth 3) at **3 frames a second**. Frames go through an `AsyncStream` that keeps only the newest one, so frames are dropped rather than queued while one is being read. Frames ScreenCaptureKit marks `.idle` (unchanged, e.g. a paused video) aren't delivered. Moving or resizing the area updates the stream's configuration when the mouse is released.
- **Never read our own translation.** The filter excludes TransPop's application, which also leaves out its windows opened later (the box). But ScreenCaptureKit lists TransPop only while it has a window on screen (measured 2026-12-13: with none, nothing was excluded and a TransPop window over the area was read back). So the frame is shown first, the session waits until the window server reports it visible (`NSWindow.waitUntilVisible()`, occlusion state, ~30 ms; ordering it front isn't enough), and only then builds the filter. If TransPop still isn't listed, the stream refuses to start.

**Reading** (`TextRecognizer.readLines`): Vision `RecognizeTextRequest`, `.accurate`, language correction on; lines top to bottom with their heights. As exact as `RecognizeDocumentsRequest` on subtitles at the same cost, and it gives line heights for the text size; `.fast` misread 6 of 8 subtitles over moving video. Waits for `ModelWarmUp` first; meanwhile the box says "Preparing text recognition…".

**When the text changed** (`RollingText`, plan 14; `LiveTextTracker` is the rule for ordinary subtitles, kept as the reference its tests and self-tests compare with): in a video every frame differs, so the text is compared, not the image. A new text, or no text, must read the same on **2 frames in a row** (skips subtitles caught fading, and single misreads). The comparison ignores case, whitespace and punctuation. No text → the box hides. Only the newest text counts: a translation still running when the text changes is cancelled, and a late one is dropped. ScreenCaptureKit delivers no frame while the picture stands still, so after two frame intervals without one the last lines are taken again (not read again) until they can't change anything; otherwise a subtitle over a still picture would wait for its second frame.

**Rolling subtitles** (plan 14, 2026-12-25; automatic captions: a word added every half second, the top line going as the box rolls up). Recognized by itself, no setting: a read that continues the text on screen with more words. The reads are stitched into one running text, cut into sentences. **A sentence is translated while it is being written**, again at every 4 new words (`LiveTextFollower.draftStep`; one translation at a time), and a last time when it has ended, 0.3 s after its last word appears; then it doesn't change any more. The last two words of an unfinished translation are held back, since they change the most. (The first version waited for the end of each sentence: the user found that too slow to read along, 2026-12-26.)
- **Matching:** a read can only continue the text from the start of one of its lines (the box rolls by whole lines). Rolling text may differ in up to 20 % of the overlap's characters, since the top line is cut off and misread while it moves (16 % was the most seen); ordinary text must match exactly ("Where are you going?" / "Where are we going?"). Each word counts once read twice. In an area of one line, a full line is replaced by the next and the sentence goes on.
- **Sentences end** at . ? ! … (and their Chinese, Japanese, Arabic and Hindi forms) and at a speaker mark (">>", dropped from the text). The system's sentence tokenizer tells a full stop from an abbreviation ("Mr."). **Without punctuation**, a sentence is cut at a pause of 1 s or at 16 words; text that shows punctuation gets twice that (2 s, 32 words), so a sentence that never ends still gets translated. The values come from one recording and made videos; real captions without punctuation haven't been measured.
- **Staying in rolling:** once words were added more than once, the next text is taken as rolling too, also after a silence without captions, until a text is replaced without having grown.
- **Measured** (2026-12-26, Apple, English into Vietnamese, the user's recording and made videos at 170 and 260 words a minute, replayed in real time with `--selftest-live-video … --follow`): the first words of a long sentence show 1.5–2.5 s after it begins; 89–96 % of the words shown stay in place at each change; a line had been there at least 4.3 s when it scrolled away. Other languages, whose word order differs more, weren't measured.
- **Requests:** about 3–4 a sentence, with Google too (accepted by the user, with the higher risk of being limited). Unfinished sentences aren't cached, and their errors aren't shown: the finished sentence says what is wrong. With the sensitive text check on and Google, numbers at the end of an unfinished sentence are kept back, since the first groups of a card number aren't recognized as one.
- Stitching costs ~0.9 ms a frame (debug build), next to 110–150 ms for reading it.
- What decides the box's content is `LiveTextFollower` (no window, unit tested); `LiveAreaSession` owns the windows and the capture.

**Translation**: `TextPreprocessor` → `TranslationService` with `AppSettings.livePreferences` (Settings → Live translation → Live translation engine) and the cache (subtitles repeat). Dictionary data isn't asked for. With the sensitive text check on, flagged text goes the "Hide it and send" way without asking (nobody watches a prompt during a video; decided 2026-12-13): the flagged parts are replaced by placeholders, the rest is translated by the live engine alone (no cache, no fallback, `translateFlagged`) and the parts are put back. If the engine drops or repeats a placeholder, the box shows the original instead. With Apple (nothing leaves the Mac) the text isn't hidden, only kept out of the cache; text that is nothing but flagged parts isn't sent and the box hides. The check takes ~30 µs a line and runs once per new text, so it costs no speed. Errors show in gray in the box; the run goes on. With "Detect language", a line whose language Apple can't translate here says which: "Apple can't translate Greek → Vietnamese on this Mac." (no buttons in the box during a run; decided 2026-12-21). Nothing is sent and nothing downloads.

**Engine check before drawing** (plan 13, `LiveReadiness`, decided 2026-12-21). Live translation never switches engines on its own: when the live engine is Apple, the start checks Apple's status for From → Into (for "Detect language", whether any installed pair translates into "Translate into"); ~12 ms, remembered for the session, and an answer other than installed is checked again, since the user may have added the languages since. Ready → the overlay at once, as before. Otherwise TransPop's popup at the pointer (not a macOS alert, which would take the focus from the video's app), `LiveEnginePromptView`: an orange warning, "Apple can't translate Japanese → Vietnamese on this Mac yet." (or "Apple can't translate Khmer → Vietnamese." when Apple doesn't translate the pair), what each choice does, and **Get Languages…** (only when Apple supports the pair: opens System Settings → Translation Languages; TransPop never downloads them, and the next start checks again), **Use Google This Time** (this run only, not remembered), **Cancel**. The buttons stack full width when they don't fit one row (`ViewThatFits`), as in macOS alerts with three buttons. This replaced plan 10's silent switch to the Translation engine.

**The area's frame** (`LiveAreaFrame`, sizes in `LiveAreaGeometry`): a thin 2 pt outline just outside the area, so it never covers the text read: black 85 % with a 0.5 pt light hairline next to the area, so it shows on black letterbox bars too. White 10 pt corner marks on it, and a 12.6 pt round × just off the top-right corner. Made thin on 2026-12-13 (it was a 6 pt band with an 18 pt ×): the user found it distracting.
- Only an 8 pt band centered on the outline (4 pt either side of its middle, so a pointer on the line or just inside or outside it grabs it; found 2026-12-13, when a band only outside the line missed a pointer on it) and the button take the mouse: the window server passes clicks on a window's fully transparent pixels through, so pause, seek and the player's controls inside the area keep working. `ignoresMouseEvents` is left unset (setting it either way turns that off).
- The band beyond the visible outline is filled with 2 % black (the box's resize strips too): invisible on video, but not fully transparent, so it still takes the mouse. This relies on the window server hit-testing by alpha (any non-zero alpha counts), which is long-standing behavior but not documented; if it changed, only the 2 pt outline could be grabbed. Accepted as the cost of a thin frame (the alternative, a global mouse monitor switching `ignoresMouseEvents`, would see every mouse move on the Mac).
- Corners (18 pt along each edge) resize, the opposite corner fixed; edges move. The area stays on its display (the stream captures one) and is at least 36 × 36 pt, so the corner zones don't overlap; a smaller drawn area grows around its center.
- The frame window is above the box, so its band and button can always be grabbed: the box starts on the area, as wide as it, and grows taller, so a frame below it could end up fully covered, and the area couldn't be moved or resized until the box was dragged away. But the outline and its corner marks aren't drawn where the box is (`coveredRect`), so no line crosses the translation (asked for by the user 2026-12-26); they show there only while the pointer is on the outline or drags it. The × is always drawn, also over the box: it stops the run.

**Dark fill** (`LiveAreaFill`, Settings → Live translation → Dark background, on by default; added 2026-12-13): a black window over the inside of the area, below the box and the frame (order: fill, box, frame), so the original under the translation doesn't show. Capture leaves TransPop's windows out, so the text under it is still read. How dark it is comes from Settings → Transparency (solid black by default), as the window's `alphaValue`. A run follows both settings (`Observations`), so moving the slider shows at once.
- While the pointer is over the area or its band, the fill clears (`alphaValue` 0) and passes the mouse through (`ignoresMouseEvents`), so the user can line the area up and use the video's controls; it darkens again once the pointer leaves.
- Knowing where the pointer is: over the dark fill, the frame's band and the box, their own mouse-moved events report it. Over the cleared fill the video's app gets the events, so while the pointer is near, a global monitor for mouse moves and drags (`NSEvent.addGlobalMonitorForEvents`; mouse events need no permission) watches for it to leave, and is removed as soon as it does. Nothing watches the pointer while it is elsewhere.

**The translation box** (`LiveTranslationBox`): white text, centered, on a solid near-black rounded rectangle (white 0.08, 6 pt corners), the same in light and dark mode; no material, so the popup's color rules don't apply. With "Translation and original", the original is above in gray. **With rolling subtitles** it shows up to 4 lines of translation, left-aligned (centered, every new word would move the line), each sentence on lines of its own. It grows to 4 lines and then lines move up only when a new one needs the room; a line that has scrolled away doesn't come back, and the box doesn't shrink, when the last translation gets shorter (`LiveBoxScroll`). The original shows only with "Translation and original" (decided by the user 2026-12-26): in gray above each sentence's translation, also while the sentence is being written, with up to 8 lines in all. The text size stays while text rolls. Once the captions are gone the last sentences stay 3 s, to be read. Anchored at its top-left corner: it starts at the area's top-left corner, as wide as the area, and grows down with the text, moving up just enough to stay on screen (the anchor is kept). Dragging inside moves it; dragging within 4 pt either side of its left or right side changes the width, down to the longest word. Its window is 11 pt larger than the box on every side (transparent, clicks pass through) so the ↔ sign can sit centered on the side; the strips outside the sides are filled with 2 % black to take the mouse. Text size: the lines' median height in points, within 13–40 pt. It doesn't take part in what is read (left out of capture), and moving it changes nothing that is read. Nothing is saved between runs.

**Pointer and focus.** macOS lets only the active app change the pointer, and TransPop stays inactive so the video's app keeps the keyboard (Space, arrows); cursor rects and `NSCursor.set()` from TransPop do nothing then (checked live 2026-12-13). So hovering draws the hint itself: over an edge the outline turns white and a small dark disc with four arrows sits centered on the outline right where the pointer is, following it along the edge; over a corner a diagonal arrow sits centered on the outline's corner, so the pointer looks like it presses the sign (the frame window has 11 pt of transparent room around the band for it); over × it brightens; in the box, four arrows under the pointer, and ↔ centered on the side being hovered. During a drag TransPop activates (`LiveDragFocus`) so the real pointer shows the move or resize, and gives activation back on release. Rejected: activating on hover (the video's app would flip inactive whenever the pointer crosses the band, and a key press could reach TransPop). Mouse-moved events arrive only while the pointer is over TransPop's windows; the frame redraws when the part under the pointer changes or the sign moves.

**Stopping**: ×, "Stop live translation", quitting. It stops by itself when the stream stops (display gone, Screen Recording turned off) and says why in the popup ("Screen Recording needed" for the permission). The menu bar icon then loses its badge.

**Measured** (2026-12-13, MacBook Air M4, 940 × 120 pt strip, test video drawn by another process; details in the plan's "M0 results"):

| Frames a second | CPU (one core) | Translation shown after the subtitle starts | Subtitles read |
|---|---|---|---|
| 1 | ~10 % | ~2 s | short ones missed |
| 2 | ~16–20 % | ~1–1.2 s | all |
| **3 (used)** | **~21 %** | **~0.8 s** | **all** |
| 4 | ~28 % | ~0.6–0.7 s | all |

Capture alone costs ~0.1 %; reading is the whole cost (~110–150 ms a frame). Half the pixels saved almost nothing. A paused video costs almost nothing (unchanged frames aren't read). Memory while running ~100–160 MB (Vision's models). After stopping it usually falls back to ~45 MB within 2 s; once, after a heavier run (peak 369 MB), it stayed at 104 MB with ~36 MB in use, the rest freed pages the allocator kept, so stopping now also asks malloc to return free pages (`MemoryRelief`, `malloc_zone_pressure_relief`). Measured again after that: 88 MB stayed with ~22 MB in use (peak 359 MB), since pages that still hold a few live blocks can't be returned. Kept as harmless (it touches no live data). Repeated runs don't pile up: six 30 s runs in one process left 44, 46, 48, 49, 49 MB five seconds after each stop (`--selftest-live-start … --stop-after 30 --runs 6`, 2026-12-13), and an idle TransPop's heap didn't grow over 90 s. What stays after a run follows how high that run peaked. Ways to go further, not done: reading frames at 1× (a quarter of the pixels; M0 found the same accuracy), or reading and translating in a helper process that exits when live translation stops. Idle (not running) TransPop uses 0 % CPU (checked 2026-12-13 over 30 s: no work, 2 wake-ups). Google answered in 75–130 ms. Battery not measured (needs `sudo powermetrics`); estimated 0.5–1 W, a few percent of the battery over a 2-hour film.

**Limitations**
- Videos with copy protection (DRM) capture as black, so there is nothing to read: many paid streaming services, especially in the system browser or their own apps. Works with unprotected video (sites without DRM, local files, games, calls, livestreams). Which services capture black hasn't been checked yet.
- The area doesn't follow a moving window, and stays on one display.
- OCR limits as for ⌥⇧D (Vietnamese horn letters, languages Vision can't read).
- Privacy: while it runs, every new text in the area goes to the chosen engine (Google: one request per subtitle, about 3–4 per sentence of rolling ones; Apple: none). The menu bar badge is the visible sign. Frames live in memory only and are released after reading.

## Google `translate-pa` endpoint (unofficial, tested)

Plan 7 (`plans/google-translate-pa.md`). Google's own Translate browser extension (version 2.0.18, read 2026-12-09) doesn't call gtx: its selection bubble calls `translate-pa.googleapis.com/v1/translate` with `params.client=gtx` and a key written into its scripts (`getApiKey()`). That endpoint serves a newer model than the key-less endpoints: gtx (`translate.google.com` and `translate.googleapis.com`) and `clients5.google.com/translate_a/t?client=dict-chrome-ex` all report `en_vi_2023q1` and translate alike.

| Text (en → vi, 2026-12-09) | gtx | `translate-pa` |
|---|---|---|
| Apple company | công ty táo | Công ty Apple |
| I'm going to run the numbers again before we ship it. | Tôi sẽ chạy lại các con số trước khi chúng tôi gửi nó. | Tôi sẽ tính toán lại một lần nữa trước khi giao hàng. |
| Mercury | Thủy ngân | Sao Thủy |
| Windows | cửa sổ | Windows |

**Decision (2026-12-09/10, the user's call):** the Google engine calls `translate-pa` with the extension's key and falls back to gtx. The key is Google's, issued to its extension; using it from another client is outside the terms of any public API, and Google can change, restrict or block it at any time. It lives in `BundledKeys.googleTranslateExtension`, the one place in the repository for keys written into the code, with notes on its source and how to update it. The repository is public, so the key is too.

```
POST https://translate-pa.googleapis.com/v1/translate
X-HTTP-Method-Override: GET
X-Goog-Api-Key: <key>
Content-Type: application/x-www-form-urlencoded;charset=UTF-8

params.client=gtx&query.source_language=auto&query.target_language=vi&data_types=TRANSLATION&query.text=<percent-encoded text>
```

- **Method:** the extension sends a GET with the text and the key in the URL. A form POST gets 400; a POST with `X-HTTP-Method-Override: GET` (how Google APIs take a GET whose URL would be too long) works, so the text stays out of the URL as with gtx (tested with 4,500 characters) and the key goes in a header. Values are percent-encoded like gtx's `q` (`GoogleHTTP.formEncode`).
- **Answer:** keyed JSON (the extension asks for `application/json+protobuf`; without that header the answer is `{"translation": "…", "sourceLanguage": "en", …}`).
- **Dictionary data** (every translation except live translation, flagged text and text sent in pieces) adds `query.display_language=<target>` (part-of-speech labels in the target language, as gtx's `hl`) and `data_types` `BILINGUAL_DICTIONARY_FULL`, `MONOLINGUAL_DEFINITIONS`, `EXAMPLE_SENTENCES_SOURCE` (without it the definitions have no examples) and `ROMANIZATION_SOURCE`, answered as `bilingualDictionary[].entry[].word/reverseTranslation`, `definitions[].entry[].gloss/example` and `sourceTransliteration`. For "run", "hello", "Floor", "Mercury" (en → vi), "bank" (en → ja) and "chạy" (vi → en) the dictionary data was the same as gtx's, entry for entry and in the same order. As with gtx, a capitalized word has no phonetics: the engine asks the same endpoint once more for the lowercase word with `ROMANIZATION_SOURCE` only.
- **Language codes** are gtx's (`zh-CN`, `zh-TW`, `iw`, `tl`, `no`, `auto` tested).
- **Line breaks:** the endpoint sometimes turns a single line break after a sentence into a blank line ("1. Open the app.\n2. Press the key." comes back with "\n\n" between the items; gtx keeps "\n"). After the preprocessor, single breaks are left only before list items. When the translation has as many lines as the source, it gets the source's breaks back, as gtx gives them; otherwise it stays as it came.
- **Fallback to gtx** (always on, not tied to the fallback switch, not shown in the popup; both endpoints are the one Google engine): HTTP 429, other HTTP errors, an unexpected answer, or a network error other than offline or timeout. Offline and timeout are not retried on gtx (it would wait and fail the same way). When gtx fails too, its error is shown (the last attempt), and the engine fallback to Apple applies as for any Google failure.
- **Rejected key** (HTTP 401/403, or 400 naming the key, e.g. `API_KEY_INVALID`): gtx answers, and the engine uses gtx alone for a week or until TransPop restarts (`GoogleEndpointState`, in memory only), then tries `translate-pa` again. The first rejection also starts an update check, at most once a week (see "10. Updates" → "When"). The key isn't read at runtime (decided 2026-12-10): the next release carries a new one, taken by hand from the extension (steps in `BundledKeys`).
- **Timing** (in the app, TLS 1.2, 2026-12-10): `translate-pa` 199–230 ms per translation or word, gtx 174–230 ms. Over 24 repeated curl requests, two took 1.3 and 2.7 s, and one request in the app got HTTP 502 and was answered by gtx. The TLS 1.2 cap applies to both (shared session); `translate-pa` answers TLS 1.2 and 1.3.
- Text the sensitive text check flagged goes the same way when the user sends it to Google.
- Not used: translate.google.com's `batchexecute` RPC `MkEWBc` (the newer model only with the page's session); Google's website translate widget key, which works only on `/v1/translateHtml` (HTML in and out, no dictionary data); see plan 7 → "Future work".

## Google `gtx` endpoint (unofficial, tested)

The Google engine's fallback when `translate-pa` fails (see above).


```
POST https://translate.google.com/translate_a/single
     ?client=gtx&sl=auto&tl=vi&dt=t&dj=1&ie=UTF-8&oe=UTF-8
Content-Type: application/x-www-form-urlencoded;charset=UTF-8

q=<percent-encoded text>
```

The text goes in the POST body (tested with 12,000 characters), so long selections never hit URL length limits. All other parameters stay in the query string.

Send a browser-like `User-Agent` header.

| Param | Meaning |
|---|---|
| `client=gtx` | required, no API key |
| `sl` | source language (`en` or `auto`) |
| `tl` | target language (`vi` / `en`) |
| `dt=t` | include translation |
| `dt=bd` | other translations + back-translations (only when dictionary data is asked for) |
| `dt=md` | English definitions with one example each (same) |
| `dt=ex` | example sentences (same) |
| `dt=rm` | phonetics / transliteration (`sentences[].src_translit`) |
| `hl` | UI language of the labels; TransPop sends the target language, so part-of-speech labels match it ("danh từ" for `vi`, "名詞" for `ja`) |
| `dj=1` | return a keyed JSON object instead of nested arrays |
| `ie=UTF-8` | input encoding |
| `q` | text to translate |

**Encoding pitfall:** form decoding turns `+` into a space ("C++" → "C  "). Percent-encode `q` manually, allowing only ASCII alphanumerics plus `-._~` (so `+` → `%2B`, `&` → `%26`).

Test:

```bash
curl -s -A "Mozilla/5.0" "https://translate.google.com/translate_a/single?client=gtx&sl=auto&tl=vi&dt=t&dj=1&ie=UTF-8&q=C%2B%2B%20is%20fast.%20Hello%20world."
```

### Response with `dj=1` (actual, trimmed)

```json
{
  "sentences": [
    { "trans": "C++ rất nhanh. ", "orig": "C++ is fast. ", "backend": 3 },
    { "trans": "Xin chào thế giới.", "orig": "Hello world.", "backend": 3 }
  ],
  "src": "en",
  "confidence": 0.987
}
```

Single word, `dt=t&dt=bd&dt=md&dt=ex&dt=rm&hl=vi&q=hello` (labels in Vietnamese because of `hl=vi`) (actual, trimmed):

```json
{
  "sentences": [{ "trans": "Xin chào", "orig": "hello" }, { "src_translit": "həˈlō" }],
  "dict": [{
    "pos": "danh từ",
    "terms": ["câu chào", "chào", "tiếng chào"],
    "entry": [
      { "word": "câu chào", "reverse_translation": ["hello"] },
      { "word": "tiếng chào", "reverse_translation": ["hello", "salaam"] }
    ]
  }],
  "definitions": [
    { "pos": "thán từ", "entry": [{ "gloss": "used as a greeting or to begin a phone conversation.", "example": "hello there, Katie!" }] },
    { "pos": "động từ", "entry": [{ "gloss": "say or shout “hello”; greet someone.", "example": "I pressed the phone button and helloed" }] }
  ],
  "examples": { "example": [{ "text": "<b>hello</b> there, Katie!" }] },
  "src": "en"
}
```

Note: `sentences` can contain a non-translation element (`src_translit`), so skip entries without `trans` when joining.

Shorter, with `dt=bd` and `q=run`:

```json
{
  "sentences": [{ "trans": "chạy", "orig": "run" }],
  "dict": [{ "pos": "verb", "terms": ["chạy", "chảy", "điều khiển", "..."], "entry": [ ... ] }],
  "src": "en"
}
```

Full translation = concatenate `sentences[].trans` (skipping entries without it). Detected source = `src`. Phonetics = the `src_translit` element. Other translations = `dict[].pos` + `dict[].entry[].word` / `reverse_translation`. Definitions = `definitions[].pos` + `entry[].gloss` / `example`.

```swift
struct GtxResponse: Decodable {
    struct Sentence: Decodable { let trans: String?; let orig: String?; let src_translit: String? }
    struct Dict: Decodable {
        struct Entry: Decodable { let word: String; let reverse_translation: [String]? }
        let pos: String
        let entry: [Entry]?
    }
    struct Definition: Decodable {
        struct Entry: Decodable { let gloss: String; let example: String? }
        let pos: String
        let entry: [Entry]
    }
    let sentences: [Sentence]?
    let dict: [Dict]?
    let definitions: [Definition]?
    let src: String?
}
```

Use `Decodable` with optional fields; if `sentences` is missing or decoding fails, surface "Unexpected response from Google" in the popup.

### Limits (undocumented)

- **TLS 1.3 from app bundles is blocked.** On macOS 27 (tested 2026-11-29), any request to the gtx endpoint from a process inside a `.app` bundle over TLS 1.3 gets HTTP 429 with Google's "unusual traffic" page, while the byte-identical request from a command-line tool (same IP, same headers) or from the app over TLS 1.2 gets 200. The session is therefore capped at TLS 1.2 (`tlsMaximumSupportedProtocolVersion = .TLSv12`). If Google starts blocking that too, the other engine takes over (see "Engines").
  - Cause (found 2026-12-09): App Transport Security. Inside a `.app`, URLSession leaves seven cipher suites without forward secrecy out of the TLS ClientHello (RSA key exchange and 3DES suites), so an app's TLS fingerprint differs from a command-line tool's (JA4 `t13d1313h2_…` against `t13d2013h2_…`); a test app with ATS relaxed sent exactly the command-line fingerprint. The HTTP/2 fingerprint is the same for both. Google's filter blocked the app fingerprint over TLS 1.3 on 2026-11-29.
  - Rechecked 2026-12-09 on macOS 27: TLS 1.3 from TransPop with the cap removed, and from a test app launched with `open`, got 200 (2 and 2 requests). The filter changes over time and isn't documented.
  - 2026-12-10: gtx answered **curl** over TLS 1.3 with 429 and over TLS 1.2 with 200, so the filter now hits command-line tools too.
  - Kept at TLS 1.2 (decided 2026-12-09). TLS 1.3 would save about 35 ms per new connection (handshake 43–51 ms against 66–122 ms, 5 runs each; a whole translation takes ~170–190 ms) and would add the post-quantum key exchange (X25519MLKEM768). TLS 1.2 here still negotiates ECDHE with AES-GCM (forward secrecy). If the block came back, Google translations would stop and the other engine would answer, which costs more than the 35 ms. Retrying over TLS 1.2 after a 429 was not chosen: it works around a filter we can't see. Relaxing ATS to copy the command-line fingerprint was not chosen either: it weakens the app's TLS to imitate another client.

- Per-IP rate limit: bursts get `429` or a captcha page (HTML instead of JSON); clears after a while → the other engine takes over (see "Engines").
- The preprocessor caps text at 20,000 characters; longer selections are sent in pieces of ≤ 4,500 characters.
- Google can change the format or block it at any time → defensive parsing, clear error messages.
- Outside the official API's ToS → personal use only.
- Not used: `client=webapp` requires a `tk` signature computed by Google's web JS and a periodically refreshed `TKK` value, which is fragile. `gtx` with `dt=bd&dt=md&dt=ex&dt=rm` already returns the same word data (tested).

## Release signing

Decision (2026-12-01, replaces "releases are signed ad hoc"): published builds are signed with the project's own **self-signed code-signing certificate "TransPop Signing"**, by `scripts/make-dmg.sh` only.

- Why: macOS keys privacy permissions (Accessibility, Screen Recording) to an app's designated requirement. Ad hoc, that is the hash of the build (`cdhash`), so every update looked like a new app: the switch in System Settings stayed on but didn't apply, and users had to remove TransPop with "−" and grant again. Signed with the certificate, the requirement is `identifier "local.transpop.TransPop" and certificate leaf = H"2cfd3cdefb7909db5d54b88e7a0bbbb1437011e0"`, the same for every release, so permissions carry over.
- Privacy: the certificate's subject is only `CN=TransPop Signing, C=VN`; no Apple ID, team ID, email or name. Gatekeeper treats the app like an ad-hoc one (not notarized; "Open Anyway" once).
- Not an Apple Developer ID: that would need a paid account and puts the developer's name and team ID in every build.
- The script builds ad hoc (no Apple identity can slip in), then re-signs with the certificate, pinned by its SHA-1 (`2CFD3CDEFB7909DB5D54B88E7A0BBBB1437011E0`); it refuses to package if the certificate is missing, another identity or a team ID is present, or the designated requirement differs.
- **No paths from the maintainer's Mac** (2026-12-28, from 1.3). The linker leaves debugging entries in the executable with the full path of every source and object file, so the user name and folders of the Mac that built it. The script removes these entries before signing (`strip -S`) and refuses to package an app in which any file still holds `/Users/`, the home folder or the project's folder. Function names stay, the executable is about 0.9 MB smaller, and the full symbols are kept in `TransPop.app.dSYM` next to the built app for reading crash reports. Check such things on the app's bytes, not with `strings` alone: it leaves this part of the file out.
- The certificate (with its private key) lives in the maintainer's login keychain, valid until 2046. Backup: a password-protected `.p12`, kept outside the repo (`*.p12` is git-ignored). To sign on another Mac, import the `.p12` into the login keychain. If it is ever lost, a new certificate means users grant permissions once more, and the hash in the script must change.
- Verified (2026-12-01, macOS 27): Accessibility granted to one signed build (CDHash `5261c2…`) still applied after installing a different build (`f83cbb…`, changed code) over it; ⌥D worked and Settings showed Granted without touching System Settings.
- Migration: the first release signed this way (after 0.3, which was ad hoc) needs users to grant permissions one last time; its release notes say so.
- The maintainer's daily install uses the same signed app (`build/DerivedData-dmg/.../TransPop.app`), so local updates keep permissions too. Debug builds use the developer's own Apple Development certificate (`Config/Signing.local.xcconfig`) and count as a different app.

## App icon

Decision (2026-12-03): the app icon is the same mark as the landing page logo, so the site and the app look like one product.

- The mark: a selected "A" on a white block above an ink popup that answers in 文, on yellow. It says "translation" (two scripts) and keeps TransPop's idea (the popup right under the selection). Colors: yellow `#FFD84D`, ink `#17181F`, white.
- Both characters are drawn strokes, not font glyphs: the system fonts aren't licensed for a logo, and outlines from a font would be someone else's work.
- Source: `scripts/app-icon.svg`, a full-bleed square; macOS applies its own rounded mask and edge. `swift scripts/make-app-icon.swift` renders it into `TransPop/Assets.xcassets/AppIcon.appiconset` (all sizes plus `Contents.json`); commit the PNGs it writes.
- The app icon shows in Finder, the DMG, System Settings and notifications (the app has no Dock icon).
- Menu bar icon: the same mark in one color, drawn in code (`TransPop/App/MenuBarIcon.swift`) as a template image, so macOS tints it for light, dark and highlighted menu bars and it is sharp at every scale. The "A" above, the popup below with 文 cut out of it (a clear blend mode, so the menu bar shows through). 18 × 16 pt, as tall as the old `character.bubble` symbol, with a 1 pt gap between the A and the popup's pointer (tried without one: the popup looked stuck to the A). To fit, the menu bar version has a slightly smaller A and a tighter popup than the app icon; 文 keeps its size. Strokes 1 pt (A) and 0.95 pt (文). With an important update waiting, a badge sits on the popup's top-right corner (see "10. Updates" → "Important updates"). While live translation runs, the same kind of badge sits on the top-left corner with three level bars cut out of it (see "12. Live translation"); the icon is 2 pt wider for each badge, 22 pt with both.
- Known limitation: on a 1x (non-Retina) display, 文 is about 9 pixels tall and blurs into the popup; the A and the popup still read. Retina displays show both characters clearly.
- Change the mark on the landing branch and here together.

## Other

- Launch at login: `SMAppService.mainApp.register()`.
- Use an Xcode project (app bundle + Info.plist for `LSUIElement`).
- UI work on `@MainActor`; networking with `async/await`.

## Implementation plan

Each milestone ends in something runnable. M1–M4 is the MVP (select → hotkey → popup with translation).

**M0. Project setup**
- Xcode project, macOS app, Swift, deployment target macOS 26 (needed for `TranslationSession(installedSource:target:)`).
- `LSUIElement = YES`, App Sandbox off, signed with a stable "Apple Development" certificate (keeps the Accessibility grant across rebuilds).
- Signing lives in `Config/Signing.xcconfig` (ad-hoc by default, committed) which optionally includes `Config/Signing.local.xcconfig` (git-ignored) with the developer's own `DEVELOPMENT_TEAM`. A template is in `Config/Signing.local.xcconfig.example`. No team ID is committed.
- No Swift packages, CocoaPods or other third-party code (see "Dependency policy").
- Folders: `App/`, `Trigger/`, `TextGrab/`, `Translate/`, `Popup/`, `Settings/`.
- Done when: empty app launches with no Dock icon.

**M1. Menu bar + hotkey**
- `NSStatusItem` with a template SF Symbol; menu: Translate selection (⌥D), Settings… (⌘,), Quit TransPop (⌘Q).
- `HotKeyCenter` + `Shortcut` (in-house); register ⌥D.
- Accessibility check (`AXIsProcessTrustedWithOptions`); "Grant Accessibility access…" item when missing.
- Done when: pressing ⌥D in any app logs an event.

**M2. Grab selected text**
- `TextGrabber` protocol + in-house implementation (files listed under "Own implementation"): AX → menu-bar Copy → simulated ⌘C, with clipboard backup / poll / safe restore.
- Unit tests for `PasteboardGuard` restore rules on a private pasteboard.
- Secure-input check, skip when frontmost app is TransPop.
- Preprocessing: trim, PDF line unwrapping, ~5000-character limit.
- Done when: the hotkey logs the right text in Notes, Safari, Chrome, VS Code, Terminal, Preview (PDF), and the clipboard is unchanged afterwards.
- Status (2026-11-29): Notes (Accessibility, 21 ms), Chrome (menu Copy, 29 ms), Warp (menu Copy, 18 ms), Safari (simulated ⌘C, 183 ms) and the no-selection case all returned the right result, and the clipboard was restored to its state at hotkey time. VS Code and Preview not tested yet.
- Known limitation: apps with copy-on-select (e.g. some terminals) already overwrite the clipboard when the user selects text, before the hotkey. TransPop restores the clipboard to its state at hotkey time, so it cannot bring back what was there before the selection. Expected; no workaround planned.
- Safari (fixed in M8): `NSRunningApplication.processIdentifier` was -1 for Safari, so the app element built from it was invalid (`kAXErrorInvalidUIElement`, 0 menus) and grabbing fell through to simulated ⌘C. Now the grabber falls back to the system-wide focused application (`AXUIElementCreateSystemWide` → `kAXFocusedApplicationAttribute`); Safari then reads the selection and its bounds through Accessibility.

**M3. Google translator**
- `Translator` protocol, `Translation` / `WordInfo` models.
- `GoogleGtxTranslator` (since plan 7 `GtxEndpoint`, inside `GoogleEngine`): `dj=1`, manual `q` encoding, browser User-Agent, 6 s timeout, cancellation, defensive `Decodable`; single-word requests add `dt=bd&dt=md&dt=ex&dt=rm&hl=<target>`.
- Typed errors: no network, rate limited (429 / HTML), unexpected format.
- Unit tests with recorded JSON fixtures (sentence, paragraph, single word, `src_translit` element, garbage HTML).
- Done when: tests pass and a CLI/debug call prints translations.
- Status (2026-11-29): done. 13 translator tests on recorded responses pass. Live: sentence auto → vi in 562 ms; single words ("branch", "Connection") in 129–268 ms with phonetics, alternatives and definitions.

**M4. Popup (MVP complete)**
- Non-activating `NSPanel` hosting a SwiftUI view; material background, 320 pt max width, 14 pt selectable text.
- Placement directly under the selection when the app reports its bounds (Accessibility `AXBoundsForRange` / `AXBoundsForTextMarkerRange`; native apps and Safari usually do, Chromium browsers and Electron apps don't), above it when there is no room; otherwise next to the pointer. Clamped to the screen, flips near edges; `.canJoinAllSpaces` + `.fullScreenAuxiliary`.
- States: loading, result, error. Esc, click outside, ⌘C copies all. New hotkey press cancels the in-flight request.
- Done when: select → ⌥D → translation appears next to the pointer in all M2 apps, in light and dark mode, also over a full-screen app.

**M5. Single-word dictionary view**
- "Dictionary ⌄" only when the selection is one word and `dict` / `definitions` exist.
- Expanded view (320 → 400 pt, grows from the top-left, scrolls past ~60% screen height); "Show less ⌃" in the same spot; hotkey again toggles.
- Speaker button: `AVSpeechSynthesizer` with a voice for the source language; click again stops.
- Done when: "hello" shows phonetics, other translations and definitions as in the mockup.
- Status (2026-11-29): implemented (SwiftUI `DictionaryView` hosted in the popup, `AVSpeechSynthesizer` speaker, hotkey toggles). Layout checked with a debug snapshot (`--selftest-popup <word> --expanded --snapshot <png>`); live check pending.

**M6. Settings, direction rules and engines**
- Settings window (SwiftUI grouped `Form`, ~500 pt): shortcut recorder, Translate from / into with swap-on-conflict, Reverse toggle (removed in plan 2), Translation engine (Google / Apple with availability states), Dictionary engine (Google), fallback toggle, Launch at login (`SMAppService`), Accessibility status.
- `AppleTranslator` (`TranslationSession(installedSource:target:)`) and an `EngineAvailability` check per pair.
- `TranslationService` that resolves the direction, picks the engine, applies two-way fallback, and fetches dictionary data in parallel for single words.
- Persist in `UserDefaults`.
- `DirectionResolver` (removed in plan 2 with Reverse): no detection when Reverse is off; with Reverse on, `NLLanguageRecognizer` → pick `(sl, tl)`; unknown → `sl=auto` and possible second request.
- Unit tests for the resolver (each row of "Direction rules") and for engine selection / fallback with stub engines.
- Done when: all mockup states of the Settings boards can be reproduced, the popup follows them, and with Google failing (e.g. Wi-Fi off with On-Device Mode on and the languages downloaded) the popup still translates through Apple.
- Status (2026-11-30): implemented (`AppSettings`, `SettingsView` + `ShortcutRecorderView`, `AppleTranslator`, `LanguageDetector`, `DirectionResolver`, `TranslationService`); 27 new unit tests. Settings layout checked with a debug snapshot (`--selftest-settings --snapshot <png>`); live check pending.

**M7. Cache**
- In-memory LRU cache (50 entries) in `TranslationService`, keyed by the text, whether dictionary data was asked for, and the translation settings (From, Into, engines, fallback), which determine `sl`, `tl` and the engine. Cleared when the app quits.
- Not cached: failures, answers from the fallback engine (so the primary is tried again next time), single words Apple translated whose dictionary data didn't arrive (its own request may have failed; a Google answer without any is kept), and text the sensitive text check flagged (neither the text nor its result is kept).
- Done when: repeating a lookup returns instantly without a network request.
- Status (2026-11-30): implemented (`TranslationCache`); 6 unit tests.

**M8. Hardening**
- Long text: selections up to 20,000 characters (was 5,000) are split by `TextChunker` at paragraph/sentence boundaries into pieces of ≤ 4,500 characters, translated one at a time and joined with paragraph breaks kept.
- Missing Accessibility access: the popup says so and offers "Open System Settings ↗" instead of a bare error.
- Debug builds log why Accessibility gave no text (focused role, AXSelectedText / text-marker results, menu-bar Copy lookup) to investigate apps like Safari.
- Multi-monitor and Spaces checks, permission-revoked-while-running, secure-input error text.
- Manual test pass over the problem-app list in 2.1.

**M9. Translate a screen area** (see "6. Translate a screen area"; plan: `plans/ocr-region-translate.md`, done) — shipped in 0.3 (2026-12-01)
- Status (2026-12-01): implemented (second hotkey, overlay, ScreenCaptureKit capture, Vision document recognition, popup states, menu and Settings permission items, macOS 27 permission names); 16 new unit tests, including Vision on rendered English and Japanese text. Live check (2026-12-01): drag, capture, translation, crosshair, Esc/⌘C in the popup and focus hand-back work; multi-screen and full-screen apps not checked yet.

**Later (not v1)**
- macOS Services entry point, browser AppleScript strategy, history, backend choice.
