# Plan: Settings in tabs

Status is tracked in [README.md](README.md). Proposed 2026-12-31; the tabs and their contents and the sidebar were settled the same day.

## Problem

Settings is one long form: 10 groups, about 1,680 pt tall with Apple Intelligence chosen, more than two laptop screens of scrolling. Settings that belong together are far apart (languages and their engines, the shortcuts and the permissions they need), and plan 12 adds more (a Show setting for captions, the list of speech languages).

## Goal

- Each tab answers one question, and its name says which.
- With the default settings a tab fits a laptop screen without scrolling.
- Nothing is lost: every setting, status and message of today is still there, with its saved value.

## Proposal

**Five tabs** (the contents settled 2026-12-31). **in a sidebar** (B, chosen by the user 2026-12-31 from pictures of a throwaway window with macOS's own controls, macOS 27, light and dark):

- **A. In the toolbar** (icon above name, `NSTabViewController`): the smaller window (560 pt wide). Its height changes from tab to tab. The chosen tab's name takes the accent color, which is pale in light mode when that color is yellow.
- **B. In a sidebar**, like System Settings: full names in a list, one window size for every tab, and room for more. A wider window (about 740 pt). The names are long, and plan 12 adds to them.

| Tab | Icon (SF Symbol, to choose from snapshots) | Groups |
|---|---|---|
| **General** | `gearshape` | Shortcuts (3) · Startup: Launch at login · Privacy: Ask before translating sensitive text online · Permissions (2) |
| **Translation** | `character.bubble` | Languages: Translate from, Translate into · Engines: Translation engine, Use the other translation engine when one fails, Dictionary engine |
| **Grammar and polish** | `text.badge.checkmark` | Engine: Grammar and polish engine (Apple Intelligence with its state, or Custom LLM with API URL, key, model, Test) |
| **Live translation** | `captions.bubble` | Engine: Live translation engine · Appearance: Text to show, Dark background, Background transparency |
| **About** | `info.circle` | Icon, name and version · Updates · Support TransPop · Quit TransPop |

- **Sensitive text is in General**, since the check covers translation, grammar and polish alike.
- **Permissions stay next to the shortcuts** that need them.
- **Every group has a title and every engine its full name**, also where a tab has only one (the user's review 2026-12-31; at first those rows were just "Engine", without a title).
- **Clearer labels** (same review): the sensitive text setting says whose text and where it would go; "Show", "Darken the area" and "Transparency" became "Text to show", "Dark background" and "Background transparency" under "Appearance". What they do and their saved values are unchanged.
- **The fallback toggle moves right under Translation engine**, which it is about.
- **Plan 12** adds a "Live captions" group (Show, speech languages with Remove) to the Live translation tab, which then becomes "Live translation and captions" (its name in plan 12; a shorter tab name to settle then).

## Behavior

- **Which tab opens:** the one open last, while TransPop runs; General the first time. Not saved across launches.
- **Links open the right tab**, instead of the top of the form:

| From | Tab |
|---|---|
| Menu bar: "Settings…" (⌘,) | the last one |
| Menu bar: "TransPop ‹version› is available" | About |
| Popup, Fix grammar or Polish: "Open Settings" (Custom LLM problem, no Apple Intelligence on this Mac) | Grammar and polish |
| Popup, screen area or live translation: "Open Settings" ("Translate from" can't be read) | Translation |

- This replaces the scroll to Updates, with its 150 ms wait for the form's height.
- **Window:** the title is the tab's name, and the size is the same in every tab. Never taller than the screen; a tab that needs more scrolls.
- Only the open tab is built. Apple's status is still checked whichever tab opens, since it can switch the engine.
- **Apple chosen but its languages missing:** today opening Settings switches the engine to Google and says so under Translation engine. The switch still happens whichever tab opens (tested), and the note waits in Translation.

## Milestones

- **M0: the window.** Done 2026-12-31: 780 × 640 pt (740 × 600 cut the last permission row). First with `NavigationSplitView`; the user then dragged its sidebar away by accident, so the columns are now an `NSSplitViewController` with a fixed sidebar. Not checked on macOS 26 (no such Mac here).
- **M1: the tabs.** Done 2026-12-31: one view per tab, links to tabs, tests; every tab clicked in a temporary test. `--selftest-settings --tab <name>`; its picture is now of the whole window.
- **M2: docs.** Done 2026-12-31: DESIGN.md → "Settings window", README, CLAUDE.md. The landing page's picture is a separate change on its branch.

## Left out

- New settings, or changes to what a setting does.
- Search in Settings.
- Saving the last tab across launches.
