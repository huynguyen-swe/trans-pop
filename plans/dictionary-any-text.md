# Plan: the dictionary for any text that has one

Status is tracked in [README.md](README.md).

## Problem

- Google has dictionary data for many compound words ("traffic light", "swimming pool", "máy tính"), but TransPop asks for it only when the text has no space (`GoogleEngine.isSingleWord`). So those never get the Dictionary button.
- With Apple as the engine, the dictionary of a single word is a separate request to Google, run next to the translation, and the popup waits for both. On a bad connection a translation that is ready can wait up to the request's 6 s timeout.

## Decisions (2026-12-28, with the user)

1. **Google engine: one request, whatever the text.** Every ⌥D or ⌥⇧D translation asks for the dictionary data in the same request. The Dictionary button shows when the answer has any (other translations or definitions), and doesn't otherwise. No check for single or compound words, and no length limit of its own.
2. **Apple engine: the translation shows as soon as Apple has it.** The dictionary request still runs next to it; when it answers with data, the Dictionary button appears in the open popup.
3. **Apple engine: only single words ask Google for the dictionary, as today.** Most selections of several words are phrases and sentences with no dictionary data, so asking would be wasted requests, and text that stays on the Mac today would go to Google. So with Apple, "traffic light" has no Dictionary button.

## Unchanged

- **Sensitive text:** the check runs before either engine. Flagged text never asks for the dictionary.
- **Live translation** shows only the translation and doesn't ask for the dictionary.
- **Phonetics of a capitalized single word** ("Floor"): Google gives them only for the lowercase form, so one more small request asks for them. This stays for single words only; a capitalized phrase ("Traffic light") doesn't ask.

## Measured (2026-12-28, curl, TLS 1.2, 4 requests each, medians)

| Text (en → vi unless said) | `translate-pa` without / with dictionary data | Size without / with |
|---|---|---|
| "traffic light" (Detect language) | 67 / 74 ms | 0.2 / 1.1 KB |
| One sentence | 72 / 63 ms | 0.1 / 0.3 KB |
| 600 characters | 79 / 67 ms | 1.0 / 1.1 KB |
| 4,500 characters | 211 / 86 ms | 6.8 / 6.9 KB |
| Japanese, 700 characters | 85 / 91 ms | 1.6 / 4.2 KB (romanization of the text) |

- No slowdown beyond the noise between requests; gtx is the same. The translation is the same with and without. (One `translate-pa` request answered HTTP 502; 16 more of the same text all worked. The app asks gtx in that case.)
- Of 11 English compound words and phrases, 8 had data: compound nouns mostly do ("credit card", "ice cream", "high school"), "in front of", "take care of" and "kick the bucket" don't. Both endpoints gave the same data.
- Sentences had none, but a few everyday phrases do ("good morning", "Thank you very much"), so they get the button.
- Japanese and Chinese sentences come with a romanization but no dictionary data. That alone doesn't show the button (`WordInfo.isEmpty` looks at translations and definitions only).

## How to build it

- **Requests and answers** (`TranslatePaEndpoint`, `GtxEndpoint` and their responses): a parameter says whether dictionary data is wanted, in place of `isSingleWord`. Live translation and flagged text pass no; text long enough to be sent in pieces doesn't ask either.
- **`isSingleWord`** stays for two things: the Apple engine's dictionary request and the phonetics of a capitalized word.
- **Cache:** whether the dictionary was asked for becomes part of the key, so a text live translation cached doesn't come back to ⌥D without its dictionary. With Google, "no data" is an answer and is cached. With Apple, a single word whose dictionary request failed isn't cached, as today.
- **`TranslationService`** with Apple: gives the translation first, then the dictionary data when it arrives.
- **Popup:** the button is added at the right end of the row, so Copy and Replace stay where they are; the translation, its selection and scroll position stay as they were. If the popup was closed or shows something else by then, the data is dropped.
- **Dictionary view:** check the header, the speaker and the layout with a phrase, in light and dark mode.
- **Docs:** `DESIGN.md` (dictionary view, engines, Google endpoints, cache), `README.md` ("for a single word").

## Tests

- Requests with and without dictionary data; a phrase with data, a sentence without, a romanization alone.
- Apple: the translation comes before a slow dictionary; phrases ask Google nothing; a late answer after the popup moved on is dropped.
- Cache: the key, and what is and isn't kept.
- Flagged text and live translation never ask.

## Milestones

- **M1:** all of the above, in one change. Done 2026-12-28.

## Results

- Unit tests pass, with new ones for each point under "Tests".
- With the real engines: "traffic light" and "Swimming pool" get the dictionary with Google, a sentence doesn't; "light" gets it with Apple, "traffic light" doesn't.
- Snapshots of the popup and the dictionary view with a phrase look right in light and dark mode.
- Not checked: a slow connection in the real app (covered by unit tests with a Google that answers late).
