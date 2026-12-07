# Plan: select text in a screen area

Status is tracked in [README.md](README.md).

## Goal

- Text that can't be selected (images, videos, scanned PDFs, games) gets the same choices as selected text. **"Fix grammar in screen area" (⌥E ⇧G) becomes "Select text in screen area" (⌥E ⇧S)**: draw an area, TransPop reads it, and the popup shows the **text it read** with a list of actions under it: **Copy, Translate to ‹Into›, Translate to…, Fix grammar, Polish**.
- The read text can be copied as it is, which today's popups don't allow (they offer Copy for the result only).
- Seeing the read text first also shows recognition mistakes ("lượng" read as "lư'ng") before anything is translated or fixed.
- Reading and copying stay on the Mac: nothing is sent anywhere until the user picks an action that needs a service.
- **⌥⇧D is unchanged**: the quick way to translate a screen area, like ⌥D for selected text. "Translate screen area ⇧D" stays in the action menu.

## The flow

1. ⌥E, then ⇧S (or the menu bar item "Select text in screen area"): the usual overlay; drag an area. Screen Recording, capture, reading and the "Reading text…" states are exactly those of ⌥⇧D (`DESIGN.md` → "6. Translate a screen area").
2. The popup, under the area, shows the read text and the action list:

```
Ticket prices have risen 20% compared
to last year.
──────────────────────────────────────
Copy                               C
Translate to Vietnamese            D
Translate to…                      L
Fix grammar                        G
Polish                             P
```

3. Picking an action turns the popup into its result in place, as the action menu does. Results have **Copy** (no Replace: a screen area has no text field to write into) and **‹ Back ⌫**, which returns to step 2 with the same text, without reading the screen again.

## The read text view

- The text is the one every action gets: the read text after `TextPreprocessor.prepare` (lines of a paragraph joined, paragraphs separated by a blank line, list items kept on their own lines). Copy copies exactly what is shown.
- Selectable, so part of it can be copied with ⌘C; not editable (see "Left out").
- Same width rules as the popup (fits the text, max 320 pt); the text scrolls when it is taller than ~40% of the screen, and the action list always stays visible under it.
- The action list is the action menu's list: same look, highlight in the system accent color, the first item highlighted. ↑ ↓ move, Return runs the highlighted item, a key runs its item, clicks and hover work, Esc closes the popup. Any other key is swallowed.
- **The keys are the action menu's keys** (D, L, G, P), so nothing new to learn; Copy is C. ⌘C copies the selected part of the text when there is one, else the whole text, without closing; Copy (C, Return, click) copies the whole text and closes, like Copy on results.
- "Translate to ‹Into›" is named after Settings → Translate into, as in the action menu.
- No text found: "No text found in the selected area.", as for ⌥⇧D.

## Actions on the read text

| Action | Key | Does |
|---|---|---|
| Copy | C | Copies the text and closes |
| Translate to ‹Into› | D | What ⌥⇧D does with the text: From → Into, engines and fallback, dictionary view for one word |
| Translate to… | L | The language list (recent languages first), `sl = auto`. Esc goes back to the read text view, not to the action menu |
| Fix grammar | G | As "Fix grammar in screen area" does today, on the same text |
| Polish | P | New for screen areas; split by paragraphs as for selected text |

- Each result is the popup's usual result for that action (translation, dictionary, marked changes, Show changes), with Copy and without Replace.
- **‹ Back (⌫)** sits in the result's footer, only for results reached from the read text view. It cancels a request still running and shows the read text view again, the action just used highlighted. Back works from errors and settings problems too ("Your LLM couldn't be reached…"), so another action can be tried.
- The read text is kept only while the popup is open, in memory, like the captured image today (released as soon as it is read).
- Activation: as for ⌥⇧D, TransPop stays active while the popup is open so keys reach it, and gives activation back when it closes.

## Menus

```
Translate to Vietnamese       D
Translate to…                 L
Fix grammar                   G
Polish                        P
──────────────────────────────
Translate screen area        ⇧D
Select text in screen area   ⇧S
```

- `AppAction.fixGrammarArea` becomes `selectArea` ("Select text in screen area", ⇧S), in both the action menu and the menu bar menu (no hotkey).
- Fix grammar on a screen area is now ⌥E ⇧S G: one key more than ⌥E ⇧G, accepted for seeing the text first (decided 2026-12-07).

## Code

- **One list model, two lists.** `ActionMenuModel` gets its items from the caller (the action menu's list, or the read text view's list) instead of `AppAction.allCases`; its keyboard rules stay as they are. Copy is a new `AppAction` case offered only in the read text view (`copyText`, key C). Decide while building whether a second small model reads better than generalizing; one model is the starting point.
- A popup state for the read text view (text + list), drawn by a view that reuses `ActionMenuView`'s rows. `PopupPanel.sendEvent` already gives keys to the action menu first; the read text view takes the same path, and ⌫ goes to Back on results that have it.
- `AppDelegate`: `selectArea` reuses `readArea`; the actions reuse `translate`, the language list, and `rewrite`, given the read text instead of a grabbed selection. A small "area session" keeps the text and the last action for Back.
- Footers: `TranslationFooterView` and `RewriteFooterView` get an optional Back button with its key hint (`KeyHintLabel`).

## Milestones

1. **S1 Read text view:** `selectArea` replaces `fixGrammarArea` in both menus; the read text view with the list, keys, Copy, ⌘C, Esc; `--selftest-popup-area-text [--long] [--dark] --snapshot <png>`. Done when: ⌥E ⇧S → drag → the text and the list; Copy by key, Return and click; ⌘C copies a selected part; snapshots in light and dark, short and long text (the list stays visible).
   Status (2026-12-07): built. `AppAction.selectArea` (⇧S) and `copyText` (C); `ActionMenuModel(actions:)` with `AppAction.actionMenu` / `AppAction.readTextActions` (one model, no second type); `PopupState.readText`, laid out by `PopupContentView.applyReadText` (text scrolls past 40 % of the screen, the list spans the popup under a divider lined up with the text); the popup copies on C itself. Snapshots checked: short and long, light and dark. Left for the live check: ⌥E ⇧S with a real area, keys and clicks.
2. **S2 Actions and Back:** the four actions from the read text view, Back from results, loading, errors and the language list. Done when: each action works by key and by click; Back returns without reading the screen again, the used action highlighted; Back while loading cancels the request (nothing shown afterwards); snapshots of a result with Back.
   Status (2026-12-07): built. "‹ Back ⌫" in `TranslationFooterView` and `RewriteFooterView` (also when there's nothing to copy, e.g. "No mistakes found.") and as the link under errors; ⌫ works in every state after an action. Back cancels the running request and shows the read text with the used action highlighted; Esc in Translate to… goes back to the read text. `--selftest-read-text-flow` runs D, Back, G, Back, L, Esc, L → Japanese, P then Back at once, close: every step as expected. Found on the way: a rewrite cancelled before it started still showed "Polishing…"; it now checks for cancellation first. Snapshots of every result kind with Back checked.
   Fixed after the first live test (2026-12-07): after D, Back, G, Back the list was laid out 0 pt tall and covered the text. The list now has its own hosting view, measured in a fresh one, and a layout asked for while one runs (a hover as the popup grows under the pointer) waits for it. A hover without the pointer moving no longer changes the highlight. `--selftest-read-text-flow --hover --snapshot-dir <folder>` puts the pointer over the rows before each Back and saves a snapshot per step.
3. **S3 Docs and tests:** unit tests (the list model with caller items, keys, Copy and Back state), `DESIGN.md` ("6. Translate a screen area", "7. Action menu", "8. Fix grammar and polish", "9. Replace", menu bar menu), README (features, usage, privacy), CLAUDE.md debug flags, the mockup boards. Done when: docs say what the app does; tests pass.
   Status (2026-12-07): done except the mockup boards (not updated yet). New tests: `ReadTextActionsTests`, `ReadTextPopupStateTests`, updated `ActionMenuModelTests`.

Shipped in 0.6 (2026-12-07). Checked live on the M4 (macOS 27): ⌥E ⇧S with a real area, the actions by key, and Back (the 0 pt list after D, Back, G, Back was found and fixed then). The mockup boards were not updated.

## Left out

- **Editing the read text** before an action (to fix a recognition mistake): while typing, single keys can't run actions, so the keys would change. Later, if recognition mistakes turn out to matter.
- A global hotkey for "Select text in screen area" (see open questions).
- An "Original" toggle or "Copy original" in ⌥⇧D's popup: ⌥⇧D stays the quick path; the read text is one key away through ⌥E ⇧S.

## Open questions

- An optional global hotkey in Settings for "Select text in screen area" (none by default), for people who use it often?
- Should Copy stay first, or should the list start with "Translate to ‹Into›" (the most used action) so Return translates? Copy first matches the reason the feature exists; check after using it.
