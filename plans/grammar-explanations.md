# Plan: explain grammar fixes

Status is tracked in [README.md](README.md).

**Investigating.** Nothing is built yet. This file records what was tried and what to find out before deciding whether to build it.

## Idea

Fix grammar today shows only what changed (`TextDiff`: removed words struck through, added words green). The idea: also say **why** each change was made, so the user learns the rule ("'people' is plural, so 'were'"). Useful most for people writing in a language that isn't their own.

The question to answer first: are the on-device model's explanations right often enough? A wrong explanation is worse than none for someone learning.

## Tried so far (2026-12-15, MacBook M4, macOS 27, Apple Intelligence)

A small command-line program outside the app (not in the repository) with the same model settings as `AppleIntelligenceModel`:
- `SystemLanguageModel(guardrails: .permissiveContentTransformations)`;
- greedy sampling, one session per request;
- guided output, a `@Generable` answer: the corrected text and a list of fixes, each with the wrong words, the right words and a short explanation for a learner.

Unlike the app's Fix grammar, it used no tagged prompt and no named mistake list: the instructions were only "Fix the grammar of the user's text and explain each fix."

**Short sentences** (2.9–4.2 s each, the first one including the model's start):

| Input | What came back | Problems |
|---|---|---|
| "She don't like apples and he have went to school yesterday." | "She does not like apples and he went to school yesterday." | Fix right. The reason for don't → does not says "don't" is for plural subjects ("I don't" is right). The reason for "have went" mixes in "have gone". |
| "If I would have known, I would of came earlier. Me and him was late." | "If I had known, I would have come earlier. I and he were late." | "I and he" still isn't natural ("He and I"). No entry for would have known → had known or came → come. The reasons for him → he and was → were make no sense (calls "were" a pronoun). |
| "The informations you gave me was very usefull, but I am agree with you only partly." | "The information you gave me was very useful, but I am in agreement with you only partly." | The reason for "informations" is wrong (the real one: an uncountable noun). "usefull" → "useful" has no entry. The reason for "I am agree" is wrong. |
| "Ich habe gestern nach Berlin gefahren und er gehen zur Schule." (German) | "Ich habe gestern nach Berlin gefahren und er geht zur Schule." | Missed the main mistake (motion verbs take "sein": "bin gefahren"). Entries point at the wrong words ("er → geht"), one is "er → er". |

**A paragraph** (9.7 s, 371 characters, one mistake in almost every clause):
- The corrected text was good.
- 8 explanations; 7 were right and easy to follow (go → went because of "Yesterday", was → were because "people" is plural, comeback → come back, …).
- 1 wrong reason: don't mind → didn't mind "because of 'After that'". The real reason is reported speech after "told me".
- 5 fixes in the text had **no explanation**: vegetable → vegetables, tell → told, eat → ate, "very long time" → "very long", "a free time" → "free time".
- One mistake wasn't fixed: two sentences joined by a comma ("…near the market, the food was…").

**So far:**
- The model can explain, and with common English mistakes most explanations are right.
- The list of fixes it writes doesn't match the text it corrects: fixes go unexplained, and entries point at the wrong words.
- Some reasons are wrong, sometimes plainly so, and more often outside English.
- Time: ~3 s a sentence, ~10 s a paragraph. Today's Fix grammar answers in 0.4–1.5 s, so explanations cost several times more.
- Writing Tools' Proofread (built into macOS) is announced with explanations of its edits, so this isn't something macOS lacks.

## To find out before deciding

1. **Explain the app's own changes instead of letting the model list them.** Run Fix grammar as today, take the changes from `TextDiff`, then ask the model to explain each given change (old words, new words, the sentence around them). Every change then gets exactly one entry, at the right words. To measure: whether the reasons get better, and the time (one request for all changes, or one per change).
2. **A sample set with known reasons**, like `--selftest-grammar-samples`: English mistakes of each kind the Fix grammar instructions name, plus a few other languages the model supports. Count right, wrong and missing reasons, by hand at first.
3. **Name the kinds of mistakes** in the instructions, as Fix grammar does (plan 3 found the model follows a named list better), and maybe let the model choose a kind from a fixed list (`@Generable` enum) before writing the reason, so reasons stay on known rules.
4. **The custom LLM** with the same samples, to see how much a larger model changes the picture. If only large models explain well enough, explanations might be offered only with a custom LLM.
5. **macOS 26**: not tried.
6. **Context**: explanations add output tokens; check that a 2,000-character piece with its explanations still fits the 4,096-token context, or explain fewer changes per request.

## Open questions for the UI (not discussed yet)

- Where explanations appear: under the marked text as a list, or on hover over a change, or behind a "Why?" button so the fast Fix grammar stays as fast as today.
- Whether they are always fetched or only when asked (a second request after the fix).
- Which languages get them: only where the measurements say they are right often enough.
