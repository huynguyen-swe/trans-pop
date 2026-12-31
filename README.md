# TransPop

A small macOS menu bar app: select text in any app, press **⌥D**, and a popup next to the selection shows the translation.

- Text you can't select (images, videos, scanned PDFs): press **⌥⇧D** and drag a box around it. The text is read on the Mac with Vision. To copy that text, fix or polish it, use **⌥E ⇧S** (Select text in screen area): the popup shows the text it read with Copy, Translate, Fix grammar and Polish.
- **Live translation of a screen area**, made for video subtitles, automatic captions included: draw an area once (menu → Live translate screen area…), and every new text in it is read and translated in a box over it, until you stop it.
- Popup shows the translation and a **Copy** button; for words and many compound words ("traffic light"), a **Dictionary** button expands it into a dictionary view (phonetics, pronunciation, other translations, definitions). With the Apple engine, single words only.
- Two translation engines, **Google** (default) and **Apple** (Translation framework), with automatic fallback to the other one when the first fails (live translation never switches by itself).
- **Sensitive text stays on your Mac.** Before anything goes to Google or your own LLM, TransPop checks the text on the Mac for API keys and tokens (39 services, from AWS and GitHub to Stripe and OpenAI), private keys, sign-in headers, database passwords, card numbers and passwords copied from a password manager. If it finds one, nothing is sent until you choose: translate on this Mac, hide it and send the rest (it's put back in the result), or send it anyway.
- Translate from any of 33 languages (or detect the language) into any of them.
- **⌥E** opens the action menu at the pointer: translate, translate into any other language, **Fix grammar**, **Polish** (rewrite to read naturally), Translate screen area, and Select text in screen area. Results can **Replace** the selection.
- Grammar and polish run on the Mac with Apple Intelligence by default (Apple silicon only), or with your own LLM service (API URL, key and model).
- No third-party dependencies: Apple frameworks only.

<table>
  <tr>
    <td width="50%" valign="top" align="center">
      <img src="docs/images/dictionary-scene.png" width="420" alt="The word “take” is selected in a document window; the TransPop popup right under it shows the Vietnamese translation “lấy” with the dictionary expanded: phonetics, speaker button, other translations and definitions">
      <br><sub>Select text, press <b>⌥D</b>: the translation right under the selection, with a dictionary for words</sub>
    </td>
    <td width="50%" valign="top" align="center">
      <img src="docs/images/ocr-scene.png" width="420" alt="A paused video with a burned-in English subtitle; a box is dragged around the subtitle and the TransPop popup under it shows the Vietnamese translation">
      <br><sub>Text you can't select, press <b>⌥⇧D</b> and drag a box: the text is read on the Mac and translated under the box</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top" align="center">
      <img src="docs/images/grammar-scene.png" width="300" alt="A sentence with grammar mistakes is selected in an email; the TransPop popup under it shows the corrected sentence with the removed words struck through and the added words in green, a change count, and Copy and Replace buttons">
      <br><sub><b>⌥E</b> then <b>G</b>: fix grammar, changes marked</sub>
    </td>
    <td width="50%" valign="top" align="center">
      <img src="docs/images/polish-scene.png" width="300" alt="An awkward sentence is selected in an email; the TransPop popup under it shows a polished version that reads naturally, with Copy, Replace and Show changes buttons">
      <br><sub><b>⌥E</b> then <b>P</b>: polish, so it reads naturally</sub>
    </td>
  </tr>
</table>

## Download

**[Download TransPop.dmg](https://github.com/huynguyen-swe/trans-pop/releases/latest/download/TransPop.dmg)** from the [latest release](https://github.com/huynguyen-swe/trans-pop/releases/latest). Universal app (Apple silicon and Intel), macOS 26 or later. Intel Macs have no Apple Intelligence: there, Fix grammar checks spelling only and Polish needs your own LLM service (Settings → Grammar and polish engine → Custom LLM).

1. Open `TransPop.dmg` and drag **TransPop** onto **Applications**.
2. Open TransPop from Applications. The app is signed with the project's own certificate (no Apple developer account) and isn't notarized, so the first time macOS blocks it: go to System Settings → Privacy & Security and click **Open Anyway** (or run `xattr -d com.apple.quarantine /Applications/TransPop.app`).
3. Click the TransPop icon in the menu bar (an A above a popup) → **Grant Accessibility access…** (on macOS 27: **Grant Device Control and Data Access…**) and enable TransPop.
4. Select text anywhere and press **⌥D**.

## Requirements

- macOS 26 or later (tested on macOS 27)
- Xcode 27 to build from source
- Accessibility permission, called "Device Control and Data Access" on macOS 27 (to read the selected text in other apps)
- Screen Recording permission, only to read text in a screen area (**⌥⇧D**, Select text in screen area, live translation)

## Build and run

```bash
git clone git@github.com:huynguyen-swe/trans-pop.git
cd trans-pop
open TransPop.xcodeproj
```

Run the **TransPop** scheme. The app has no Dock icon; look for the TransPop icon (an A above a popup) in the menu bar.

From the command line:

```bash
xcodebuild -project TransPop.xcodeproj -scheme TransPop -configuration Debug -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Debug/TransPop.app
```

### Package a release

```bash
scripts/make-dmg.sh   # builds Release and writes build/TransPop.dmg
```

The packaged app is signed with the project's own self-signed "TransPop Signing" certificate, which the script expects in the keychain (pinned by its hash). It carries no Apple ID or team ID, and the script refuses to package an app that carries one. Because every release has the same signature, macOS keeps the Accessibility and Screen Recording permissions across updates.

### Install for everyday use

Build the Release configuration and copy it to Applications (Release builds print and log nothing):

```bash
xcodebuild -project TransPop.xcodeproj -scheme TransPop -configuration Release -derivedDataPath build/DerivedData build
ditto build/DerivedData/Build/Products/Release/TransPop.app /Applications/TransPop.app
open /Applications/TransPop.app
```

Then turn on **Launch at login** in Settings.

### Code signing

The project builds out of the box with ad-hoc signing. With ad-hoc signing macOS treats every rebuild as a new app, so the Accessibility permission has to be granted again after each build. To avoid that, sign with your own Apple Development certificate:

```bash
cp Config/Signing.local.xcconfig.example Config/Signing.local.xcconfig
```

Then set `DEVELOPMENT_TEAM` in `Config/Signing.local.xcconfig` to your team ID (Xcode → Settings → Accounts). That file is git-ignored; no team ID is committed.

### Permissions

- **Accessibility** (⌥D): on first use, choose **Grant Accessibility access…** in the menu bar menu (or **Open System Settings** in the popup) and enable TransPop in System Settings → Privacy & Security → Accessibility. On macOS 27 this permission is called **Device Control and Data Access**, and the menu item and Settings use that name.
- **Screen Recording** (screen areas only): asked the first time you read a screen area (⌥⇧D, Select text in screen area, live translation). Enable TransPop in System Settings → Privacy & Security → Screen & System Audio Recording; macOS may ask you to quit and reopen TransPop. After that first time the menu shows **Grant Screen Recording access…** while it's missing. The first capture may also show a macOS alert saying TransPop wants to "bypass the system private window picker". macOS shows it for every app that captures the screen directly; either button is fine once Screen Recording is on, and it may come back later. TransPop never records audio.

Settings → General → Permissions shows both, each with a button that opens its pane.

## Usage

| Action | How |
|---|---|
| Translate the selection | Select text, press **⌥D** (or menu → Translate selection) |
| Translate text you can't select | Press **⌥⇧D**, drag a box around the text (or menu → Translate screen area). Esc or ⌥⇧D again cancels |
| All actions at the pointer | Press **⌥E**, then a key: **D** translate, **L** translate to another language, **G** fix grammar, **P** polish, **⇧D** translate a screen area, **⇧S** select text in a screen area. Return runs the highlighted item, Esc closes |
| Copy, fix or polish text you can't select | Press **⌥E** then **⇧S** (or menu → Select text in screen area) and drag a box. The popup shows the text it read: **C** copy, **D** translate, **L** translate to another language, **G** fix grammar, **P** polish. **⌫** goes back from a result to the text |
| Translate subtitles as they appear | Menu → **Live translate screen area…**, drag a box around the subtitles. Drag the frame's corners to resize it, its edges to move it; drag the translation box to put it elsewhere, its sides to change its width. **×** on the frame or menu → Stop live translation ends it |
| Translate text inside the popup | Select it in the popup and press **⌥D**, e.g. an English definition in the dictionary view. **⌥E** opens the action menu for it. **⌫** (or ‹ Back) returns to where you were |
| Put the result in place of the selection | **Replace** (⌘R) under a result reached from ⌥E (or from menu → Fix grammar / Polish) |
| See what Polish changed | **Show changes** (Tab) |
| Dictionary for a word or compound word | Click **Dictionary** in the popup, or press ⌥D again while it is open with nothing selected in it |
| Hear the pronunciation | Speaker button in the dictionary view |
| Copy the translation | **Copy** under it, or ⌘C in the popup (copies the selection inside it, or everything) |
| Close the popup | Esc, or click anywhere else |
| Settings | Menu → Settings… (⌘,) |

In the menu bar menu, Translate selection, Fix grammar and Polish are dimmed under "No text selected" when the app in front has nothing selected. TransPop checks this without touching the clipboard; in apps that don't tell (some Chromium and Electron apps) the items stay available.

Settings has five tabs:

- **General**: shortcuts, launch at login, the check for sensitive text, permissions.
- **Translation**: Translate from / into (searchable), translation engine, fallback, dictionary engine.
- **Grammar and polish**: Apple Intelligence or a custom LLM.
- **Live translation**: engine, whether the box shows the original too, and whether the area is darkened so the original under the translation doesn't show; it clears while the pointer is over it, and how transparent it is can be set.
- **About**: version, updates, support, quit.

**Live translation** reads the area three times a second on the Mac and translates only when the text changes (the same text on two frames in a row), so the translation shows about 0.8 s after a subtitle appears. Subtitles that write themselves word by word, such as automatic captions, are translated as they are written: the box keeps four lines, finished sentences stay as they are, and only the last one can still change. It uses about a fifth of one core while it runs (MacBook Air M4) and almost nothing while the video is paused. Set **Translate from** to the video's language: very short lines like "Americano" can be taken for another language on Detect language. While it runs, the menu bar icon has a badge with bars on its left.

**Updates**: about once a week TransPop checks GitHub for a new release (Settings → About → Check for updates automatically turns this off; Check for Updates checks now). When one is out, the menu bar menu shows **TransPop ‹version› is available** with an **Update in Settings** chip, and Settings offers **Update Now** or **Skip This Version**. When a release is one you shouldn't miss, the menu bar icon also gets a small badge with an arrow. Nothing installs until you click Update Now: TransPop then downloads the release, checks that it is signed with the same certificate as your copy, replaces itself and relaunches, keeping its permissions. If TransPop can't replace itself (it isn't in a folder you can write, or it was opened from the disk image), Settings offers **Download ↗** instead.

<details>
<summary>Settings window</summary>
<p align="center">
  <img src="docs/images/settings.png" width="640" alt="TransPop Settings window: a sidebar with General, Translation, Grammar and polish, Live translation and About, with Translation open: Translate from and into, translation engine, fallback, dictionary engine">
</p>
</details>

## How it works

1. **Hotkey**: Carbon `RegisterEventHotKey`.
2. **Selected text**, in this order:
   1. Accessibility (`AXSelectedText`, or the text-marker range in web views): no clipboard involved.
   2. Pressing the app's own **Edit → Copy** menu item through Accessibility.
   3. A synthesized ⌘C.

   Steps 2 and 3 back up the clipboard first and restore it afterwards when it is safe to do so.
3. **Translation** through `TranslationService`: translates From → Into with the chosen engine, falls back to the other engine on failure, adds Google dictionary data when there is some, splits long text into pieces, and caches the last 50 results in memory.
4. **Popup**: a non-activating floating panel placed under the selection when the app reports its position, otherwise next to the pointer.
5. **Screen area (⌥⇧D)**: an overlay on every screen to drag the area; ScreenCaptureKit captures just that area in memory (TransPop's own windows left out); Vision's document recognizer reads it into paragraphs on the Mac; the text then goes through steps 3 and 4, with the popup under the area.
6. **Live translation**: an `SCStream` on the area at 3 frames a second (TransPop's own windows left out, so the translation is never read back), Vision's line recognizer on each frame, translation when the same new text reads twice in a row, shown in a box over the area. Reads of captions that roll are joined into one running text, translated a few words at a time and once more when each sentence ends.
7. **Action menu (⌥E)**: grabs the selection first, then shows the menu in the popup panel; the chosen action reuses that selection.
8. **Fix grammar and polish**: a shared layer sends the text to the model inside a randomly named tag (so the text can't pose as instructions), cleans up the answer and checks it (same language, enough of your words kept, a sensible length) before showing the changes. Fix grammar falls back to spelling only (`NSSpellChecker`) when no model can be used.
9. **Sensitive text**: before text goes to Google or a custom LLM, `SensitiveTextDetector` looks for published key formats, private keys, authorization headers, database connection strings, card numbers (Luhn), IBANs and password-manager copies, with patterns and checksums on the Mac. Flagged text waits for your choice; hidden parts go out as `[[1]]` placeholders and are put back in the answer.
10. **Replace**: writes through Accessibility when the app allows it, else presses the app's own Edit → Paste with your clipboard put back afterwards, else copies the result.

The full design, decisions and measurements are in [DESIGN.md](DESIGN.md).

### Engines and privacy

- **Google** uses the unofficial endpoint of Google's own Translate browser extension (`translate-pa.googleapis.com`, with the key the extension ships with), which runs a newer model than the key-less endpoint, and falls back to the key-less `translate_a/single?client=gtx` endpoint when it fails. Both can rate-limit, change or stop working without notice, and the key is Google's, not TransPop's; personal use only. The selected text is sent to Google.
- **Apple** uses the Translation framework with the language models macOS reports as installed. The models run on the Mac, so with them installed the text doesn't leave it. TransPop never downloads languages by itself: you get them through macOS, which asks first.
- Dictionary data always comes from Google. With the Google engine it is part of the translation's request. With the Apple engine, only single words are sent to Google for it; longer text isn't.
- Screen areas (⌥⇧D) are captured in memory and read on the Mac; the image is never saved or sent anywhere, only the recognized text goes to the translation engine (with Select text in screen area, only once you pick an action that needs one; Copy stays on the Mac).
- **Live translation** uses Apple on this Mac by default, so nothing is sent. When Apple can't translate From → Into on this Mac, it asks before it starts (get the languages, or use Google for that run) and never switches engines on its own. With Google, every new text in the area is sent while it runs (one request per subtitle, about three or four per sentence of automatic captions). Frames stay in memory and are released once read. With the sensitive text check on, keys, card numbers and the like are hidden before sending and put back in the translation, without asking.
- Pronunciation uses Google's voice (the word is sent to Google); without a connection it falls back to the macOS system voice, offline.
- **Fix grammar and polish** with Apple Intelligence (the default) run on the Mac; nothing is sent. With a **custom LLM**, the text goes to the server you set, and only there; the API key is kept in the Keychain.
- **Sensitive text**: with the check on (Settings → General → Privacy, on by default), text that contains a key, a sign-in token, a card number or a password copied from a password manager isn't sent until you choose. "On this Mac" uses Apple Translation or Apple Intelligence; "Hide it" sends the text with those parts replaced by placeholders. Results of such text aren't cached, never fall back to the other engine, and say where they were processed. Passwords written as plain words ("password: …") and keys with no published format aren't detected.
- **Updates**: about once a week (unless you turn it off) and when you click Check for Updates, TransPop asks GitHub's API for the latest release. GitHub sees your IP and TransPop's version, nothing else. The update itself is downloaded from GitHub only after you click Update Now.

## Project layout

```
TransPop/
  App/          app delegate, menu bar item, Accessibility permission
  Capture/      screen-area overlay, capture, text recognition, Screen Recording permission
  LiveArea/     live translation: capture stream, text change tracking, rolling captions, the area frame and translation box
  LiveCaptions/ captions for the sound the Mac plays: in development, not in the app's menu yet
  Trigger/      global hotkey and shortcut model
  TextGrab/     reading the selection, clipboard backup/restore, text cleanup
  Translate/    engines (Google/: the Google engine and its endpoints), direction rules, language detection, chunking, cache
  Grammar/      Fix grammar: the task, its service, the spelling-only fallback
  Polish/       Polish: the task and its service
  Rewrite/      shared by both: Apple Intelligence and custom LLM models, prompts, answer checks, marked changes
  Popup/        popup panel, placement, dictionary view, speech
  Privacy/      sensitive text check, hiding and restoring, the warning's model
  Settings/     settings model, Settings window, language picker, shortcut recorder
  Update/       update check, download, signature check, install
TransPopTests/  unit tests (Swift Testing)
Config/         signing settings, Info.plist
docs/images/    pictures in this README
plans/          plans for features, with their status
scripts/        release package, app icon, README pictures
DESIGN.md       design document
```

## Tests

```bash
xcodebuild -project TransPop.xcodeproj -scheme TransPop -derivedDataPath build/DerivedData test
```

README screenshots: `swift scripts/compose-readme-scene.swift <popup.png> docs/images/dictionary-scene.png`, with the popup snapshot from `--selftest-popup take --expanded --snapshot <popup.png>`. The grammar and polish images use the same script with `--compact --width 400 --text <sentence> --select <sentence>`, with popups from `--selftest-popup-grammar fix --replace` and `--selftest-popup-grammar polish --replace`. The screen-area image: `swift scripts/compose-ocr-scene.swift --area <area.png>`, read it with `--selftest-ocr <area.png>`, snapshot the popup with `--selftest-popup "<recognized text>" --snapshot <popup.png>`, then `swift scripts/compose-ocr-scene.swift <popup.png> docs/images/ocr-scene.png`. The `-dark.png` versions (used by the landing page in dark mode) come from the same commands with `--dark` added to both the snapshot and the compose script. `compose-readme-scene.swift --selection RRGGBB` swaps the system's selection blue for another color (the landing page uses `FFD84D`). The Settings image: `--selftest-settings --granted --update-state latest --snapshot docs/images/settings.png`.

Debug builds also accept launch arguments for checks without selecting text, e.g. `--selftest-service "<text>"`, `--selftest-popup <word> --expanded --snapshot <png>`, `--selftest-settings --snapshot <png>`, `--selftest-ocr <image>` (read an image file and translate it), `--selftest-area x,y,w,h` (translate a screen area without dragging), `--selftest-live-start x,y,w,h` (start live translation on an area).

## Known limitations

- Chromium browsers and Electron apps don't report the selection's position, so the popup appears next to the pointer there. Getting the position would need switches that make those apps keep a full accessibility tree in memory, which TransPop deliberately doesn't set.
- Apps that copy on selection (some terminals) overwrite the clipboard before the hotkey is pressed; TransPop restores the clipboard as it was at hotkey time.
- Screen areas: Vision sometimes misreads Vietnamese letters with a horn (ư, ơ); Google usually still translates the sentence correctly. Greek, Hebrew, Hungarian, Khmer, Lao and Filipino can't be read from the screen. The very first ⌥⇧D on a Mac can take 10–30 seconds while Vision prepares its model, once.
- Live translation: videos with copy protection (many paid streaming services) capture as black, so there is nothing to read. Automatic captions without punctuation are cut at pauses or after 16 words, so some sentences are split. The area doesn't follow a moving window and stays on the display it was drawn on. The pointer doesn't change shape over the frame while the video's app is in front (macOS only lets the active app change it); the frame shows a move or resize sign instead.
- Requests to the Google endpoints use TLS 1.2: in November 2026 Google answered TLS 1.3 requests from app bundles with HTTP 429 (see DESIGN.md).

## Support

TransPop is free and open source, with no ads, no tracking and no account. If it saves you time, you can support its development on **[GitHub Sponsors](https://github.com/sponsors/huynguyen-swe)**.

## License

[GPL-3.0](LICENSE)
