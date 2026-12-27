# Use TransPop on text selected inside its popup (plan 16)

Status is tracked in [README.md](README.md). Asked for by the user 2026-12-27; points 1–4 of "What it does" were proposed to the user, who asked for this plan. Settled 2026-12-27 and built the same day; the decisions are in `DESIGN.md` ("4. Popup" → "Text selected in the popup").

## Problem

The popup's text can be selected (and copied with ⌘C), but TransPop's own shortcuts ignore that selection. The example: "anxiety" is translated, its dictionary is open, and the user wants the English definition translated too.

What ⌥D does today with the popup open (`AppDelegate.translateSelection`):
- A word with dictionary data: opens or closes the dictionary view, whatever is selected.
- Anything else: closes the popup and translates the selection of the app under it again.

⌥E closes the popup and opens the menu for the app's selection.

## What it does

1. **⌥D with text selected in the popup translates that text** (From → Into, as always). With nothing selected, ⌥D does what it does today.
2. **The result takes the place of the popup's content**, at the same spot, with **‹ Back ⌫** to return. No second popup.
3. **It can be repeated**: text selected in the new result can be translated too, and each Back goes one step back.
4. **⌥E with text selected in the popup** opens the action menu for that text: translate, Translate to…, Fix grammar, Polish. No Replace on those results: the popup's text can't be edited.

Unchanged: ⌥⇧D, ⌘C, the Copy button, Esc (closes the popup, whatever the depth), a click elsewhere (closes it).

## Details

**Where it works.** Pages with content: a translation, the dictionary view, a Fix grammar or Polish result, and text read from a screen area. Not in "Translating…", errors, the action menu, the language list or the sensitive text warning.

**What counts as selected.** The selection of the text view on screen, without spaces and line breaks at its ends. If nothing is left, it counts as no selection. In the dictionary view it is the same plain text as ⌘C copies (`selectedPlainText`). In a Fix grammar or Polish result with changes shown, the struck-through words are left out: they aren't part of the result.

**Text read from a screen area.** Its own keys (C, D, L, G, P) keep working on the whole text; ⌥D and ⌥E work on the selection.

**Back.**
- Returns to the page as it was: the dictionary view still open if it was, the same scroll position, Show changes as it was, its "Processed by" row, and Replace if it had it. Nothing is requested again. Nothing is selected, so ⌥D then opens or closes the dictionary as usual.
- Stops a request still running. ⌫ also works while the text is being translated; under an error there is the button too.
- In the open dictionary view there is no Back button, only ⌫, as today for a word reached from read text. "Show less" shows the button.
- ⌫ in the action menu opened from the popup, or ⌥E again, returns to the page. Esc in "Translate to…" goes back to the menu, as today.

**Direction.** ⌥D keeps the Settings direction, with no guessing from the selection (Reverse was removed in plan 2 because it was hard to predict). So Vietnamese text selected in the popup usually comes back as it is when "Translate into" is Vietnamese; ⌥E, then L, translates it into another language.

**Sensitive text.** The selection goes through the same check as any other text, each time. Two additions, since a part of a secret may no longer look like one:
- If the page came from a copy a password manager marked as concealed, so is text selected on it.
- If the selection touches a part marked as not sent (put back after "Hide it and send"), it is treated as sensitive too.

**Cost.** Reading the selection is a read of TransPop's own text view: no Accessibility call, no clipboard, no wait for another app. Pages kept for Back are text only, in memory, and are gone when the popup closes. Measured: about 4 KB for a word with its dictionary, 21 KB for 20,000 characters; Back takes 2–7 ms.

## How to build it

- `PopupController`: `selectedText` (nil when nothing usable is selected) and a history of pages. A page holds the state, whether the dictionary is open, the scroll position, the protection and whether Replace is offered.
- **One history for every Back.** Back exists today only for text read from a screen area (`readText`, `backEnabled`, `showReadText`). That text becomes the first page of the same history, so a selection in one of its results goes back to that result, then to the read text, with the action just used still highlighted. Two separate mechanisms would have to be kept from clashing.
- `AppDelegate`: `translateSelection` (hotkey only) and `openActionMenu` look at `popup.selectedText` first. When there is one, they keep the popup open and use the path that works in the open popup (`anchor: nil`), instead of closing it and grabbing from the app. The Replace target stays the one of the first page; whether Replace is offered is kept with each page.
- The accessibility label of Back ("Back to the text read from the screen area") becomes general.
- `DESIGN.md` (popup, action menu, screen area text, sensitive text), `README.md` (Usage).

## Milestones

- **M1: ⌥D and Back.** The history, read text moved to it, ⌥D on the selection, the two sensitive text rules.
- **M2: ⌥E.** The action menu on the selection, "Translate to…", Fix grammar and Polish, ⌫ and ⌥E back to the page.

Both can ship together.

## Checks

- Unit tests: what counts as selected on each kind of page (dictionary, struck-through words, only spaces); the history (several steps, Replace and the open dictionary restored, emptied when the popup closes); the two sensitive text rules.
- `--selftest-read-text-flow` prints the same states as before the change.
- A new debug check that selects text in the popup, runs ⌥D and Back, and prints each state.
- Live, in light and dark mode: the example above; a selection made by double-click; ⌥D with nothing selected; a popup over a full-screen app.

## Not included

- The live translation box and the Settings window.
- A hint in the popup that this exists: it would take room in every popup. The README says it.
- Showing the original text above the new result (the popup shows only the translation; Back shows where it came from).
