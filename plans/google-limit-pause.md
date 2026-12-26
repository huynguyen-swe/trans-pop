# Pause live translation while Google limits TransPop (plan 15)

Status is tracked in [README.md](README.md). Taken from plan 13 on 2026-12-26, when that plan was closed. Nothing here is settled yet: discuss it with the user before building.

## Problem

When both Google endpoints refuse or fail (`translate-pa`, then gtx), the live translation box shows the error in gray ("Google is limiting requests. Try again in a few minutes."), and the run goes on: every new text asks Google again, at once.
- That keeps sending requests while Google is limiting TransPop, which may make the limit last longer.
- The error comes back at every line.
- The message says to try again in a few minutes while TransPop is in fact retrying all the time.

Since 1.1.1 it matters more: a sentence of automatic captions takes about 3–4 requests instead of one (plan 14; the higher risk of being limited was accepted by the user 2026-12-26, with no separate mechanism for Google in how sentences are translated).

It concerns only live translation (and captions, plan 12) with Google as the live engine. Apple, the default, has no limit.

## Proposal (2026-12-21, not decided)

1. **Rate limit (429): pause.** Stop sending for a while, then try again with the newest text. The box shows one steady gray line meanwhile, such as "Google is limiting requests. Trying again in 40 s."
2. **Offline: pause** the same way, and try again when the network is back.

## Already decided (plan 13)

- Live features never move to the other engine by themselves (decision 6).
- No buttons in the box during a run (decision 8): the user changes the engine in Settings.

## To find out and settle

- The length of the pause. It is a fixed value: choose it from measurements, not by feel, and tell the user what it is. How long Google's limit lasts isn't known; measuring it means getting limited on purpose, which also affects ⌥D on that Mac, so ask the user first.
- Whether the pause grows when Google still refuses after it.
- Whether ⌥D, which the user asks for each time, ignores the pause.
