# Plan: Google translations from the Translate extension's endpoint

Status is tracked in [README.md](README.md).

## Goal

- Google translations in TransPop match what Google's own Translate browser extension shows. Today TransPop calls the key-less gtx endpoint, which runs an older model: "Apple company" → "công ty táo", where the extension and translate.google.com give "Công ty Apple".
- The extension calls a different endpoint, `translate-pa.googleapis.com/v1/translate`, with an API key written into its scripts. TransPop calls it the same way, with that key, and keeps gtx as the fallback.
- For the rest of the app nothing changes: there is still one translation engine called "Google", with the same engine fallback to Apple, cache, popup and sensitive text check. Which Google endpoint answered is the Google engine's own business.

## What was found (2026-12-09)

**The extension.** Google Translate for Chrome, version 2.0.18, downloaded from the Chrome Web Store (the same package the user has in Edge). Its selection bubble (`bubble_compiled.js`, class `trans.common.TranslationAPI`, method `getSingleResult`) sends:

```
GET https://translate-pa.googleapis.com/v1/translate
    ?params.client=gtx&query.source_language=auto&query.target_language=vi&query.display_language=en
    &query.text=<text>&data_types=TRANSLATION&data_types=SENTENCE_SPLITS&data_types=BILINGUAL_DICTIONARY_FULL
    &data_types=ROMANIZATION_SOURCE&data_types=ROMANIZATION_TARGET&key=<key>
```

The key comes from `getApiKey()`, a function that returns a fixed string. The same key is used for the extension's text-to-speech and language list requests. The old paths (`/translate_a/single`, `/translate_a/t`) are still in its code, but the bubble doesn't call them. Without a key the endpoint answers 403.

**Models.** gtx (`translate.google.com` and `translate.googleapis.com`) and `clients5.google.com/translate_a/t?client=dict-chrome-ex` all report the model `en_vi_2023q1` and translate alike. `translate-pa` answers like translate.google.com:

| Text (en → vi) | gtx | `translate-pa` |
|---|---|---|
| Apple company | công ty táo | Công ty Apple |
| I'm going to run the numbers again before we ship it. | Tôi sẽ chạy lại các con số trước khi chúng tôi gửi nó. | Tôi sẽ tính toán lại một lần nữa trước khi giao hàng. |
| The meeting was pushed back to next week because … | Cuộc họp đã bị lùi lại sang tuần sau … | Cuộc họp đã được dời sang tuần sau … (translate.google.com) |
| Mercury | Thủy ngân | Sao Thủy |
| Windows | cửa sổ | Windows |

translate.google.com itself (its `batchexecute` RPC `MkEWBc`) gives the newer model only with the page's session; the same RPC sent without it answered with the old model. Not used.

**Dictionary data** (`BILINGUAL_DICTIONARY_FULL`, `MONOLINGUAL_DEFINITIONS`, `EXAMPLE_SENTENCES_SOURCE`, `ROMANIZATION_SOURCE`, with `query.display_language` = the target language): for "run", "hello", "Floor", "Mercury" (en → vi), "bank" (en → ja) and "chạy" (vi → en), the same entries in the same order as gtx, the same part-of-speech labels in the target language ("động từ", "名詞"), the same definitions, examples and phonetics. As with gtx, a capitalized word ("Floor", "Mercury") has no phonetics. Field names differ: `bilingualDictionary[].entry[].reverseTranslation`, `definitions[].entry[].gloss/example`, `sourceExamples`, `sourceTransliteration`. Invalid data type names (`BILINGUAL_DICTIONARY`, `DEFINITIONS`, `EXAMPLES`) get 400.

**Request and answer.**

- Without the extension's `Content-Type: application/json+protobuf`, the answer is keyed JSON: `{"translation": "Công ty Apple", "sourceLanguage": "en", ...}`.
- A form POST gets 400. A POST with `X-HTTP-Method-Override: GET` (how Google APIs take a GET whose URL would be too long) and the key in an `X-Goog-Api-Key` header works, also with 4,500 characters.
- Language codes are the gtx ones: `zh-CN`, `zh-TW`, `iw`, `tl`, `no` and `auto` tested.
- A wrong key: 400 with reason `API_KEY_INVALID`; no key: 403.
- Timing, the same sentence, 5 runs over TLS 1.2: `translate-pa` 212–324 ms, gtx 212–499 ms. `translate-pa` answers over TLS 1.2 and 1.3. (Side finding on 2026-12-10: gtx answered **curl** over TLS 1.3 with 429 and over TLS 1.2 with 200, so the TLS 1.3 filter now hits command-line tools too.)

**Line breaks.** `translate-pa` sometimes turns a single line break after a sentence into a blank line; gtx keeps it:

```
Steps:\n1. Open the app.\n2. Press the key.\n\nThen wait.
gtx:          Các bước:\n1. Mở ứng dụng.\n2. Nhấn phím.\n\nSau đó chờ.
translate-pa: Các bước:\n1. Mở ứng dụng.\n\n2. Nhấn phím.\n\nSau đó chờ.
```

After the preprocessor, single line breaks are left only before list items, so this shows up in lists.

## Decisions (2026-12-10, with the user)

1. **`translate-pa` for the translation and the dictionary.** One request per word, as with gtx today. Each endpoint has its own request builder and response parser (its own type); both produce the same `Translation` / `WordInfo`.
2. **When `translate-pa` fails, gtx answers**: HTTP 429, other HTTP errors, an unexpected answer, or a network error. Not when offline or timed out (gtx would fail the same way). `translate-pa` and gtx are **one engine, "Google"**: if both fail, the Google engine has failed, and with "Use the other translation engine when one fails" on, Apple answers as today.
3. **Rejected key** (401/403, or 400 with `API_KEY_…`): gtx answers, and the Google engine uses gtx alone until TransPop restarts or a week has passed (for a Mac where TransPop runs for weeks), then tries `translate-pa` again. In memory only.
4. **The step from `translate-pa` to gtx is always on**: not tied to the fallback switch, and not shown in the popup.
5. **No setting** to turn `translate-pa` off.
6. **POST with `X-HTTP-Method-Override: GET`** and the key in a header: the text and the key stay out of the URL, as with gtx today.
7. **Line breaks as gtx gives them**: the result keeps the source's line breaks. When the translation has as many lines as the source, it gets the source's line breaks back; otherwise it stays as it came (confirmed 2026-12-10).
8. **One Google engine module.** The rest of the app calls it for translations and for dictionary data (also when Apple translates a word: its dictionary request goes through the same module, `translate-pa` first, gtx on failure). The endpoints, their formats, the fallback and the "gtx only for a week" state live inside it.
9. **Text the sensitive text check flagged**, when the user sends it to Google, goes the same way.
10. **The key is written in the code**, in one file for every key bundled with the app (`BundledKeys`), with full notes: where it came from, the version and date it was read, what it is used for, what happens when it's rejected, how to update it. Future bundled keys of other services go there too: this file is the one place in the repository for keys written into the code. The repository is public, so the key is visible there. GitHub push protection may block the push because the key matches its Google API key pattern; the user allows it on GitHub (decided 2026-12-10), and GitHub may report it to Google.
11. **No key reading at runtime** (decided 2026-12-10). `getApiKey()` is a JavaScript function inside the extension that returns a fixed string; a native app can't call it, only read the string from the extension's code. When Google rejects the key, gtx answers (decision 3) and the next release carries the new key, read by hand from the extension. Not chosen: reading it from the extension installed in Chrome or Edge (only for users who have it, another app's data, a folder per browser and profile) or downloading the extension package from the Chrome Web Store (about 1.1 MB to unpack, breaks if the function is renamed). Google's website translate widget has keys too, but for another endpoint: see "Future work".

## Code

```
TransPop/Translate/Google/
  GoogleEngine.swift            the module's interface: translate(_:from:to:) (with dictionary data for words),
                                dictionary(for:from:to:) (for Apple's words); picks the endpoint, falls back,
                                keeps the "gtx only until" date
  TranslatePaEndpoint.swift     request (POST + method override, key header) and errors (keyRejected)
  TranslatePaResponse.swift     answer → Translation / WordInfo, line breaks kept
  GtxEndpoint.swift             today's GoogleGtxTranslator request code (incl. the lowercase phonetics retry)
  GtxResponse.swift             today's gtx parser
TransPop/App/BundledKeys.swift  every key shipped in the app, each with its notes
```

- `TranslationService` and `AppDelegate` know only `GoogleEngine` (behind the `Translator` protocol plus the dictionary call, so tests keep their stubs). `GoogleGtxTranslator` disappears as a public name.
- The lowercase phonetics retry for capitalized words applies to both endpoints (both lack phonetics for "Floor").
- When both endpoints fail, the popup shows the last attempt's error (decided 2026-12-10).
- Speech (the speaker button) stays on the key-less `translate_tts` endpoint; the extension uses `translate-pa`'s `textToSpeech` with the same key, not part of this plan.
- Debug: `--selftest-service` prints which endpoint answered; a new `--selftest-google-endpoint translate-pa|gtx "<text>"` calls one endpoint directly, to compare them.
- Rules for CLAUDE.md: keys written into the code live only in `BundledKeys.swift`; how to read a new key from the extension.

## Milestones

**M1: Google engine module.** The files above, the fallback rules, the "gtx only for a week" state, line breaks, `BundledKeys`; `TranslationService` and `AppDelegate` moved onto it. Unit tests: both parsers from recorded answers, the request shape, every fallback case, the rejected-key state and its week, line breaks, Apple's word dictionary through the module. Measured in the app: the table above again, words (dictionary view), a list, the bad-key path, timing. DESIGN.md: "Engines", a new "Google `translate-pa` endpoint" section, gtx described as the fallback; README; CLAUDE.md.

- Status (2026-12-10): M1 built. 314 unit tests pass. Measured in the Debug app (TLS 1.2): `translate-pa` "Apple company" → "Công ty Apple" (225 ms), "Mercury" → "Sao Thủy", "run" with 48 other translations, 24 definitions and its phonetics (199 ms), "Floor" with "flôr" from the lowercase retry; gtx 174–230 ms for the same words, unchanged; a list keeps its single line breaks. One `translate-pa` request in the app got HTTP 502 and gtx answered. The bad-key path is covered by unit tests on Google's recorded `API_KEY_INVALID` answer, not run against Google from the app. Apple translating "Mercury" with its dictionary through the engine: 865–1,168 ms in a fresh process (Apple's own first use included).

- Shipped in 0.8 (2026-12-10). Also in that release: Unicode line and paragraph separators (U+2028, U+2029) become line breaks before translating, since translate-pa turns them into spaces.

## Left out

- translate.google.com's `batchexecute` RPC (needs the page's session).
- The extension's `application/json+protobuf` answer format (keyed JSON is enough).
- Telling the user which endpoint answered.

## Future work: the website widget's key with `translateHtml` (investigated, not built)

Found and tested on 2026-12-10 while looking for a way to get a key without the extension. Not part of this plan: it would mean HTML handling, a positional answer format, a second endpoint for dictionary data and reading Google's minified code, for a key that renews itself. Worth another look if the extension's key gets rejected often.

`translate.googleapis.com/translate_a/element.js` (3.5 KB, the script websites embed) names a second script, `…/translate_http/_/js/…/m=el_main` (328 KB), which holds two keys **other than** the extension's. Each key works on one endpoint only:

| Key | `/v1/translate` | `/v1/translateHtml` |
|---|---|---|
| Extension | works | "The caller does not have permission" |
| Widget key 1 | "The caller does not have permission" | works |
| Widget key 2 | no permission | no permission |

So the widget doesn't renew the extension's key: it gives a key for **another endpoint**, `translateHtml`:

```
POST https://translate-pa.googleapis.com/v1/translateHtml
X-Goog-Api-Key: <widget key>
Content-Type: application/json+protobuf

[[["<html text>", ...], "auto", "vi"], "te_lib"]   →   [["<translated html>", ...], ["en", ...]]
```

- Same newer model: "Công ty Apple", "Sao Thủy", "Tôi sẽ tính toán lại một lần nữa trước khi giao hàng." Timing 239–473 ms (5 runs, TLS 1.2). `zh-TW`, `iw`, a given source language and 4,500 characters work. A wrong key: 400 `API_KEY_INVALID`.
- Translation only: no dictionary data, no phonetics (a word gets just "chạy").
- The text is HTML: line breaks become spaces ("Các bước: 1. Mở ứng dụng. 2. Nhấn phím. …"), `<fast>` is taken as a tag, and `& < "` come back as `&amp; &lt; &quot;`. Workable: escape the text, send line breaks as `<br>` (they come back as `<br>` followed by a space), unescape the answer. Sending each line as its own item also keeps lines, but loses the context between them ("Then wait." alone → "Vậy thì hãy đợi.", with the text before it → "Sau đó chờ.").
- Possible uses: a second step between the extension's endpoint and gtx (`/v1/translate` → `translateHtml` → gtx), or `translateHtml` as the main endpoint with its key read at runtime from the widget scripts (no key in the repository), with dictionary data from gtx or the extension's endpoint.

Cost and risks, estimated 2026-12-10:

- About 250–350 lines plus tests: reading the key (two requests, the script URL's JavaScript escapes, picking the key next to `"X-goog-api-key"` out of the two), keeping it in UserDefaults and fetching again only after a rejection (at most once a week), HTML escaping and entities, the positional answer and its `[code, "message"]` errors.
- Per translation, the same time as `/v1/translate`. Reading the key: about 330 KB in two requests (~300–600 ms) plus a few ms of searching off the main thread, only when there's no stored key or it was rejected.
- The widget key is a browser key: it works today without a `Referer`; if Google restricts it to websites, TransPop would have to fake one, which it won't do.
- It depends on Google's minified code (variable names change with every build; `"X-goog-api-key"` and `_loadJs` look stable). If reading fails, gtx answers with the older model, silently.
- Not measured yet from the app bundle over TLS 1.2 (curl over TLS 1.2 got 200).
- The scripts are only searched as text, never run (no JavaScriptCore).
