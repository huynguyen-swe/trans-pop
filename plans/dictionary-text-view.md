# Plan: the dictionary view as one AppKit text view

Status is tracked in [README.md](README.md).

## Goal

- The expanded dictionary view (one word: translation, word, phonetics, other translations, definitions) is drawn by one `NSTextView` instead of the SwiftUI `DictionaryView`.
- Selecting and copying work with supported AppKit calls only: `⌘C` reads `selectedRange()` as the collapsed popup does. No guessing from the pasteboard.
- One selection can run across the whole view (translation, word, other translations, definitions), which SwiftUI texts can't do (each `Text` has its own selection).
- The view looks the same as today, in light and dark mode.

## Why (2026-12-10)

Reported: with a gloss selected in the expanded view, `⌘C` copied the translation. `PopupController.copyText()` copies `state.text` whenever the dictionary is expanded, because SwiftUI's selectable texts (`.textSelection(.enabled)`) don't expose their selection.

A first fix (branch `fix/dictionary-copy-selection`, dropped unmerged on 2026-12-10) worked around that. `⌘C` sends `copy:` to the panel's first responder, SwiftUI's private `AppKitTextInteractionView`, then compares `NSPasteboard.changeCount` before and after. It relies on that Copy leaving the pasteboard alone when nothing is selected. That is measured behavior, not documented API: a SwiftUI update could change it. With one `NSTextView` the selection is ours to read.

## Today's view (what to keep)

From `DictionaryView.swift` and `PopupContentView.applyDictionary`:

| Part | Look |
|---|---|
| Translation | 14 pt, line spacing 3, label color (as in the collapsed popup) |
| "Show less ⌃" | 12 pt link color, chevron 9 pt semibold, 2 pt under the translation, exactly where "Dictionary ⌄" is when collapsed |
| Divider | then 12 pt gaps between blocks |
| Word · phonetics · speaker | word 17 pt semibold; phonetics 13 pt secondary; speaker: a 24 × 24 pt button, `speaker.wave.2` 12 pt, quaternary rounded background (radius 6) |
| "Other translations" | header 11 pt semibold secondary; rows: term 14 pt · part of speech 12 pt secondary · up to 3 back-translations as chips (12 pt secondary, quaternary rounded background radius 4, padding 6 × 1); columns aligned like a grid (10 pt column gap, 7 pt row gap) |
| "Definitions" | header as above; per part of speech: label 12 pt semibold link color; each meaning: "•" 13 pt secondary, gloss 13 pt, example 12 pt italic secondary in quotes, hanging under the gloss |
| Limits | 4 alternatives and 2 definitions per part of speech, 3 parts of speech (`grouped(_:by:limit:)`) |
| Frame | 400 pt wide (320 when collapsed), popup padding 10 × 14 pt with 14 pt at the bottom; grows from the top-left; scrolls past 60% of the screen height, starting at the top |

Accessibility today: "Hide dictionary" on Show less, "Play pronunciation of ‹word›" on the speaker, the bullet hidden.

## Design

### One text view, TextKit 2

- A new `DictionaryTextView` (an `NSTextView` subclass) built with TextKit 2 (`NSTextView(usingTextLayoutManager: true)`). It is not editable, it is selectable, and it draws no background. It sits in the scroll view that hosts the dictionary today, in place of the `NSHostingView`.
- A builder, `DictionaryText.attributedString(translation:word:) -> NSAttributedString`, makes the whole content as one attributed string from `WordInfo`. It is a pure function, so it can be unit tested. The grouping and limits move into it from `DictionaryView`.
- **Why one view and not several `NSTextView`s:** several views would bring back the problem of a selection that stays inside one block, plus keeping track of which one holds the selection. One view gives one `selectedRange()`.
- **Why TextKit 2:** its layout fragments give each line's position and each character's place on it (for the chips and dividers the view draws) and an attachment's frame (`frameForTextAttachment(at:)`, for the buttons below); all public API. The collapsed popup's text view stays on TextKit 1 as it is.

### Each part

- **Translation and text parts:** attributed runs with today's fonts and colors (semantic `NSColor`s, so dark mode follows by itself). Gaps between blocks come from `paragraphSpacing` / `paragraphSpacingBefore`.
- **"Show less ⌃" and the speaker:** an attachment as big as the button keeps its space in the text (Show less in its own paragraph under the translation; the speaker at the end of the word's line, centered 4 pt above the baseline as today), and the real `NSButton` is placed over it, a subview of the text view, from `frameForTextAttachment(at:)` after layout. The text is laid out again only when the content changes (the width is fixed), so the buttons stay in place. The buttons call today's closures (`onCollapse`, `onSpeak`).
  - Changed in M1: the plan put the buttons inside the text through `NSTextAttachmentViewProvider`. AppKit's text view (macOS 27) asked the attachment for its view provider but never loaded the view: it drew a picture of the button (`image(for:…)`) that couldn't be clicked, and no button was in the view hierarchy.
- **Dividers:** a paragraph marked with a custom attribute; a hairline in the separator color is drawn across the width.
- **Section headers, part-of-speech labels, bullets:** plain text with attributes. A meaning is a paragraph with a hanging indent (`"•\t"` and a tab stop), and its example is a line in that same paragraph, so it hangs under the gloss as today.
- **"Other translations" rows:** one paragraph per row, with two tab stops for the part-of-speech column and the chips column. The term column is as wide as the widest term, capped (so a long term doesn't push the chips off). A row that wraps continues under the chips column (head indent).
- **Chips** (decision 2): back-translations stay text (selectable and copied). A custom attribute marks them, and the rounded quaternary background is drawn behind each one. Kerning on a space each side makes the 6 pt padding. A long chip wraps at a word boundary (today it breaks inside a word: "measurem / ent").
- **Height and width:** the content is laid out at 400 − 28 pt, and the height is the bottom of the last layout fragment, laid out from the top in order. (Changed in M1: `usageBoundsForTextContainer` after `ensureLayout`, or laying out from the end, gave estimated positions, 80 pt short for "run".) The 60% cap, scrolling from the top, and growing from the top-left stay in `PopupController` / `PopupContentView` as today.

### Copying

- `⌘C` in the popup: `copyText()` reads `selectedRange()` of the dictionary text view, the same way it reads the collapsed text view. If nothing is selected, it copies the translation. `copyDictionarySelection` and its pasteboard check go away.
- What a selection copies: the text as shown, without the attachment characters (U+FFFC for the buttons), with one space between the columns of a row (decision 3): "measurement 'meZHərm(ə)nt", "cách đo lường danh từ measure measurement", "• the action of measuring something.". The tab stops that align the columns become spaces in the copy. This text comes from one function, used both by `⌘C` and by the text view's own Copy (right-click → Copy): override `writeSelection(to:type:)`.
- Plain text only, as today: rich text, fonts and colors are not copied.

### Accessibility

- The text view's label is "Dictionary". VoiceOver reads its text in order, as one block of text.
- The buttons keep their labels ("Hide dictionary", "Play pronunciation of ‹word›") as real `NSButton`s inside the text.
- Bullets and dividers are read as nothing. Headers are plain text; they are not marked as headings, which is the same as today.
- Found in M2: the text view's value is its whole string, so the "•" bullets and the buttons' attachment characters are in it (not hidden from VoiceOver, unlike in the SwiftUI view); hiding them would mean a value that no longer matches the text's ranges, so they stay. A text view doesn't list its subviews to accessibility, so the buttons are added to its children (their cells, the elements VoiceOver reads; the labels are set on the cells).

### What stays the same

- The collapsed popup, the "Dictionary ⌄" button, ⌥D to toggle, Esc, the speaker's behavior (`SpeechPlayer`), the data (`WordInfo`), and the limits.

## Decisions (2026-12-10, with the user)

1. **The first fix is dropped**, not merged: it would ship the pasteboard heuristic this plan removes. Until this plan ships, `⌘C` in the expanded view copies the translation, as in 0.8.
2. **Chips are text with a frame**: back-translations stay text (selectable, copied with their row), with the rounded background drawn behind them.
3. **Copied text uses spaces**, not tabs, between the columns of a row: "cách đo lường danh từ measure measurement".

## Code

```
TransPop/Popup/
  DictionaryText.swift        builds the attributed string from WordInfo (grouping, limits, attributes), and
                              gives the plain text to copy for a range (no attachment characters)
  DictionaryTextView.swift    NSTextView subclass (TextKit 2): buttons placed over their attachments,
                              chips and dividers drawn under the selection, the I-beam only over text,
                              writeSelection(to:type:) for its own Copy
  PopupContentView.swift      applyDictionary takes the text view instead of a hosting view; measures it
  PopupController.swift       copyText reads the dictionary view's selectedRange
  DictionaryView.swift        removed
```

## Tests and checks

- **Unit tests (`DictionaryText`):**
  - order and content of the sections;
  - the limits (4 / 2 / 3);
  - a word without phonetics, alternatives or definitions;
  - the plain text a range copies: attachment characters are dropped and a selection across sections copies them in order;
  - an empty selection copies the translation (through `PopupController`'s copy rule, kept as a small pure function).
- **Snapshots:** `--selftest-popup <word> --expanded [--dark] --snapshot <png>`, before and after, side by side.
  - Words: "measurement", "run" (many rows), "Floor" (no phonetics), "bank" en → ja, "chạy" vi → en, and a long term that wraps.
  - The look can't be pixel-identical (TextKit lays out text differently from SwiftUI). Differences beyond a point or two in a gap get fixed or reported.
- **In the app:**
  - select across sections and press ⌘C;
  - right-click → Copy;
  - Show less and the speaker by click and by VoiceOver;
  - scroll a long entry;
  - ⌥D toggles;
  - dark mode.
- **Performance:** measure the time from the toggle to the laid-out popup, before (SwiftUI) and after, on "run" (the largest entry). Also measure the memory the popup keeps while open. Report both numbers. Expected to be the same or lower: one text view instead of a SwiftUI hierarchy with a hosting view.

## Milestones

**M1: the text view.** Write `DictionaryText` and `DictionaryTextView` (text, buttons, chips, dividers), switch `PopupContentView` over to them, and remove `DictionaryView`. Then compare snapshots in light and dark mode and add the unit tests for the builder.

- Status (2026-12-10): M1 built. `DictionaryText` and `DictionaryTextView` replace `DictionaryView`; 6 new unit tests for the builder (order, chips, dividers, missing parts, columns, limits), 321 tests pass. Snapshots of "measurement", "run", "Floor" and "hello", light and dark, match the SwiftUI view within about 1 pt (the first line under "Definitions" sits 1 pt higher). Two differences on purpose: glosses use the full width (SwiftUI wrapped a word earlier), and a long chip wraps between words ("mensuration" moves to the next line instead of "measurem / ent"). Checked in the Debug app: both buttons are in the view hierarchy where their space is, a hit test there finds them, and Show less's action collapses the view. Clicks with a real pointer and the speaker's sound were checked by hand after M2. Found while building: the caret position before a chip lies inside the kerned gap in front of it, so chips are measured back from their end; a centered "Show less" title sat 2 pt right of the text (now left-aligned, the chevron 4 pt after it as before). Chips that wrap touched the chips above them (a line is 17 pt, a chip 16.5 pt): rows get line spacing, which TextKit 2 puts above every line but the text's first, so it comes out of the space before the row. (Unit tests added after M2 found the first value, the 4 pt chip gap alone, left wrapped chips 2.9 pt apart, since a chip's fill reaches 1 pt past the text above and below; the line spacing is now the gap plus that padding. They also found chips 3.4 pt apart side by side: the kerned gap used the space's width rounded up.) First UI test in the release build (2026-12-10) found three more, fixed: (1) on the popup's material the text view inherits a vibrant appearance (`VibrantLight` / `VibrantDark`) but doesn't draw vibrant, so gray text came out faint and chips and dividers light; it now takes the popup's plain appearance (Aqua / DarkAqua), as the popup's other gray text does (`PopupGray`). (2) Chips drawn by layout fragments covered the selection; chips and dividers are now drawn by the text view itself, which draws under its selection view (no custom layout fragments any more). (3) The I-beam showed over the whole view, buttons and padding included; it now shows only over lines of text, up to a button on the line.

**M2: copying and finish.** Make `⌘C` and the text view's own Copy use `selectedRange()`, check accessibility, measure performance, and update DESIGN.md: "Dictionary view" (built from one text view, selecting across sections, what is copied) and the popup's keyboard line.

- Status (2026-12-10): M2 built. `⌘C` copies `DictionaryText.plainText` of the selection (the translation when nothing is selected); the text view's own Copy and drags write the same plain text only. 3 new unit tests, 324 tests pass. Checked in the Debug app: a drag from the translation to the first gloss and ⌘C, then the text view's Copy, gave the same plain text and no RTF. Accessibility: the buttons weren't exposed (see "Accessibility" above), now they are, with their labels. Performance (Debug app, "run", 3 runs, against the SwiftUI view at 426237d): expanding 22–31 ms the first time (33–51 ms), median about 11 ms after (about 24 ms); memory +3.7 MB while open (+5 MB), 31.5 MB after 16 toggles (38 MB). The first M2 measurement found expanding a shown popup took about 50 MB of graphics memory for about 1.2 s: any view drawing in `draw(_:)` there (the text view, or a view under it) caused it. Chips and dividers are now layer-backed views with only a background color (and corners), under the selection view; no peak since. Checked by hand in the release build (2026-12-11): clicks with a real pointer on Show less and the speaker, the speaker's sound, and the I-beam only over text.

- Shipped in 0.9 (2026-12-11).

## Left out

- Rich text copying.
- Selecting in the collapsed popup (already an `NSTextView`).
- Other SwiftUI views in the popup (the action menu, footers, the language list): they don't hold text to select.
