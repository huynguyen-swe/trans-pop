# Rolling subtitles in live translation (plan 14)

Status: done 2026-12-26 (written 2026-12-21 from the user's report and screen recording; approach A chosen; settled 2026-12-25; M0 measured, decision 6 settled and M1 built 2026-12-25; the user tried it live 2026-12-26: see "After the first live use"; M2 built 2026-12-26, tried live by the user and accepted).

## Goal

Live translation of a screen area (plan 10) reads well with ordinary subtitles, where a whole block of text replaces the last one. With subtitles that roll, such as YouTube's automatic captions, the translation repeats itself and jumps around, and is hard to read (reported by the user 2026-12-21). Make rolling subtitles read as calmly as ordinary ones: each sentence translated once, shown once, and kept in place while the next one comes in.

## What happens today

YouTube's automatic captions, seen in the user's recording (14.6 s, two lines, frames looked at twice a second):
- **A word is added about every half second** at the end of the bottom line.
- **When the bottom line is full, the top line goes and the box rolls up.** The window often holds the end of one sentence and the start of the next ("weirder taste than me. Chrysler Baron. / All all praise").
- Speaker changes are marked with ">>". These captions had punctuation; many automatic captions don't.

Plan 10's `LiveTextTracker` counts a text as new when it reads differently on 2 frames in a row (at 3 frames a second), then `LiveAreaSession` translates the whole text read and replaces the box. With rolling captions that is every time the text holds still for two frames: 5–11 changes in the 14.6 s recording, depending on which moments are read (measured in M0; the first version of this plan guessed about 25). In between, while words come quickly, nothing new shows for up to 4 s. So:
- **The translation jumps:** each one is of a different half sentence, and a half sentence's word order changes from one translation to the next (more so into Vietnamese).
- **It repeats:** the same sentence stays in the window over several roll-ups, so it is translated and shown again and again.
- With Google, each of those changes is a request.

## Proposal (approach A, chosen 2026-12-21)

**Stitch the reads into one running text, and translate whole sentences, each once.**

1. **Tell rolling text from ordinary subtitles**, per change, with no setting: a read that continues the previous one (the same words with more at the end, or the previous read's last words at its start after a roll-up) is rolling. A read that shares nothing with the previous one is an ordinary subtitle and goes the plan 10 way, unchanged.
2. **Stitch:** rolling reads are merged into one running text by their overlap (compared with the tracker's key: case and punctuation ignored; character by character since M0).
3. **Cut sentences:** a sentence is finished at ". ? !" or at ">>" (a new speaker). Each finished sentence is translated once, through the same path as plan 10 (`LiveTranslator`: the live engine, the cache, the sensitive text check with hide-and-send).
4. **Show** the last two translated sentences in the box: a new one is added at the bottom and the older one moves up; nothing already shown changes.
5. **The unfinished sentence** isn't translated until it ends; its original shows in gray (decision 4).

What it costs: a sentence's translation shows only once the sentence is finished (on screen, then translated), so it lags by about the rest of the sentence. In exchange nothing jumps, nothing repeats, and there is one request per sentence (M0: 6–7 for the recording, against 5–11).

## Shared with plan 12 (live captions)

Captions of speech have the same shape: words arrive one by one, a sentence is translated once it ends, the box shows the last few lines. The sentence cutting and the box's way of adding lines should be one piece of code used by both. Plan 12's open question (its decision 4: whether the unfinished sentence shows in gray) was the same question; decision 4 below answers it for both.

## Decisions (2026-12-25, with the user)

1. **Misreads:** OCR reading one word differently breaks an exact overlap, so one or two differing words are allowed when stitching. M0: counted in characters instead, up to 20 % of the overlap, because a misread can also split a word ("that's" → "that s"); see the results. If nothing matches, start again from the new read, as an ordinary subtitle.
2. **"Translation and original":** each sentence's original shows above its own translation.
3. **">>":** dropped from what is translated and shown (it is a marker, not words), but kept as a sentence break.
4. (Replaced 2026-12-26: only with "Translation and original", see "After the first live use".) **The unfinished sentence shows in gray**, its original, under the translations, on **one line** holding its newest words, so the box doesn't change height as words arrive. In both Show modes. The box usually covers the original subtitles, so without it a long sentence would look like the app had stopped. Same answer for plan 12 (its decision 4).
5. **The box keeps the last two translated sentences.** A translation only shows once its sentence has ended, so with one, a short sentence could be replaced before it is read.
6. **Captions without punctuation** are cut at a pause of 1 s, or at 16 words, only while they show no sentence punctuation (chosen 2026-12-25 from M0's numbers, see "M0 results"). Both values come from one recording with its punctuation taken out and a made video; to confirm on a real recording without punctuation.

## Milestones

- **M0: measure on recordings, no UI.** A debug self-test that plays a video file through the live path offline: frames from the file (AVFoundation, at plan 10's 3 frames a second), Vision's reading, the tracker, the stitching and the sentence cutting, and (optionally) the translation, printing each step with its time. The user's recording is the first sample; it stays on the Mac and is never committed (it is someone else's video). Then: how often the rolling detection is right on rolling and on ordinary subtitles, how much later a translation shows than with plan 10, how many requests it saves, and candidates for the no-punctuation cut (decision 6).
- **M1: build it** in live translation of a screen area, with unit tests on the stitching and cutting (rolling reads, roll-ups, misreads, ">>", ordinary subtitles unchanged), DESIGN.md ("12. Live translation"), README.
- Plan 12's M1 then reuses the sentence cutting and the box behavior.

## M0 results (2026-12-25)

Code: `TransPop/LiveArea/RollingText.swift` (the stitching and cutting), `LiveVideoSelfTest.swift` (`--selftest-live-video <file>`), `RollingTextTests.swift`. Samples: the user's recording, read at five different phases of 3 frames a second, and five videos made from our own text (ordinary subtitles; rolling ones with and without punctuation, in two lines and in one, at 170 and 260 words a minute). Languages: English into Vietnamese, with Apple.

**The recording, as read**

| | Plan 10's tracker | Rolling text |
|---|---|---|
| Translations | 5–11, of the whole window each time | 6–7, each sentence once |
| Shown again or half-finished | most of them | none, at any phase |
| After a sentence's last word appears | – | 0.3 s (0.7 s at most), then the translation (0.3–0.5 s) |

- The longest sentence took 6 s to be written, and nothing new is translated during that time: the gray line (decision 4) matters.
- **Rolling up is what causes misreads:** the top line is cut off while it moves ("orrysier baron.", "ine … car that s ever been made."). The largest difference accepted was 16 % of the overlap; the limit is 20 % (`RollingText.maxDifference`), chosen from this one recording.
- A read can only continue the text from the start of one of its lines, since the box rolls by whole lines.
- ">>" is also read as "»>".
- **Abbreviations** ("Mr.", "U.S.") don't end a sentence: the system's sentence tokenizer knows them, asked with a word added after the full stop (~0.2 ms). It misses some ("St.", "p.m.").
- A misread that holds for two frames is translated as read ("miaht", at one phase), as in plan 10.

**The made videos with punctuation:** every sentence once and whole, 0.3 s after its last word, including at 260 words a minute and in an area of a single line (where a full line is replaced by the next, and the sentence goes on).

**Ordinary subtitles:** the same texts at the same moments as plan 10's tracker (15 subtitles). Two cases are taken as rolling, both harmless: a subtitle that is built up ("I was" → "I was wrong.") and one that keeps its second line as the next one's first (the kept sentence is reported again with the new one; it comes from the cache).
- Left for M1: a built-up subtitle without punctuation would wait for the next text. The pause rule below covers it.

**Without punctuation** (the recording with its punctuation taken out, and a made video)

| Rule | Recording (47 words, almost no pauses) | Made video (1.5 s pauses between sentences) |
|---|---|---|
| Pause of 2 frames (0.7 s) | cut in the wrong places, up to 27 words | right |
| Pause of 3 or 4 frames (1–1.3 s) | 0 or 1 cut: nothing translated for most of it | right |
| Pause of 5 frames or more | no cut | sentences run together |
| Scrolled out | 2.3–2.6 s late on average | 4.4 s late |
| New line | every 6–9 words, mid-sentence; reads badly | the same |
| 12 words | cut mid-sentence; better than lines | the same |
| **Pause of 3 frames, or 16 words** | 3 pieces, reads best of those that translate all along | right, except one sentence of 17 words cut before its last word |

**Chosen (decision 6):** cut at a pause of 1 s, or at 16 words, only while the captions show no sentence punctuation (with punctuation, a speaker's 1.3 s pause in the recording would cut a sentence in two, and a sentence can be longer than 16 words). A length limit always cuts some sentences in two; without pauses or punctuation nothing in the text says where they end.

**Not known yet**
- Real captions without punctuation: the made video's pauses were written by us, so it shows that the rule works, not that real speakers pause like that. A recording is needed to confirm the two values.
- Other languages (Japanese is only in a unit test), other sites' live captions that correct earlier words, and the stitching's own CPU time (expected to be small next to reading a frame).

## M1 (built 2026-12-25)

Now in the app; how it works is in `DESIGN.md` → "12. Live translation". `RollingText` decides for every text, `LiveTextFollower` translates and orders the sentences, `LiveBoxContent` is what the box shows, `LiveTranslationBox` draws it.

Settled while building:
- **The two values of decision 6 are doubled for text with punctuation** (2 s, 32 words), instead of not applying: otherwise a run-on sentence, or an ordinary subtitle built up in two steps without a full stop, would wait for the next text.
- Words are counted with the system's word tokenizer in text written without spaces.
- The gray line starts again when it is full, as captions do.
- The last sentences stay 3 s once the captions are gone (chosen, not measured).
- A still picture is handled (no frames come then), also for ordinary subtitles.
- The rules "scrolled out" and "new line" were measured in M0 and removed from the code.

Checked: unit tests, the recording and the five made videos replayed offline, the box in snapshots. **Not checked yet:** a real run on the screen, and real captions without punctuation.

## After the first live use (2026-12-26)

The user ran M1 on real captions and reported:
1. **Waiting for the sentence to end, then losing its translation soon after, leaves too little time to read it.**
2. **The original in gray shouldn't always show.** Decided by the user: only when Show is "Translation and original". Not built yet.

**What M1 does with the made videos** (170 and 260 words a minute): a sentence's translation comes 2–6 s after its first word, all at once, and stays 3–10 s; the short times are when short sentences follow, since two sentences are kept whatever their length. So half of the time is spent waiting, and reading only starts when the next sentence is already coming.

**Measured: translating the sentence while it grows** (Apple, English into Vietnamese, 8 sentences, translated again every 4 words): 77 % of the words already shown stay where they are at the next step, 83 % when the last two words of an unfinished translation are held back (they change the most). ~0.4 s a translation. Small sample; languages with a different word order (Japanese, Korean, German) will change more.

**Settled with the user (2026-12-26):**
1. **Translate while the sentence is being written**, every 4 new words, replacing only that sentence's translation; the last two words are held back until it ends. When it ends it is translated a last time and never changes again. The user reads along instead of waiting. Differs from plan 10's jumping: only the last sentence can change, and finished ones stay.
2. **Keep by room, not by number of sentences:** 4 lines that move up only when a new line is needed, so a short sentence doesn't push a long one out.
3. **Gray original only with "Translation and original"**, above each sentence's translation, the unfinished one included. "Translation only" shows no original at all.
4. **Google the same way**, with no rule of its own: about 3–4 requests a sentence instead of one, and being limited is accepted.

**M2, built 2026-12-26.** How it works and what was measured is in `DESIGN.md` → "12. Live translation". Settled while building:
- Rolling text is left-aligned: centered, every new word would move the line.
- With "Translation and original" the limit is 8 lines, 4 of them translations.
- With Google and the sensitive text check on, numbers at the end of an unfinished sentence wait for what follows.
- Unfinished sentences aren't cached (the cache holds 50 texts and is shared with ⌥D).

The user tried M2 live and accepted it (2026-12-26). Added the same day at their request: the area's outline isn't drawn over the translation, and Settings → Transparency for the darkened area (both in `DESIGN.md`).

**Not checked yet:** Google with this many requests, languages with another word order, real captions without punctuation.

## Left out

- A setting to choose the mode by hand (the detection is automatic; add one only if M0 shows it guesses wrong too often).
- Reading YouTube's caption track directly instead of the screen (would tie TransPop to one site).
