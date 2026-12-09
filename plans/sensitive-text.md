# Plan: sensitive text check before sending

Status is tracked in [README.md](README.md).

## Goal

- A selection that contains a password, key or card number should not reach Google or a custom LLM by accident. Before any text leaves the Mac, TransPop checks it on the Mac. When it finds something, it **sends nothing** and asks in the popup what to do: do it on this Mac, hide the sensitive part and send the rest, or send it anyway.
- The check is plain code (patterns and checksums), not a model: a few milliseconds on every Mac, the same answer every time, unit-testable, and it can say what it found. Models were considered and not used: Apple Intelligence takes hundreds of ms to seconds, needs an eligible Mac, can answer differently each time and its guardrails refuse ordinary text; `NLTagger` finds names of people, places and organizations, which ordinary text is full of; `SensitiveContentAnalysis` is for images and video.
- Text that is sensitive by its meaning (a medical record, an internal email) is not detected: there's no format to find, and "sensitive" differs per person. Choosing Apple as the engine and turning fallback off keeps translations on the Mac.
- Everything else works as today: engines, fallback, dictionary, speaker, cache. The rules below apply only to text the check flagged.

## What is detected

| Kind | How | Shown as |
|---|---|---|
| Private key | A `-----BEGIN … PRIVATE KEY-----` block | "a private key" |
| Token with a known prefix | One table of published formats: AWS access key IDs, GitHub tokens, Slack tokens, Stripe secret keys, OpenAI and other `sk-` keys, Google API keys, JSON Web Tokens | "an API key", "an AWS key", … |
| Card number | 13–19 digits (spaces or dashes allowed) that pass the Luhn check | "a card number" |
| IBAN | Country code + check digits + account, passing the mod-97 check | "a bank account number" |
| Concealed clipboard | The copy that grabbed the text carried `org.nspasteboard.ConcealedType` (password managers set it) | "a password" |

- Not detected: email addresses and phone numbers (ordinary text has them all the time).
- **"Looks like a password" by randomness** (a long run of mixed characters with no known prefix) needs a threshold. P1 measures how often it fires on ordinary text (the README, `DESIGN.md`, the grammar and polish samples, some code and logs); it ships only if it rarely fires there, and the plan records the number and the threshold. Otherwise it's left out.
- The token table is fixed data and needs an update when a service adds a format. It lives in one place, with a test per entry.
- Grabbing via Accessibility or Services gives no concealed marker; those texts are checked by pattern only.

## The popup when something is found

```
(lock) This text looks like it contains an API key.
   …Authorization: Bearer sk-proj-•••••3f9a and then call…

   Translate on this Mac                  ↩
   Hide it and send                      ⌘↩
   Translate with Google anyway         ⇧⌘↩
                                   Esc to close
```

- The first line names the kind. The second is a short excerpt around the first finding, with the middle of the secret replaced by •, so the user sees where it is without the secret on screen.
- Three choices, one key each, no letter keys (one beat faster than a list):

| Key | Translate (Google) | Fix grammar / Polish (custom LLM) |
|---|---|---|
| ↩ | Translate on this Mac (Apple) | Fix grammar on this Mac / Polish on this Mac (Apple Intelligence); without Apple Intelligence: Fix spelling only on this Mac |
| ⌘↩ | Hide it and send | Hide it and send |
| ⇧⌘↩ | Translate with Google anyway | Fix grammar with ‹LLM host› anyway / Polish with ‹LLM host› anyway |

- Esc closes; clicks work. A choice that can't run is dimmed with the reason under it: Apple has no installed pair ("Apple can't translate ‹from› → ‹into› on this Mac."), or the whole text is the secret, so hiding it leaves nothing to send.
- No remembered choice: every flagged text asks again (remembering would mean keeping the text, or a trace of it).
- Only paths that would send the text ask. Apple as the translation engine or Apple Intelligence for Fix grammar and Polish don't ask; Copy and Replace never ask.
- Asks on every path that sends: ⌥D, the action menu (translate, Translate to…, Fix grammar, Polish), the menu bar items, the Services menu, and actions on text read from a screen area (checked when the action is picked; reading stays on the Mac).

## Flagged text afterwards

- **No fallback.** If the engine that runs (Apple after ↩, Google or the LLM after ⌘↩ / ⇧⌘↩) fails, the popup shows its error and the choices still possible. It never moves on to the other engine by itself.
- **No Google dictionary request** for a flagged single word; the speaker uses the macOS voice only.
- **Not cached**: the translation cache never holds flagged text or its result.
- **Source label**: results of flagged text get one small gray row at the bottom right, under the footer (11 pt, tertiary color): "Processed by Apple Translation on this Mac", "Processed by Apple Intelligence on this Mac", "Processed by Google · API key hidden", "Processed by ‹LLM host› · API key hidden", "Processed by Google" (after ⇧⌘↩). Other popups are unchanged; fallback stays unannounced there.

## Hide it and send

- Each finding is replaced by a placeholder before sending; the answer must contain each placeholder exactly once, and TransPop puts the originals back. The result shows the restored secret with a light gray background so it's clear which part was not sent. Copy and Replace use the restored text.
- If a placeholder is missing, repeated or changed in the answer, the popup says the hidden part couldn't be put back and offers ↩ and ⇧⌘↩. It never guesses where the secret goes.
- **The placeholder form is measured, not picked by eye**: P1 sends a set of sentences with a few candidate forms through Google (several target languages, including vi, ja, zh-CN) and through the custom LLM prompt, and keeps the form that comes back unchanged most often. The plan records the result. For the LLM, the prompt says to keep placeholders, and the output rules check them.

## Settings

- One switch under Translation (or a small Privacy group): **"Check for sensitive text before sending"**, on by default, with the line "Passwords, keys and card numbers are kept on this Mac unless you choose to send them." Off: no check, everything works as before this plan.

## Code

- **One module, `TransPop/Privacy/`**, the only place that knows what's sensitive. The rest of the app calls it and never matches patterns itself:
  - `SensitiveTextDetector` (`nonisolated`, value type): `findings(in text: String, concealed: Bool) -> [SensitiveFinding]`, each with its kind and range. Regular expressions compiled once; the token table, the Luhn and mod-97 checks inside.
  - `SensitiveTextMask`: `hide(_ text:, findings:) -> MaskedText` (text with placeholders + what to put back) and `restore(_ answer:, from:) -> String?` (`nil` when a placeholder is missing, repeated or changed).
  - Unit tests for every kind, false-positive cases (version numbers, dates, order numbers, hashes in prose), masking and restoring.
- **Grabbing:** `PasteboardGuard` reports whether the copied item carried `org.nspasteboard.ConcealedType`; the grabbed text carries that flag to the check.
- **Where it runs:** once per request in `AppDelegate`, before `translate` / `rewrite` pick an engine, on the text after `TextPreprocessor.prepare`. When the setting is off or the chosen path stays on the Mac, it doesn't run.
- **Engines:** `TranslationService` gets a per-request "sensitive" flag: no fallback, no dictionary request, no cache. Fix grammar and Polish take the engine chosen in the popup for this request only; the Settings choice doesn't change.
- **Popup:** a new `PopupState` for the warning (kind, excerpt, the three choices and which are enabled). `PopupPanel.sendEvent` only hands keys without ⌘ to the popup, so ⌘↩ and ⇧⌘↩ go through `performKeyEquivalent`, next to ⌘C and ⌘R. The source label is a footer row shown only when the result carries a source.
- **Performance:** the check runs on every request that would send text, so it must stay well under the popup's own work. P1 measures it on 20,000 characters (the preprocessor's cap) and records the time; it runs on the text already in memory, makes no calls into other apps and keeps nothing.

## Milestones

1. **P1 Detector and masking:** the `Privacy` module, its unit tests, the concealed-clipboard flag, the measured time, the randomness decision, the placeholder measurement. `--selftest-sensitive "<text>"` prints the findings, the masked text and the time. Done when: tests pass; the numbers are in this plan.
2. **P2 Popup and flows:** the warning state, keys and clicks, the three choices on every path listed above, no fallback / dictionary / cache for flagged text, the source label, the error states. `--selftest-popup-sensitive <case> [--dark] --snapshot <png>` for the warning, a hidden-and-restored result, and an error. Done when: each path asks and each choice works, live on this Mac; snapshots in light and dark.
3. **P3 Settings and docs:** the switch, `DESIGN.md` (a "Sensitive text" section; Engines, fallback, cache and popup notes say what changes for flagged text), README (features, privacy), CLAUDE.md debug flags. Done when: docs say what the app does; tests pass.

## Decisions (2026-12-09)

- The check is code, not a model.
- No remembered choice.
- Hide it and send is in from the start.
- One switch to turn the check off; no separate "keep everything on this Mac" switch (fallback, dictionary and speaker behave as usual for text that isn't flagged).
- The source label appears only on results of flagged text.
- Keys: ↩ on this Mac, ⌘↩ hide it and send, ⇧⌘↩ send anyway; the labels name the action ("Translate with Google anyway", "Fix grammar with ‹LLM host› anyway").
- These change earlier decisions in `DESIGN.md` for flagged text only: "The engines never stand in for each other" (↩ picks Apple Intelligence for one request when a custom LLM is chosen; text too long for Apple Intelligence shows its usual length error), ⌥D's one-press result, fallback, the Google dictionary for Apple translations, and the translation cache.

## Left out

- A list of apps whose text never leaves the Mac.
- Detecting text that is sensitive by meaning.
- Email addresses and phone numbers.

## Open questions

- How long should the LLM host be before the label shortens it in the middle?
